import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:window_manager/window_manager.dart';

/// PC Windows : fermer la fenêtre la réduit dans la barre des tâches (comme WhatsApp),
/// pour continuer à recevoir les messages et les notifications.
class Desktop with WindowListener {
  static final instance = Desktop._();
  Desktop._();

  static bool get isWindows => !kIsWeb && Platform.isWindows;
  bool _quitting = false;

  Future<void> init() async {
    if (!isWindows) return;
    await windowManager.ensureInitialized();
    await windowManager.setPreventClose(true);
    windowManager.addListener(this);
  }

  @override
  void onWindowClose() async {
    if (_quitting) {
      await windowManager.destroy();
    } else {
      await windowManager.minimize();
    }
  }

  /// « Quitter complètement » (Réglages) : plus de notifications jusqu'à la prochaine ouverture.
  Future<void> quit() async {
    _quitting = true;
    await windowManager.setPreventClose(false);
    await windowManager.close();
  }
}
