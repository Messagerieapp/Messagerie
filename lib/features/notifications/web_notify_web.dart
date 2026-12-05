import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

/// Notifications du navigateur : un nouveau message affiche une notification quand l'onglet
/// est en arrière-plan, et le titre de l'onglet montre le nombre de messages non lus « (3) ».
class WebNotify {
  static String? _baseTitle;
  static bool _asked = false;

  static bool get supported {
    try {
      return web.window.has('Notification');
    } catch (_) {
      return false;
    }
  }

  static bool get tabHidden {
    try {
      return web.document.hidden || !web.document.hasFocus();
    } catch (_) {
      return false;
    }
  }

  /// Demandée une seule fois, au premier geste de l'utilisateur (les navigateurs l'exigent).
  static Future<void> askOnce() async {
    if (_asked || !supported) return;
    _asked = true;
    try {
      if (web.Notification.permission == 'default') {
        await web.Notification.requestPermission().toDart;
      }
    } catch (_) {}
  }

  static void show(String title, String body, {String? tag, void Function()? onClick}) {
    if (!supported) return;
    try {
      if (web.Notification.permission != 'granted') return;
      final n = web.Notification(
          title, web.NotificationOptions(body: body, tag: tag ?? '', icon: 'icons/Icon-192.png'));
      n.onclick = ((web.Event _) {
        try {
          web.window.focus();
        } catch (_) {}
        n.close();
        onClick?.call();
      }).toJS;
    } catch (_) {}
  }

  static void setTitleCount(int unread) {
    try {
      final current = web.document.title;
      _baseTitle ??= current.replaceFirst(RegExp(r'^\(\d+\)\s*'), '');
      final want = unread > 0 ? '($unread) $_baseTitle' : _baseTitle!;
      if (current != want) web.document.title = want;
    } catch (_) {}
  }
}
