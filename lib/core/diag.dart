import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

/// Journal technique (pour le contrôle de la nuit) : l'appli note ses propres anomalies pour qu'elles
/// soient corrigées dans les mises à jour, sans que l'utilisateur ait à les signaler.
///
/// Jamais de contenu : aucun texte de message, nom, numéro ni identifiant lisible. Les conversations
/// sont désignées par une empreinte courte (6 caractères) qui ne permet pas de les retrouver.
/// Envoyé seulement au serveur de l'utilisateur, au plus toutes les 6 h, effacé du téléphone après envoi.
/// Toutes les fonctions sont silencieuses : le journal ne peut jamais faire planter l'appli.
class Diag {
  Diag._();

  static const appVersion = String.fromEnvironment('APP_VERSION');
  static const _maxAnomalies = 60;

  /// Chaque isolat (appli, service d'arrière-plan) écrit sous sa propre clé pour ne pas s'écraser.
  static String source = 'app';
  static String get _key => 'diag.$source';

  static Future<void> _chain = Future.value();

  /// Empreinte courte d'une conversation (FNV-1a), stable d'un lancement à l'autre.
  static String tag(String id) {
    var h = 0x811c9dc5;
    for (final c in id.codeUnits) {
      h = ((h ^ c) * 0x01000193) & 0xffffffff;
    }
    return h.toRadixString(16).padLeft(8, '0').substring(0, 6);
  }

  static String _day() => DateTime.now().toUtc().toIso8601String().substring(0, 10);

  static Future<void> _edit(void Function(Map<String, dynamic> j) f) {
    return _chain = _chain.then((_) async {
      try {
        final p = await SharedPreferences.getInstance();
        await p.reload();
        if (p.getBool('diagOff') == true) return;
        Map<String, dynamic> j;
        try {
          j = Map<String, dynamic>.from(jsonDecode(p.getString(_key) ?? '{}') as Map);
        } catch (_) {
          j = {};
        }
        f(j);
        await p.setString(_key, jsonEncode(j));
      } catch (_) {}
    });
  }

  /// Compte un évènement normal (notification affichée, retirée…), par jour.
  static void count(String event, [int n = 1]) {
    unawaited(_edit((j) {
      final c = Map<String, dynamic>.from(j['c'] as Map? ?? {});
      final k = '${_day()}|$event';
      c[k] = ((c[k] as num?) ?? 0) + n;
      j['c'] = c;
    }));
  }

  /// Note une anomalie (ce qui ne correspond pas à ce que l'utilisateur attend), avec quelques détails techniques.
  static void anomaly(String event, [Map<String, Object?> details = const {}]) {
    count(event);
    unawaited(_edit((j) {
      final a = List<dynamic>.from(j['a'] as List? ?? const []);
      a.add({'t': DateTime.now().toUtc().toIso8601String(), 'e': event, 'v': appVersion, 'src': source, ...details});
      while (a.length > _maxAnomalies) {
        a.removeAt(0);
      }
      j['a'] = a;
    }));
  }

  /// Erreur inattendue : type et emplacement dans le code de l'appli seulement (pas le message, qui peut contenir du texte).
  static void error(String where, Object e, [StackTrace? st]) {
    final frames = (st?.toString() ?? '')
        .split('\n')
        .where((l) => l.contains('package:messagerie/'))
        .take(4)
        .map((l) => l.replaceAll(RegExp(r'^#\d+\s+'), '').trim())
        .toList();
    anomaly('erreur', {'ou': where, 'type': e.runtimeType.toString(), 'pile': frames});
  }

  /// Plantages non rattrapés de l'appli → journal (l'appli continue comme avant).
  static void installCrashHandlers() {
    final previous = FlutterError.onError;
    FlutterError.onError = (d) {
      error('flutter', d.exception, d.stack);
      previous?.call(d);
    };
    final platform = PlatformDispatcher.instance.onError;
    PlatformDispatcher.instance.onError = (e, st) {
      error('plateforme', e, st);
      return platform?.call(e, st) ?? false;
    };
  }

  static DateTime? _lastTry;

  /// Envoi au serveur (appli seulement), au plus toutes les 6 h. Le serveur peut refuser (compte non concerné) :
  /// on réessaie alors dans 7 jours. En cas d'échec réseau, rien n'est perdu.
  static Future<void> upload({required String homeserver, required String? token, bool force = false}) async {
    if (kIsWeb || token == null || homeserver.isEmpty) return;
    final now = DateTime.now();
    if (!force && _lastTry != null && now.difference(_lastTry!) < const Duration(minutes: 30)) return;
    _lastTry = now;
    try {
      final p = await SharedPreferences.getInstance();
      await p.reload();
      if (p.getBool('diagOff') == true) return;
      final next = p.getInt('diagNext') ?? 0;
      if (!force && now.millisecondsSinceEpoch < next) return;
      final parts = <String, dynamic>{};
      for (final k in p.getKeys().where((k) => k.startsWith('diag.'))) {
        try {
          parts[k.substring(5)] = jsonDecode(p.getString(k) ?? '{}');
        } catch (_) {}
      }
      final body = jsonEncode({
        'v': appVersion,
        'os': defaultTargetPlatform.name,
        'bg': p.getBool('bgEnabled') ?? false,
        'push': (now.millisecondsSinceEpoch - (p.getInt('pushOkAt') ?? 0)) < 48 * 3600 * 1000,
        'parts': parts,
      });
      final hs = homeserver.replaceFirst(RegExp(r'/+$'), '');
      final res = await http
          .post(Uri.parse('$hs/_deploy/v1/diag'),
              headers: {'Authorization': 'Bearer $token', 'Content-Type': 'application/json'}, body: body)
          .timeout(const Duration(seconds: 20));
      if (res.statusCode == 200) {
        // ce qui vient d'être envoyé est retiré ; ce qui a été noté pendant l'envoi reste pour la prochaine fois
        for (final k in parts.keys) {
          final sent = parts[k];
          await _clearSent('diag.$k', sent is Map ? sent : const {});
        }
        await p.setInt('diagNext', now.add(const Duration(hours: 6)).millisecondsSinceEpoch);
      } else if (res.statusCode == 403 || res.statusCode == 404) {
        await p.setInt('diagNext', now.add(const Duration(days: 7)).millisecondsSinceEpoch);
      }
    } catch (_) {}
  }

  static Future<void> _clearSent(String key, Map sent) async {
    final p = await SharedPreferences.getInstance();
    await p.reload();
    Map<String, dynamic> j;
    try {
      j = Map<String, dynamic>.from(jsonDecode(p.getString(key) ?? '{}') as Map);
    } catch (_) {
      j = {};
    }
    final c = Map<String, dynamic>.from(j['c'] as Map? ?? {});
    (sent['c'] as Map? ?? {}).forEach((k, v) {
      final left = ((c[k] as num?) ?? 0) - ((v as num?) ?? 0);
      if (left > 0) {
        c[k] = left;
      } else {
        c.remove(k);
      }
    });
    final sentA = (sent['a'] as List? ?? const []).map(jsonEncode).toSet();
    final a = List<dynamic>.from(j['a'] as List? ?? const []).where((x) => !sentA.contains(jsonEncode(x))).toList();
    await p.setString(key, jsonEncode({'c': c, 'a': a}));
  }
}
