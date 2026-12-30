import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:tray_manager/tray_manager.dart';
import 'package:window_manager/window_manager.dart';

import '../../core/app.dart';

/// PC Windows : fermer la fenêtre la range dans la zone de notification (près de l'horloge, comme WhatsApp),
/// pour continuer à recevoir les messages. Elle quitte la barre des tâches.
/// Clic sur l'icône : rouvrir. Clic droit : « Ouvrir Messagerie » / « Quitter ».
/// Si l'icône ne peut pas être créée, fermer quitte vraiment l'appli : on ne reste jamais coincé.
class Desktop with WindowListener, TrayListener {
  static final instance = Desktop._();
  Desktop._();

  static bool get isWindows => !kIsWeb && Platform.isWindows;
  bool _quitting = false;
  bool _tray = false;
  bool _hidden = false; // rangée près de l'horloge (retirée de la barre des tâches)

  /// Fenêtre rangée près de l'horloge : rien n'est « à l'écran » (pas de lu automatique, notifications normales).
  static bool get inTray => instance._hidden;

  Future<void> init() async {
    if (!isWindows) return;
    await windowManager.ensureInitialized();
    // OBLIGATOIRE avant setSkipTaskbar : c'est cet appel qui crée la liaison avec la barre des tâches
    // dans window_manager 0.5.1 (sinon pointeur nul → plantage de window_manager_plugin.dll, 2.9.55)
    await windowManager.waitUntilReadyToShow();
    windowManager.addListener(this);
    try {
      await trayManager.setIcon('assets/tray.ico');
      await trayManager.setToolTip('Messagerie');
      await trayManager.setContextMenu(Menu(items: [
        MenuItem(key: 'open', label: 'Ouvrir Messagerie'),
        MenuItem.separator(),
        MenuItem(key: 'quit', label: 'Quitter Messagerie'),
      ]));
      trayManager.addListener(this);
      _tray = true;
    } catch (_) {
      _tray = false;
    }
    // sans icône près de l'horloge, la croix ferme pour de bon
    await windowManager.setPreventClose(_tray);
  }

  @override
  void onWindowClose() async {
    if (_quitting || !_tray) return quit();
    try {
      await windowManager.hide();
      await windowManager.setSkipTaskbar(true);
      _hidden = true;
    } catch (_) {
      await quit();
    }
  }

  /// fenêtre ramenée par une relance de l'appli (raccourci) : elle revient aussi dans la barre des tâches
  @override
  void onWindowFocus() {
    if (_hidden && !_quitting) {
      _hidden = false;
      windowManager.setSkipTaskbar(false);
    }
  }

  Future<void> show() async {
    if (!isWindows) return;
    _hidden = false;
    await windowManager.setSkipTaskbar(false);
    await windowManager.show();
    if (await windowManager.isMinimized()) await windowManager.restore();
    await windowManager.focus();
  }

  @override
  void onTrayIconMouseDown() => show();

  @override
  void onTrayIconRightMouseDown() => trayManager.popUpContextMenu();

  @override
  void onTrayMenuItemClick(MenuItem menuItem) {
    if (menuItem.key == 'quit') {
      quit();
    } else {
      show();
    }
  }

  /// « Quitter » (icône près de l'horloge ou Réglages) : plus de notifications jusqu'à la prochaine ouverture.
  Future<void> quit() async {
    _quitting = true;
    try {
      // message encore annulable : il part avant de fermer
      await store.flushAllHeld().timeout(const Duration(seconds: 4), onTimeout: () {});
    } catch (_) {}
    try {
      if (_tray) await trayManager.destroy();
    } catch (_) {}
    try {
      await windowManager.setPreventClose(false);
      await windowManager.destroy();
    } catch (_) {}
    exit(0);
  }
}
