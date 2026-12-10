import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../core/app.dart';
import 'checklist.dart';
import 'floating_note.dart';

/// Android : la mini-fenêtre reste à l'écran quand on quitte l'appli (touche Accueil, autre appli)
/// grâce au mode « image dans l'image » d'Android : aucune autorisation à donner, la fenêtre se
/// déplace et se redimensionne avec les gestes d'Android. Si l'appareil ne le permet pas, la mini-fenêtre
/// reste simplement dans l'appli ; si l'utilisateur l'a coupé dans les réglages, un bouton de la
/// mini-fenêtre ouvre le bon réglage.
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
      FloatingNote.askOutside = openSettings;
      WidgetsBinding.instance.addObserver(_Resume(recheck));
    } catch (_) {}
  }

  /// Prévient Android : mini-fenêtre ouverte (et sa forme) ou fermée.
  void _sync() {
    final m = FloatingNote.current.value;
    final (w, h) = m == null ? (4, 3) : shapeOf(m);
    unawaited(_ch.invokeMethod<Object?>('set', {'on': m != null, 'w': w, 'h': h}).then((r) {
      supported = r is Map && r['supported'] == true;
      // coupé par l'utilisateur dans les réglages Android : bouton dans la mini-fenêtre pour le réactiver
      final allowed = r is Map && r['allowed'] == true;
      FloatingNote.outsideBlocked.value = supported && !allowed;
    }).catchError((_) {}));
  }

  /// Ouvre le réglage « Image dans l'image » de Messagerie ; au retour, on revérifie.
  Future<void> openSettings() async {
    try {
      await _ch.invokeMethod('settings');
    } catch (_) {}
  }

  /// Retour dans l'appli : le réglage a peut-être été changé.
  void recheck() {
    if (FloatingNote.current.value != null && FloatingNote.outsideBlocked.value) _sync();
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

class _Resume with WidgetsBindingObserver {
  final VoidCallback onResume;
  _Resume(this.onResume);
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) onResume();
  }
}
