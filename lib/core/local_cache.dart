import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'diag.dart';
import 'models.dart';
import 'web_copy.dart';

/// Copie locale des conversations : l'appli s'ouvre instantanément et reste lisible hors ligne.
/// Le serveur (VPS) reste la référence ; ce fichier n'est qu'une copie.
class LocalCache {
  // version web : les deux textes sont dans le navigateur (WebCopy), sous ces noms
  static const _webFull = 'complet', _webHome = 'accueil';

  static Future<File?> _file() async {
    if (kIsWeb) return null;
    final dir = await getApplicationSupportDirectory();
    return File('${dir.path}/messagerie-cache.json');
  }

  /// Petit instantané de l'accueil : mêmes conversations, mais seulement leur dernier message.
  static Future<File?> _homeFile() async {
    if (kIsWeb) return null;
    final dir = await getApplicationSupportDirectory();
    return File('${dir.path}/messagerie-accueil.json');
  }

  /// Copie complète, lue et préparée hors de l'écran : infos générales + conversations prêtes à l'emploi.
  static Future<(Map<String, dynamic>, List<RoomInfo>)?> load() async {
    try {
      if (kIsWeb) {
        final t = await WebCopy.read(_webFull);
        return t == null ? null : _parse(t);
      }
      final f = await _file();
      if (f == null || !await f.exists()) return null;
      return await compute(_readAll, f.path);
    } catch (e, st) {
      Diag.error('copie_lecture', e, st);
      return null;
    }
  }

  static (Map<String, dynamic>, List<RoomInfo>) _readAll(String path) =>
      _parse(File(path).readAsStringSync());

  static (Map<String, dynamic>, List<RoomInfo>) _parse(String text) {
    final j = Map<String, dynamic>.from(jsonDecode(text));
    final rooms = [for (final r in (j.remove('rooms') as List)) RoomInfo.fromJson(Map<String, dynamic>.from(r))];
    return (j, rooms);
  }

  /// Instantané de l'accueil, ou null s'il manque, s'il est abîmé ou s'il date d'avant la copie complète
  /// (écrite entre-temps par une autre version de l'appli) : on relit alors la copie complète.
  static Future<(Map<String, dynamic>, List<RoomInfo>)?> loadHome() async {
    try {
      if (kIsWeb) {
        final t = await WebCopy.read(_webHome);
        return t == null ? null : _parse(t);
      }
      final h = await _homeFile(), f = await _file();
      if (h == null || f == null || !await h.exists() || !await f.exists()) return null;
      if ((await f.lastModified()).difference(await h.lastModified()) > const Duration(minutes: 1)) return null;
      return _readAll(h.path);
    } catch (_) {
      return null;
    }
  }

  /// Une conversation dans l'instantané : son dernier message. Active cette semaine : les 8 derniers et mon
  /// dernier message, avec leurs réactions, pour que les rappels de l'accueil soient justes dès l'ouverture.
  static Map<String, dynamic> _homeRoom(Map r, int recent) {
    final all = (r['tl'] as List?) ?? const [];
    final active = all.isNotEmpty && ((all.last['t'] as num?) ?? 0) > recent;
    // envoi groupé sans réponse : le message d'avant est gardé aussi, c'est lui que montre l'accueil
    final shown = all.lastIndexWhere((m) => m['gm'] != 1);
    var from = (all.length - (active ? 8 : 1)).clamp(0, all.length);
    if (shown >= 0 && shown < from) from = shown;
    final mine = active ? all.lastIndexWhere((m) => m['me'] == 1) : -1;
    final tl = [if (mine >= 0 && mine < from) all[mine], ...all.skip(from)];
    final ids = {for (final m in tl) m['e']};
    return {
      ...r,
      'tl': tl,
      're': {
        for (final e in ((r['re'] as Map?) ?? const {}).entries)
          if (ids.contains((e.value as List).first)) e.key: e.value,
      },
    }
      // repères d'historique : seulement valables avec tous les messages
      ..remove('pb')
      ..remove('nm');
  }

  /// Les deux textes à écrire, préparés hors de l'écran : copie complète, et instantané (null = rien à montrer).
  static (String, String?) _encode(Map<String, dynamic> data) {
    final full = jsonEncode(data);
    final rooms = data['rooms'];
    if (data['since'] == null || rooms is! List || rooms.isEmpty) return (full, null);
    final recent = DateTime.now().subtract(const Duration(days: 7)).millisecondsSinceEpoch;
    final home = {
      ...data,
      'rooms': [for (final r in rooms) _homeRoom(r as Map, recent)],
    };
    return (full, jsonEncode(home));
  }

  /// Seule la dernière demande compte : un enregistrement lancé avant une coupure de la copie
  /// (ou une déconnexion) ne doit pas remettre les conversations sur l'appareil.
  static int _turn = 0;

  static Future<void> save(Map<String, dynamic> data) async {
    final turn = ++_turn;
    try {
      if (kIsWeb) {
        final (full, home) = _encode(data);
        if (turn == _turn) await WebCopy.write({_webFull: full, _webHome: home});
        return;
      }
      final f = await _file(), h = await _homeFile();
      if (f == null || h == null) return;
      // mise en texte hors de l'écran (pas de saccade avec beaucoup de conversations)
      final (full, home) = await compute(_encode, data);
      // l'instantané seulement une fois la copie complète écrite : il n'est jamais en avance sur elle
      if (!await _write(f, full, turn)) return;
      if (home != null) {
        await _write(h, home, turn);
      } else if (await h.exists()) {
        await h.delete();
      }
    } catch (e, st) {
      Diag.error('copie_ecriture', e, st);
    }
  }

  static Future<bool> _write(File f, String text, int turn) async {
    File? tmp;
    try {
      // fichier temporaire propre à chaque écriture : l'appli et le réveil par push peuvent écrire en même temps
      tmp = File('${f.path}.${pid}_${DateTime.now().microsecondsSinceEpoch}.tmp');
      if (turn != _turn) return false;
      await tmp.writeAsString(text, flush: true);
      if (turn != _turn) {
        await tmp.delete();
        return false;
      }
      await tmp.rename(f.path);
      return true;
    } catch (e, st) {
      Diag.error('copie_ecriture', e, st);
      try {
        if (tmp != null && await tmp.exists()) await tmp.delete();
      } catch (_) {}
      return false;
    }
  }

  static Future<void> clear() async {
    _turn++;
    if (kIsWeb) {
      try {
        await WebCopy.clear();
      } catch (e, st) {
        Diag.error('copie_effacement', e, st);
      }
      return;
    }
    for (final file in [_homeFile, _file]) {
      try {
        final f = await file();
        if (f != null && await f.exists()) await f.delete();
      } catch (_) {}
    }
  }
}
