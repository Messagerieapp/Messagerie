import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/app.dart';

/// Snapchat et TikTok par les notifications du téléphone (Android) : aucune passerelle fiable n'existe, et un
/// faux client ferait bannir le compte. Les messages texte reçus sont recopiés dans un salon privé du serveur
/// (donc visibles aussi sur le PC), et on répond par l'action « Répondre » de la notification.
/// Une réponse écrite sur le PC est marquée « à envoyer » : le téléphone l'envoie à sa prochaine synchro.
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

  static Future<bool> openSnapchat() => openApp(Network.snapchat);

  static String _id(Network net) => net == Network.tiktok ? 'tiktok' : 'snapchat';

  /// Ouvre Snapchat ou TikTok sur le téléphone.
  static Future<bool> openApp(Network net) async {
    try {
      return await _ch.invokeMethod<bool>('openNetApp', {'net': _id(net)}) ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Vrai si l'appli (Snapchat ou TikTok) est installée sur ce téléphone.
  static Future<bool> installed(Network net) async {
    if (!available) return false;
    try {
      return await _ch.invokeMethod<bool>('netInstalled', {'net': _id(net)}) ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Envoie ma réponse via la notification Snapchat / TikTok. Faux si la notification n'est plus là.
  static Future<bool> reply(String conversation, String text, {Network net = Network.snapchat}) async {
    if (!available) return false;
    try {
      return await _ch.invokeMethod<bool>('reply', {'conversation': conversation, 'text': text, 'net': _id(net)}) ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Recopie les messages Snapchat / TikTok reçus depuis la dernière fois, puis envoie les réponses écrites sur le PC.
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
            protocol: m['net'] == 'tiktok' ? 'tiktok' : 'snapchat',
          );
        } catch (_) {}
      }
    } catch (_) {}
    // chaque partie peut échouer seule : la recopie ne bloque pas les envois, et inversement
    try {
      await _sendRelayed();
    } catch (_) {
    } finally {
      _busy = false;
    }
  }

  static const _doneKey = 'relay.done';

  /// Réponses écrites sur le PC ou le web : envoyées par l'action « Répondre » de la notification du téléphone.
  /// Si la notification n'est plus là, un petit avis le dit dans la conversation (visible sur le PC).
  static Future<void> _sendRelayed() async {
    final api = store.api;
    if (api == null) return;
    final prefs = await SharedPreferences.getInstance();
    final done = prefs.getStringList(_doneKey) ?? <String>[];
    final since = DateTime.now().subtract(const Duration(hours: 24)).millisecondsSinceEpoch;
    var changed = false;
    for (final room in store.rooms.values.toList()) {
      final net = store.networkOf(room);
      if (net == null || !net.viaPhone) continue;
      for (final m in room.timeline.toList()) {
        if (!m.mine || !m.relayPending || m.pending || m.ts < since || m.eventId.isEmpty || done.contains(m.eventId)) continue;
        done.add(m.eventId);
        changed = true;
        final ok = await reply(room.explicitName ?? '', m.body, net: net);
        if (!ok) {
          try {
            await api.sendEvent(room.id, 'm.room.message', {
              'msgtype': 'm.notice',
              'body': '« ${m.body} » n\'est pas parti : ${net.label} n\'a plus de notification à laquelle répondre. '
                  'Ouvre ${net.label} sur ton téléphone pour l\'envoyer.',
            });
          } catch (_) {}
        }
      }
    }
    if (changed) {
      await prefs.setStringList(_doneKey, done.length > 500 ? done.sublist(done.length - 500) : done);
    }
  }

  static bool _hooked = false;
  static void install() {
    if (!available || _hooked) return;
    _hooked = true;
    store.afterSyncHooks.add(drain);
  }
}
