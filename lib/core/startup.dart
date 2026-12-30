import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'diag.dart';

/// Mesure de l'ouverture de l'appli (Réglages › Mes applis) : quand l'accueil s'affiche, quand tout est prêt.
/// Des durées seulement ; en cas d'échec, l'appli s'ouvre exactement pareil.
class Startup {
  Startup._();

  static const _key = 'demarrage';
  static final _watch = Stopwatch();
  static final Map<String, int> marks = {};

  static void begin() {
    marks.clear();
    _watch
      ..reset()
      ..start();
  }

  static void mark(String step) => marks[step] ??= _watch.elapsedMilliseconds;

  /// Temps passé par Android à lancer l'appli avant notre code. 0 si inconnu, ou si l'appli était déjà
  /// en mémoire (réveillée plus tôt par un message) : ce temps-là, personne ne l'a attendu.
  static Future<int> _before() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return 0;
    try {
      final since = await const MethodChannel('fr.louis.messagerie/snap').invokeMethod<int>('sinceStart');
      final before = (since ?? 0) - _watch.elapsedMilliseconds;
      return before > 0 && before < 15000 ? before : 0;
    } catch (_) {
      return 0;
    }
  }

  static Future<void> save() async {
    try {
      final before = await _before();
      final home = marks['accueil'], all = marks['complet'];
      if (home == null || all == null) return;
      final p = await SharedPreferences.getInstance();
      await p.setStringList(_key, ['${before + home}', '${before + all}']);
      // moyenne au journal technique : somme des durées / nombre d'ouvertures
      Diag.count('demarrage');
      Diag.count('demarrage_accueil_ms', before + home);
      Diag.count('demarrage_complet_ms', before + all);
    } catch (_) {}
  }

  /// « Dernière ouverture : accueil en 0,8 s, tout prêt en 1,4 s », ou null si pas encore mesurée.
  static Future<String?> lastText() async {
    try {
      final l = (await SharedPreferences.getInstance()).getStringList(_key);
      if (l == null || l.length != 2) return null;
      String s(String ms) => '${(int.parse(ms) / 1000).toStringAsFixed(1).replaceAll('.', ',')} s';
      return 'Dernière ouverture : accueil en ${s(l[0])}, tout prêt en ${s(l[1])}';
    } catch (_) {
      return null;
    }
  }
}
