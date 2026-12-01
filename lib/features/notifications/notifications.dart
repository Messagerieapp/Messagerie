import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/app.dart';

/// Notifications, tout intégré dans l'appli (pas d'appli en plus, pas de compte Google) :
/// - appli ouverte (téléphone et PC) : notification quand un message arrive dans une autre conversation ;
/// - Android, appli fermée : un service discret reste connecté au serveur et affiche les nouveaux messages.
class Notifications with WidgetsBindingObserver {
  Notifications._();
  static final instance = Notifications._();

  final _plugin = FlutterLocalNotificationsPlugin();
  bool _ready = false;
  bool _foreground = true;

  static bool get isAndroid => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  Future<void> init() async {
    if (kIsWeb) return;
    _ready = await initLocalNotifications(_plugin);
    WidgetsBinding.instance.addObserver(this);
    store.incomingListeners.add(_onIncoming);
    if (isAndroid) {
      FlutterForegroundTask.initCommunicationPort();
      _initService();
      if (store.loggedIn && await backgroundEnabled()) unawaited(_startService());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (isAndroid) FlutterForegroundTask.sendDataToTask({'foreground': _foreground});
  }

  /// Après la connexion : les autorisations sont demandées une fois, comme sur WhatsApp.
  Future<void> setupAfterLogin() async {
    if (!isAndroid) return;
    final p = await SharedPreferences.getInstance();
    if (p.getBool('bgAsked') == true) {
      if (await backgroundEnabled()) await _startService();
      return;
    }
    await p.setBool('bgAsked', true);
    await enableBackground();
  }

  Future<bool> backgroundEnabled() async {
    final p = await SharedPreferences.getInstance();
    return p.getBool('bgEnabled') ?? false;
  }

  Future<void> enableBackground() async {
    if (!isAndroid) return;
    if (await FlutterForegroundTask.checkNotificationPermission() != NotificationPermission.granted) {
      await FlutterForegroundTask.requestNotificationPermission();
    }
    if (!await FlutterForegroundTask.isIgnoringBatteryOptimizations) {
      await FlutterForegroundTask.requestIgnoreBatteryOptimization();
    }
    final p = await SharedPreferences.getInstance();
    await p.setBool('bgEnabled', true);
    await _startService();
  }

  Future<void> disableBackground() async {
    final p = await SharedPreferences.getInstance();
    await p.setBool('bgEnabled', false);
    if (isAndroid) await FlutterForegroundTask.stopService();
  }

  void _initService() {
    FlutterForegroundTask.init(
      androidNotificationOptions: AndroidNotificationOptions(
        channelId: 'connexion',
        channelName: 'Connexion en arrière-plan',
        channelDescription: 'Permet de recevoir tes messages quand l\'appli est fermée. Tu peux masquer cette catégorie.',
        channelImportance: NotificationChannelImportance.MIN,
        priority: NotificationPriority.MIN,
        onlyAlertOnce: true,
        showWhen: false,
      ),
      iosNotificationOptions: const IOSNotificationOptions(showNotification: false, playSound: false),
      foregroundTaskOptions: ForegroundTaskOptions(
        eventAction: ForegroundTaskEventAction.nothing(),
        autoRunOnBoot: true,
        autoRunOnMyPackageReplaced: true,
        allowWakeLock: true,
        allowWifiLock: true,
      ),
    );
  }

  Future<void> _startService() async {
    if (await FlutterForegroundTask.isRunningService) return;
    await FlutterForegroundTask.startService(
      serviceId: 712,
      serviceTypes: [ForegroundServiceTypes.remoteMessaging],
      notificationTitle: 'Messagerie connectée',
      notificationText: 'Tes messages arrivent en direct',
      callback: backgroundStartCallback,
    );
  }

  Future<void> _onIncoming(Contact c, RoomInfo room, Msg m) async {
    if (!_ready) return;
    // appli fermée sur Android : c'est le service d'arrière-plan qui notifie
    if (isAndroid && !_foreground && await backgroundEnabled()) return;
    if (_foreground && store.visibleRooms.contains(room.id)) return;
    if (store.isRoomMuted(room, contactKey: c.key)) return; // pro coupé (mode Off travail)
    final net = store.networkOf(room) ?? Network.matrix;
    await showMessageNotification(
      _plugin,
      id: room.id.hashCode,
      title: '${c.name} · ${net.label}',
      body: store.isGroup(room) ? '${store.senderName(room, m.sender)} : ${m.body}' : m.body,
    );
  }
}

// ---------------------------------------------------------------------------
// Code partagé avec le service d'arrière-plan (qui tourne dans un isolat séparé).
// ---------------------------------------------------------------------------

Future<bool> initLocalNotifications(FlutterLocalNotificationsPlugin plugin) async {
  try {
    await plugin.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
        windows: WindowsInitializationSettings(
          appName: 'Messagerie',
          appUserModelId: 'Louis.Messagerie.App.1',
          guid: '5f3c2a8e-6a4b-4e0e-9a51-2f7d0c1b9e44',
        ),
      ),
    );
    return true;
  } catch (_) {
    return false;
  }
}

Future<void> showMessageNotification(FlutterLocalNotificationsPlugin plugin,
    {required int id, required String title, required String body}) async {
  await plugin.show(
    id: id,
    title: title,
    body: body,
    notificationDetails: const NotificationDetails(
      android: AndroidNotificationDetails(
        'messages',
        'Messages',
        channelDescription: 'Nouveaux messages WhatsApp, Messenger, SMS…',
        importance: Importance.high,
        priority: Priority.high,
        category: AndroidNotificationCategory.message,
      ),
      windows: WindowsNotificationDetails(),
    ),
  );
}

@pragma('vm:entry-point')
void backgroundStartCallback() {
  FlutterForegroundTask.setTaskHandler(_BackgroundSync());
}

/// Service d'arrière-plan : une connexion légère au serveur (« long polling ») qui attend les nouveaux
/// messages et les affiche en notification. Rien n'est stocké en plus.
class _BackgroundSync extends TaskHandler {
  final _plugin = FlutterLocalNotificationsPlugin();
  bool _running = true;
  bool _appInForeground = false;
  Set<String> blockedRooms = {};
  final _http = http.Client();

  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {
    await initLocalNotifications(_plugin);
    unawaited(_loop());
  }

  @override
  void onReceiveData(Object data) {
    if (data is Map && data['foreground'] is bool) _appInForeground = data['foreground'] as bool;
  }

  @override
  void onRepeatEvent(DateTime timestamp) {}

  @override
  Future<void> onDestroy(DateTime timestamp, bool isTimeout) async {
    _running = false;
    _http.close();
  }

  @override
  void onNotificationPressed() => FlutterForegroundTask.launchApp();

  Future<void> _loop() async {
    var backoff = 5;
    while (_running) {
      final p = await SharedPreferences.getInstance();
      await p.reload();
      final token = p.getString('token');
      final hs = p.getString('hs') ?? kDefaultHomeserver;
      final me = p.getString('userId');
      if (token == null) {
        await Future.delayed(const Duration(minutes: 1));
        continue;
      }
      final since = p.getString('bgSince');
      try {
        final filter = jsonEncode({
          'room': {
            'timeline': {'limit': since == null ? 0 : 10, 'types': ['m.room.message', 'm.sticker']},
            'state': {'lazy_load_members': true, 'types': ['m.room.member', 'm.room.name', 'm.bridge']},
            'ephemeral': {'not_types': ['*']},
            'account_data': {'not_types': ['*']},
          },
          'account_data': {'not_types': ['*']},
          'presence': {'not_types': ['*']},
        });
        final uri = Uri.parse('$hs/_matrix/client/v3/sync').replace(queryParameters: {
          'filter': filter,
          if (since != null) 'since': since,
          'timeout': since == null ? '0' : '30000',
        });
        final res = await _http
            .get(uri, headers: {'Authorization': 'Bearer $token'}).timeout(const Duration(seconds: 70));
        if (res.statusCode == 401) {
          await Future.delayed(const Duration(minutes: 5));
          continue;
        }
        if (res.statusCode >= 400) throw Exception('HTTP ${res.statusCode}');
        final data = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
        blockedRooms = (p.getStringList('blockedRooms') ?? const []).toSet();
        if (since != null && !_appInForeground) await _notify(data, me);
        await p.setString('bgSince', data['next_batch'] as String);
        backoff = 5;
      } catch (_) {
        await Future.delayed(Duration(seconds: backoff));
        backoff = (backoff * 2).clamp(5, 120);
      }
    }
  }

  Future<void> _notify(Map<String, dynamic> data, String? me) async {
    final join = data['rooms']?['join'];
    if (join is! Map) return;
    for (final entry in join.entries) {
      if (blockedRooms.contains(entry.key)) continue;
      final room = entry.value as Map;
      final names = <String, String>{};
      String? roomName;
      String? protocol;
      final states = [
        ...((room['state']?['events'] as List?) ?? const []),
        ...((room['timeline']?['events'] as List?) ?? const []),
      ];
      for (final ev in states) {
        if (ev is! Map) continue;
        final c = ev['content'];
        if (c is! Map) continue;
        if (ev['type'] == 'm.room.member' && c['displayname'] is String) names[ev['state_key']] = c['displayname'];
        if (ev['type'] == 'm.room.name' && c['name'] is String) roomName = c['name'];
        if (ev['type'] == 'm.bridge' && c['protocol'] is Map) protocol = c['protocol']['id']?.toString();
      }
      final events = (room['timeline']?['events'] as List?) ?? const [];
      final msgs = events.whereType<Map>().where((e) =>
          (e['type'] == 'm.room.message' || e['type'] == 'm.sticker') &&
          e['sender'] != me &&
          e['content'] is Map &&
          e['content']['m.relates_to']?['rel_type'] != 'm.replace');
      if (msgs.isEmpty) continue;
      final last = msgs.last;
      final sender = last['sender'] as String;
      final who = AppStore.cleanName(names[sender] ?? roomName ?? sender.split(':').first.substring(1));
      final net = _networkLabel(protocol, sender);
      final content = last['content'] as Map;
      var body = content['body']?.toString() ?? '';
      switch (content['msgtype']) {
        case 'm.image':
          body = '📷 Photo';
        case 'm.audio':
          body = '🎤 Message vocal';
        case 'm.video':
          body = '🎬 Vidéo';
      }
      if (last['type'] == 'm.sticker') body = 'Autocollant';
      final count = msgs.length;
      final group = roomName != null && AppStore.cleanName(roomName) != who;
      await showMessageNotification(
        _plugin,
        id: (entry.key as String).hashCode,
        title: group ? '${AppStore.cleanName(roomName)} · $net' : '$who · $net',
        body: '${group ? '$who : ' : ''}$body${count > 1 ? '  (+${count - 1})' : ''}',
      );
    }
  }

  static String _networkLabel(String? protocol, String sender) {
    final s = '${protocol ?? ''} $sender'.toLowerCase();
    if (s.contains('whatsapp')) return 'WhatsApp';
    if (s.contains('gmessages')) return 'SMS';
    if (s.contains('instagram')) return 'Instagram';
    if (s.contains('meta') || s.contains('facebook')) return 'Messenger';
    return 'Message';
  }
}
