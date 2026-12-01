import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../core/app.dart';

/// Snapchat par les notifications du téléphone (Android) : aucune passerelle n'existe, et un faux client
/// ferait bannir le compte. Les messages texte reçus sont recopiés dans un salon privé du serveur
/// (donc visibles aussi sur le PC), et on répond par l'action « Répondre » de la notification.
class SnapBridge {
  static const _ch = MethodChannel('fr.louis.messagerie/snap');
  static bool get available => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  static bool _busy = false;

  static Future<bool> enabled() async {
    if (!available) return false;
    try {
      return await _ch.invokeMethod<bool>('enabled') ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> openSettings() async {
    try {
      await _ch.invokeMethod('openSettings');
    } catch (_) {}
  }

  /// Vrai si Android bloque l'accès aux notifications (appli installée hors Play Store, Android 13+).
  static Future<bool> restricted() async {
    if (!available) return false;
    try {
      return await _ch.invokeMethod<bool>('restricted') ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> openAppDetails() async {
    try {
      await _ch.invokeMethod('openAppDetails');
    } catch (_) {}
  }

  static Future<bool> openSnapchat() async {
    try {
      return await _ch.invokeMethod<bool>('openSnapchat') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Envoie ma réponse via la notification Snapchat. Faux si la notification n'est plus là.
  static Future<bool> reply(String conversation, String text) async {
    if (!available) return false;
    try {
      return await _ch.invokeMethod<bool>('reply', {'conversation': conversation, 'text': text}) ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Recopie les messages Snapchat reçus depuis la dernière fois.
  static Future<void> drain() async {
    if (!available || _busy || store.api == null) return;
    _busy = true;
    try {
      final raw = await _ch.invokeMethod<String>('drain') ?? '[]';
      final list = jsonDecode(raw) as List;
      for (final m in list) {
        try {
          await store.ingestSnap(
            conversation: '${m['conversation']}',
            sender: '${m['sender']}',
            text: '${m['text']}',
            time: (m['time'] as num?)?.toInt() ?? DateTime.now().millisecondsSinceEpoch,
          );
        } catch (_) {}
      }
    } catch (_) {
    } finally {
      _busy = false;
    }
  }

  static bool _hooked = false;
  static void install() {
    if (!available || _hooked) return;
    _hooked = true;
    store.afterSyncHooks.add(drain);
  }
}
