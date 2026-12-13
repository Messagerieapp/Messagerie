import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// PC et version web : l'utilisateur est-il vraiment devant l'appli ? Une conversation laissée ouverte sur
/// le PC ne doit pas marquer « lu » les messages qui arrivent pendant qu'on est ailleurs : sinon le téléphone
/// retire leur notification et on ne les voit jamais. Lu automatique seulement si la fenêtre a le focus et
/// qu'on a touché la souris ou le clavier ces 2 dernières minutes. Téléphone : rien ne change.
class Presence {
  Presence._();

  static const idleAfter = Duration(minutes: 2);
  static int _last = DateTime.now().millisecondsSinceEpoch;
  static bool _installed = false;

  /// Change quand l'utilisateur revient (souris, clavier, fenêtre reprise après une absence).
  static final back = ValueNotifier<int>(0);

  static bool get applies =>
      kIsWeb || (defaultTargetPlatform != TargetPlatform.android && defaultTargetPlatform != TargetPlatform.iOS);

  static bool idle({int? now}) => (now ?? DateTime.now().millisecondsSinceEpoch) - _last > idleAfter.inMilliseconds;

  /// Activité de l'utilisateur. Retour après une absence : on prévient (les conversations à l'écran se marquent lues).
  static void touch({int? now}) {
    final t = now ?? DateTime.now().millisecondsSinceEpoch;
    final wasIdle = idle(now: t);
    _last = t;
    if (wasIdle) back.value++;
  }

  /// L'utilisateur voit ce qui est à l'écran (toujours vrai sur téléphone).
  static bool get userHere {
    if (!applies) return true;
    if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) return false;
    return !idle();
  }

  static void install() {
    if (_installed || !applies) return;
    _installed = true;
    GestureBinding.instance.pointerRouter.addGlobalRoute((e) {
      if (e is PointerDownEvent || e is PointerHoverEvent || e is PointerScrollEvent) touch();
    });
    HardwareKeyboard.instance.addHandler((_) {
      touch();
      return false;
    });
  }
}
