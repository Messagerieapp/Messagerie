import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../core/app.dart';
import 'checklist.dart';
import 'floating_note.dart';

/// Android : la mini-fenêtre reste à l'écran quand on quitte l'appli (touche Accueil, autre appli)
/// grâce au mode « image dans l'image » d'Android : aucune autorisation à donner, la fenêtre se
/// déplace et se redimensionne avec les gestes d'Android. Si l'appareil ne le permet pas, la fenêtre
/// « par-dessus les autres applis » (floating_overlay.dart) prend le relais.
class FloatingPip {
  FloatingPip._();
  static final instance = FloatingPip._();
  static const _ch = MethodChannel('fr.louis.messagerie/pip');

  /// Le téléphone sait faire « image dans l'image » (connu après la première mini-fenêtre).
  static bool supported = false;

  bool _started = false;

  void init() {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android || _started) return;
    _started = true;
    try {
      _ch.setMethodCallHandler((call) async {
        if (call.method != 'pip') return null;
        final a = call.arguments;
        final on = a is Map && a['on'] == true;
        FloatingNote.inPip.value = on;
        // fermée par sa croix : la mini-fenêtre est fermée pour de bon
        if (!on && a is Map && a['closed'] == true) FloatingNote.close();
        return null;
      });
      FloatingNote.current.addListener(_sync);
    } catch (_) {}
  }

  /// Prévient Android : mini-fenêtre ouverte (et sa forme) ou fermée.
  void _sync() {
    final m = FloatingNote.current.value;
    final (w, h) = m == null ? (4, 3) : shapeOf(m);
    unawaited(_ch.invokeMethod<bool>('set', {'on': m != null, 'w': w, 'h': h}).then((ok) {
      supported = ok == true;
    }).catchError((_) {}));
  }

  /// Forme de la fenêtre : celle de la photo / vidéo, plus haute que large pour une liste ou un long texte.
  static (int, int) shapeOf(Msg m) {
    switch (floatKindOf(m)) {
      case FloatKind.image:
      case FloatKind.video:
        final w = m.width, h = m.height;
        if (w != null && h != null && w > 0 && h > 0) return (w, h);
        return floatKindOf(m) == FloatKind.video ? (16, 9) : (4, 3);
      case FloatKind.list:
        final n = parseChecklist(m.body)?.items.length ?? 3;
        return n > 4 ? (3, 4) : (1, 1);
      case FloatKind.text:
        final len = (m.caption ?? m.body).length;
        return len > 160 ? (3, 4) : (4, 3);
    }
  }

  /// La fenêtre « image dans l'image » est-elle là (ou en route) ?
  static Future<bool> active() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return false;
    try {
      return await _ch.invokeMethod<bool>('active') ?? false;
    } catch (_) {
      return false;
    }
  }
}
