import 'dart:async';
import 'dart:ui' show FrameTiming;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'diag.dart';

/// Mesure de l'ouverture de l'appli (Réglages › Mes applis), depuis l'appui sur l'icône : quand les
/// conversations s'affichent, quand les messages sont à jour. Une ouverture lente est détaillée dans le journal
/// technique (durées et noms de fonctions, jamais de contenu). En cas d'échec, l'appli s'ouvre exactement pareil.
class Startup {
  Startup._();

  static const _key = 'ouverture';
  static const _ch = MethodChannel('fr.louis.messagerie/snap');
  static const slowMs = 3000;
  static final _watch = Stopwatch();
  static final Map<String, int> marks = {};
  static final List<String> _slowFrames = [];
  static int _before = 0;

  static void begin() {
    marks.clear();
    _slowFrames.clear();
    _before = 0;
    _watch
      ..reset()
      ..start();
  }

  static void mark(String step) => marks[step] ??= _watch.elapsedMilliseconds;

  /// Images longues à dessiner pendant l'ouverture (écran figé côté appli).
  static void watchFrames() {
    void onFrames(List<FrameTiming> l) {
      for (final f in l) {
        if (f.totalSpan.inMilliseconds >= 400 && _slowFrames.length < 12) {
          _slowFrames.add('à ${_watch.elapsedMilliseconds} : calcul ${f.buildDuration.inMilliseconds}, '
              'dessin ${f.rasterDuration.inMilliseconds}, total ${f.totalSpan.inMilliseconds}');
        }
      }
    }

    WidgetsBinding.instance.addTimingsCallback(onFrames);
    Timer(const Duration(seconds: 40), () => WidgetsBinding.instance.removeTimingsCallback(onFrames));
  }

  static bool get _android => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// Temps passé entre l'appui sur l'icône et le début de notre code.
  static Future<void> _readBefore() async {
    if (!_android) return;
    try {
      final since = await _ch.invokeMethod<int>('sinceOpen') ?? 0;
      _before = (since - _watch.elapsedMilliseconds).clamp(0, 600000);
    } catch (_) {}
  }

  /// Conversations affichées : une première mesure est gardée tout de suite, même si la suite n'aboutit pas.
  static Future<void> saveHome() async {
    await _readBefore();
    await _save();
  }

  static Future<void> _save() async {
    try {
      final home = marks['accueil'];
      if (home == null) return;
      final sync = marks['synchro'];
      final p = await SharedPreferences.getInstance();
      await p.setStringList(_key, ['${_before + home}', if (sync != null) '${_before + sync}']);
    } catch (_) {}
  }

  /// Fin de l'ouverture (messages à jour, ou 90 s passées) : le détail part au journal si c'était lent.
  static Future<void> finish() async {
    try {
      await _save();
      final home = marks['accueil'];
      if (home == null) return;
      final end = marks['synchro'] ?? _watch.elapsedMilliseconds;
      Diag.count('ouverture');
      Diag.count('ouverture_accueil_ms', _before + home);
      Diag.count('ouverture_a_jour_ms', _before + end);
      Map<dynamic, dynamic> phone = const {};
      if (_android) {
        try {
          phone = await _ch.invokeMethod<Map>('startInfo') ?? const {};
        } catch (_) {}
      }
      final stuck = phone['figes'] is List && (phone['figes'] as List).isNotEmpty;
      if (_before + end < slowMs && !stuck) return;
      Diag.anomaly('ouverture_lente', {
        'avant': _before,
        for (final m in marks.entries) m.key: _before + m.value,
        if (_slowFrames.isNotEmpty) 'images': _slowFrames.toList(),
        for (final e in phone.entries) 'tel_${e.key}': e.value,
      });
    } catch (_) {}
  }

  /// « Dernière ouverture : conversations en 0,8 s, messages à jour en 1,4 s », ou null si pas encore mesurée.
  static Future<String?> lastText() async {
    try {
      final l = (await SharedPreferences.getInstance()).getStringList(_key);
      if (l == null || l.isEmpty) return null;
      String s(String ms) => '${(int.parse(ms) / 1000).toStringAsFixed(1).replaceAll('.', ',')} s';
      return 'Dernière ouverture : conversations en ${s(l[0])}${l.length > 1 ? ', messages à jour en ${s(l[1])}' : ''}';
    } catch (_) {
      return null;
    }
  }
}
