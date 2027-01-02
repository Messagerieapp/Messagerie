import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/app.dart';
import '../../core/diag.dart';
import '../chat/conversation.dart';
import '../cloud/cloud_store.dart' show cloud;
import '../cloud/lists_page.dart' show ListPage;
import '../desktop/desktop.dart';
import '../mail/mail_notify.dart';
import '../mail/mail_page.dart';
import 'package:bandeau/bandeau.dart';
import 'package:copie_fond/copie_fond.dart';
import '../car/car_mode.dart';
import 'codes.dart';
import 'dnd.dart';
import 'web_notify.dart';
import 'watch.dart';

/// Navigateur de l'appli : toucher une notification ouvre directement la bonne conversation.
final appNavigatorKey = GlobalKey<NavigatorState>();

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
    if (kIsWeb) {
      _initWeb();
      return;
    }
    _ready = await initLocalNotifications(_plugin, onTap: _onResponse);
    WidgetsBinding.instance.addObserver(this);
    // ancien canal (sans affichage en haut de l'écran) remplacé par « messages_popup »
    try {
      await _plugin
          .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
          ?.deleteNotificationChannel(channelId: 'messages');
    } catch (_) {}
    // appli lancée en touchant une notification
    try {
      final launch = await _plugin.getNotificationAppLaunchDetails();
      final r = launch?.notificationResponse;
      if (launch?.didNotificationLaunchApp == true && r != null) unawaited(_onResponse(r));
    } catch (_) {}
    store.incomingListeners.add(_onIncoming);
    store.reactionListeners.add(_onReaction);
    cloud.noticeListeners.add(_onListNotice);
    store.addListener(_scheduleCleanup);
    _scheduleCleanup();
    if (isAndroid) {
      FlutterForegroundTask.initCommunicationPort();
      _initService();
      store.onOutboxNextChanged = () => unawaited(refreshService());
      store.onReminderChanged = (key, at) => unawaited(_remind(key, at));
      store.addListener(_scheduleWidget);
      for (final e in store.data.reminders.entries) {
        if (e.value > DateTime.now().millisecondsSinceEpoch) unawaited(_remind(e.key, e.value));
      }
      if (store.loggedIn) unawaited(refreshService());
      unawaited(WatchSupport.keepServiceOnPhone());
      if (store.loggedIn) unawaited(setupPush());
    }
  }

  /// Version web : notification du navigateur pour un message arrivé quand l'onglet est caché,
  /// et nombre de non lus dans le titre de l'onglet. L'autorisation est demandée au premier clic.
  void _initWeb() {
    if (!WebNotify.supported) return;
    void ask(PointerEvent _) {
      GestureBinding.instance.pointerRouter.removeGlobalRoute(ask);
      unawaited(WebNotify.askOnce());
    }

    GestureBinding.instance.pointerRouter.addGlobalRoute(ask);
    store.addListener(() {
      var n = 0;
      for (final c in store.contacts()) {
        if (c.isUnread) n++;
      }
      WebNotify.setTitleCount(n);
    });
    store.incomingListeners.add((c, room, m) async {
      try {
        final hidden = WebNotify.tabHidden;
        if (!hidden && store.visibleRooms.contains(room.id)) return;
        if (store.isRoomMuted(room, contactKey: c.key) || store.tagMuted(c)) return;
        final net = store.networkOf(room) ?? Network.matrix;
        final group = store.isGroup(room);
        final text = notifText(m.msgtype, m.body);
        WebNotify.show('${c.name} · ${net.label}', group ? '${store.senderName(room, m.sender)} : $text' : text,
            tag: room.id, onClick: () => unawaited(openRoom(room.id)));
        Diag.count('notif_web');
      } catch (e, st) {
        Diag.error('notif_web', e, st);
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (_foreground) {
      // au retour : après la première synchro, on vérifie qu'aucune notification d'une conversation déjà lue n'est restée
      _resumeCheckAfter = store.syncCount;
      _scheduleCleanup();
      unawaited(Diag.upload(homeserver: store.api?.homeserver ?? '', token: store.api?.accessToken));
      if (isAndroid) {
        unawaited(WatchSupport.keepServiceOnPhone());
        unawaited(refreshService());
        // inscription push vérifiée à chaque retour (au plus une vraie réinscription par jour)
        if (store.loggedIn) unawaited(setupPush());
      }
    }
    if (isAndroid) {
      FlutterForegroundTask.sendDataToTask({'foreground': _foreground});
      unawaited(_updateSyncPause(state));
    }
  }

  /// Après la connexion : les autorisations sont demandées une fois, comme sur WhatsApp.
  Future<void> setupAfterLogin() async {
    if (!isAndroid) return;
    final p = await SharedPreferences.getInstance();
    if (p.getBool('bgAsked') == true) {
      await refreshService();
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
    await refreshService();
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

  /// Le service permanent (et sa notification) ne tourne qu'en secours : push pas encore confirmé,
  /// ou message programmé en attente d'envoi. Sinon le push suffit.
  Future<void> refreshService() async {
    if (!isAndroid || !store.loggedIn) return;
    try {
      final p = await SharedPreferences.getInstance();
      await p.reload();
      if (!(p.getBool('bgEnabled') ?? false)) return;
      final need = !pushOnlyMode(p) || p.getInt('outboxNext') != null;
      if (need) {
        await _startService();
      } else if (await FlutterForegroundTask.isRunningService) {
        await FlutterForegroundTask.stopService();
      }
    } catch (e, st) {
      Diag.error('service_choix', e, st);
    }
  }

  Timer? _widgetTimer;
  void _scheduleWidget() {
    _widgetTimer?.cancel();
    _widgetTimer = Timer(const Duration(seconds: 2), () => unawaited(publishWidget()));
  }

  /// « Me le rappeler » : une alarme du téléphone (appli fermée aussi).
  Future<void> _remind(String key, int? at) async {
    const ch = MethodChannel('fr.louis.messagerie/snap');
    final id = 60000 + (key.hashCode & 0xfffff);
    try {
      if (at == null) {
        await ch.invokeMethod('remindCancel', {'id': id});
      } else {
        final name = store.contactByKey(key)?.name ?? 'une conversation';
        await ch.invokeMethod('remind', {'id': id, 'at': at, 'title': 'Rappel : $name', 'body': 'Tu voulais y revenir'});
      }
    } catch (_) {}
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
    // montre connectée : « Messagerie connectée » reste sur le téléphone
    Timer(const Duration(seconds: 2), () => unawaited(WatchSupport.keepServiceOnPhone()));
  }

  /// Push (Firebase) : si le serveur publie une configuration, cet appareil s'inscrit pour être réveillé
  /// à chaque message. Sinon (ou en cas d'échec) rien ne change : la connexion habituelle continue.
  Future<void> setupPush() async {
    if (!isAndroid || store.api == null) return;
    try {
      final hs = store.api!.homeserver.replaceFirst(RegExp(r'/+$'), '');
      final res = await http.get(Uri.parse('$hs/app/push-config.json')).timeout(const Duration(seconds: 20));
      if (res.statusCode != 200) return;
      final cfg = jsonDecode(utf8.decode(res.bodyBytes));
      if (cfg is! Map || cfg['apiKey'] == null || cfg['appId'] == null) return;
      final token = await const MethodChannel('fr.louis.messagerie/snap')
          .invokeMethod<String>('pushInit', {'config': jsonEncode(cfg)})
          .timeout(const Duration(seconds: 30));
      if (token == null || token.isEmpty) return;
      final p = await SharedPreferences.getInstance();
      final day = DateTime.now().millisecondsSinceEpoch ~/ 86400000;
      // adresse de la passerelle : celle que le serveur indique (joignable à coup sûr par lui-même), sinon la sienne
      final gw = cfg['gateway'] is String && (cfg['gateway'] as String).startsWith('http')
          ? cfg['gateway'] as String
          : '$hs/_matrix/push/v1/notify';
      await p.setString('pushGateway', gw);
      // réinscription au plus une fois par jour, ou si le jeton ou la passerelle change
      if (p.getString('pushToken') == token && p.getInt('pushDay') == day && p.getString('pushGatewayDone') == gw) {
        return;
      }
      await store.api!.setPusher(
        pushkey: token,
        gatewayUrl: gw,
        deviceName: 'Android',
        format: 'event_id_only',
      );
      await p.setString('pushToken', token);
      await p.setString('pushGatewayDone', gw);
      await p.setInt('pushDay', day);
      await p.remove('pushTokenNew');
    } catch (_) {}
  }

  /// Batterie : appli en arrière-plan et service de notifications actif → une seule connexion (celle du service).
  Future<void> _updateSyncPause(AppLifecycleState state) async {
    if (state == AppLifecycleState.resumed) {
      store.setSyncPaused(false);
      return;
    }
    if (state != AppLifecycleState.paused && state != AppLifecycleState.hidden) return;
    try {
      if (!await backgroundEnabled()) return;
      final p = await SharedPreferences.getInstance();
      await p.reload();
      // en arrière-plan, le service ou le push prend le relais : une seule connexion
      if (!pushOnlyMode(p) && !await FlutterForegroundTask.isRunningService) return;
    } catch (_) {
      return;
    }
    if (!_foreground) store.setSyncPaused(true);
  }

  Timer? _cleanupTimer;
  int? _resumeCheckAfter;

  void _scheduleCleanup() {
    if (!_ready) return;
    _cleanupTimer?.cancel();
    _cleanupTimer = Timer(const Duration(milliseconds: 800), () => unawaited(_cleanup()));
  }

  /// Conversation ouverte : ses notifications de réactions (« Marie a réagi 👍 ») ont été vues, on les retire.
  Future<void> clearReactions(Iterable<String> roomIds) async {
    if (!_ready) return;
    for (final id in roomIds) {
      final nid = '$id|r'.hashCode;
      try {
        forgetNotifHistory(nid);
        await _plugin.cancel(id: nid);
      } catch (_) {}
    }
  }

  /// Une conversation lue (ici, sur un autre appareil ou dans l'appli d'origine) : sa notification disparaît.
  /// Plus aucun message non lu : toutes les notifications de messages disparaissent.
  Future<void> _cleanup() async {
    try {
      final byId = {for (final r in store.rooms.values) r.id.hashCode: r};
      final reactionIds = {for (final r in store.rooms.values) '${r.id}|r'.hashCode};
      final seenReactionIds = {
        if (_foreground)
          for (final id in store.visibleRooms) '$id|r'.hashCode
      };
      final anyUnread = store.rooms.values.any((r) => r.unread > 0 || r.markedUnread);
      if (isAndroid) {
        bool read(ActiveNotification n) {
          final id = n.id;
          if (id == null || (n.channelId != null && n.channelId != messagesChannelId && n.channelId != bannerChannelId)) return false;
          // réaction : disparaît dès que la conversation est vue (ouverte), sinon reste jusqu'à ce qu'on la balaie
          if (reactionIds.contains(id)) return seenReactionIds.contains(id);
          final r = byId[id];
          return r == null ? !anyUnread : (r.unread == 0 && !r.markedUnread);
        }

        final active = await _plugin.getActiveNotifications();
        final stale = active.where(read).toList();
        // journal : notifications de conversations lues encore affichées au retour dans l'appli
        // (le service d'arrière-plan aurait dû les retirer)
        final check = _resumeCheckAfter;
        if (check != null && store.syncCount > check) {
          _resumeCheckAfter = null;
          if (stale.isNotEmpty) {
            Diag.anomaly('notif_restee', {
              'quand': 'retour_appli',
              'n': stale.length,
              'conv': stale.map((n) => byId[n.id]?.id).whereType<String>().map(Diag.tag).toList(),
              'service': await backgroundEnabled(),
            });
          }
        }
        for (final n in stale) {
          forgetNotifHistory(n.id!);
          await _plugin.cancel(id: n.id!);
          Diag.count('notif_retiree');
        }
        if (stale.isNotEmpty) {
          final still = (await _plugin.getActiveNotifications()).where(read).length;
          if (still > 0) Diag.anomaly('notif_restee', {'quand': 'apres_retrait', 'n': still});
        }
      } else if (!anyUnread) {
        forgetNotifHistory(null);
        await _plugin.cancelAll();
      } else {
        for (final r in store.rooms.values) {
          if (r.unread == 0 && !r.markedUnread) {
            forgetNotifHistory(r.id.hashCode);
            await _plugin.cancel(id: r.id.hashCode);
          }
        }
      }
    } catch (e, st) {
      Diag.error('nettoyage_notifications', e, st);
    }
  }

  /// Réponse à une notification, appli ouverte ou en arrière-plan : réponse rapide, lu, ou ouvrir la conversation.
  Future<void> _onResponse(NotificationResponse r) async {
    final p = _payload(r.payload);
    if (p['mail'] is String) {
      await Desktop.instance.show();
      final nav = appNavigatorKey.currentState;
      if (nav != null) {
        nav.popUntil((r) => r.isFirst);
        nav.push(MaterialPageRoute(builder: (_) => const MailPage()));
      }
      return;
    }
    final roomId = p['room'] as String?;
    if (roomId == null) return;
    if (r.actionId == 'reply' || r.actionId == 'read' || r.actionId == 'code') {
      await handleNotificationAction(r);
      return;
    }
    if (roomId == kWatchTestRoom) return;
    await Desktop.instance.show(); // PC : la fenêtre revient si elle était rangée près de l'horloge
    await openRoom(roomId);
  }

  /// « Marie a coché « Lait » » dans une liste partagée (appli ouverte ; fermée, l'arrière-plan s'en charge).
  Future<void> _onListNotice(String roomId, String title, String text) async {
    if (!_ready) return;
    if (isAndroid && !_foreground && await backgroundEnabled()) return;
    if (await Dnd.blocks(favorite: false)) return;
    await showMessageNotification(
      _plugin,
      id: roomId.hashCode,
      title: '📝 $title · Liste partagée',
      body: text,
      roomId: roomId,
      eventId: null,
      canReply: false,
      lines: const [],
      network: 'Liste',
      unread: 0,
    );
  }

  /// Ouvre la conversation d'un salon (attend la première synchro si l'appli vient de démarrer).
  /// Une liste partagée s'ouvre dans l'onglet Listes.
  Future<void> openRoom(String roomId) async {
    if (store.sharedListRooms.contains(roomId)) {
      for (var i = 0; i < 40 && (cloud.listById(roomId) == null || appNavigatorKey.currentState == null); i++) {
        if (i == 4) unawaited(cloud.refresh());
        await Future.delayed(const Duration(milliseconds: 250));
      }
      final l = cloud.listById(roomId);
      final nav = appNavigatorKey.currentState;
      if (l == null || nav == null) return;
      nav.popUntil((r) => r.isFirst);
      nav.push(MaterialPageRoute(builder: (_) => ListPage(list: l)));
      return;
    }
    for (var i = 0; i < 60 && (store.rooms[roomId] == null || appNavigatorKey.currentState == null); i++) {
      await Future.delayed(const Duration(milliseconds: 250));
    }
    // appli lancée par la notification : la conversation s'ouvre avec tous ses messages
    await store.whenComplete;
    final room = store.rooms[roomId];
    final nav = appNavigatorKey.currentState;
    if (room == null || nav == null) return;
    nav.popUntil((r) => r.isFirst);
    nav.push(MaterialPageRoute(builder: (_) => ConversationPage(contactKey: store.contactKeyOf(room))));
  }

  /// « Marie a réagi 👍 à ton message » (option Réactions des réglages).
  Future<void> _onReaction(RoomInfo room, String sender, String key, Msg target) async {
    if (!_ready) return;
    if (isAndroid && !_foreground && await backgroundEnabled()) return; // l'arrière-plan s'en charge
    if (_foreground && !Desktop.inTray && store.visibleRooms.contains(room.id)) return;
    final c = store.contactByKey(store.contactKeyOf(room));
    if (c == null || store.isRoomMuted(room, contactKey: c.key) || store.tagMuted(c) || await Dnd.blocks(favorite: store.isFavorite(c.key))) return;
    final net = store.networkOf(room) ?? Network.matrix;
    final who = store.isGroup(room) ? store.senderName(room, sender) : c.name;
    await showMessageNotification(
      _plugin,
      id: '${room.id}|r'.hashCode,
      title: '${c.name} · ${net.label}',
      body: reactionText(who, key, notifText(target.msgtype, target.body)),
      roomId: room.id,
      eventId: null,
      canReply: false,
      lines: const [],
      network: net.label,
      unread: 0,
    );
  }

  Future<void> _onIncoming(Contact c, RoomInfo room, Msg m) async {
    if (!_ready) return;
    // appli fermée sur Android : c'est le service d'arrière-plan qui notifie
    if (isAndroid && !_foreground && await backgroundEnabled()) return;
    if (_foreground && !Desktop.inTray && store.visibleRooms.contains(room.id)) return;
    if (store.isRoomMuted(room, contactKey: c.key)) return; // pro coupé (mode Off travail)
    if (store.tagMuted(c)) return; // étiquette « Pas de notifications » (ex. Pub)
    if (await Dnd.blocks(favorite: store.isFavorite(c.key))) return; // « Ne pas déranger » (favoris autorisés)
    final net = store.networkOf(room) ?? Network.matrix;
    final group = store.isGroup(room);
    final who = group ? store.senderName(room, m.sender) : c.name;
    final text = notifText(m.msgtype, m.body);
    final mxc = group ? room.memberAvatars[m.sender] : store.avatarOf(c);
    if (mxc != null && store.api != null) {
      await loadNotifAvatars({m.sender: mxc}, store.api!.homeserver, store.api!.accessToken ?? '');
    }
    await showMessageNotification(
      _plugin,
      id: room.id.hashCode,
      title: '${c.name} · ${net.label}',
      body: group ? '$who : $text' : text,
      roomId: room.id,
      eventId: m.eventId,
      canReply: !net.viaPhone,
      lines: [NotifLine(who: who, key: m.sender, text: text, ts: m.ts)],
      network: net.label,
      groupName: group ? c.name : null,
      unread: room.unread,
    );
    Diag.count('notif_affichee');
  }
}

// ---------------------------------------------------------------------------
// Code partagé avec le service d'arrière-plan (qui tourne dans un isolat séparé).
// ---------------------------------------------------------------------------

Future<bool> initLocalNotifications(FlutterLocalNotificationsPlugin plugin,
    {void Function(NotificationResponse)? onTap}) async {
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
      onDidReceiveNotificationResponse: onTap,
      onDidReceiveBackgroundNotificationResponse: notificationActionInBackground,
    );
    return true;
  } catch (_) {
    return false;
  }
}

Map<String, dynamic> _payload(String? s) {
  try {
    return Map<String, dynamic>.from(jsonDecode(s ?? '{}') as Map);
  } catch (_) {
    return const {};
  }
}

/// Canal « messages » : importance maximale pour s'afficher en haut de l'écran, par-dessus les autres applis.
/// (nouvel identifiant : Android garde les réglages d'un canal déjà créé)
const messagesChannelId = 'messages_popup';

/// Texte court d'un message pour la notification (et la montre).
/// « Marie a réagi 👍 à « On se voit demain ? » ».
String reactionText(String who, String key, String target) {
  final t = target.replaceAll('\n', ' ').trim();
  final short = t.length > 40 ? '${t.substring(0, 40)}…' : t;
  return short.isEmpty ? '$who a réagi $key à ton message' : '$who a réagi $key à « $short »';
}

String notifText(String? msgtype, String body) {
  switch (msgtype) {
    case 'm.image':
      return '📷 Photo';
    case 'm.audio':
      return '🎤 Message vocal';
    case 'm.video':
      return '🎬 Vidéo';
    case 'm.file':
      return '📎 Fichier';
    case 'm.location':
      return '📍 Position';
  }
  // photo MMS en cours de récupération par la passerelle SMS
  if (body.startsWith('Waiting for attachment')) return '📷 Photo';
  return body;
}

/// Photos des personnes dans les notifications (mémoire du processus + petit cache disque) ; initiale sinon.
final Map<String, Uint8List> _avatarCache = {};

/// Photo déjà chargée par [loadNotifAvatars] (aussi pour les raccourcis du menu Partager).
Uint8List? notifAvatar(String key) => _avatarCache[key];

/// Télécharge (miniature 96 px) les photos manquantes : {personne: mxc}. Rapide et sans risque : une photo
/// qui ne vient pas en 5 s est simplement ignorée (l'initiale reste).
Future<void> loadNotifAvatars(Map<String, String> mxcByKey, String hs, String token) async {
  Directory? dir;
  try {
    dir = Directory('${(await getTemporaryDirectory()).path}/notif_avatars');
    if (!dir.existsSync()) dir.createSync(recursive: true);
  } catch (_) {}
  final client = http.Client();
  var downloads = 0; // au plus 3 téléchargements par notification : elle ne doit jamais attendre
  try {
    for (final e in mxcByKey.entries) {
      if (_avatarCache.containsKey(e.key) || !e.value.startsWith('mxc://')) continue;
      final parts = e.value.substring(6).split('/');
      if (parts.length < 2) continue;
      final f = dir == null ? null : File('${dir.path}/${e.value.hashCode.toUnsigned(32)}.img');
      try {
        if (f != null && f.existsSync()) {
          _avatarCache[e.key] = f.readAsBytesSync();
          continue;
        }
        if (++downloads > 3) continue;
        final r = await client.get(
            Uri.parse('${hs.replaceFirst(RegExp(r'/+$'), '')}/_matrix/client/v1/media/thumbnail/${parts[0]}/${parts[1]}'
                '?width=96&height=96&method=crop'),
            headers: {'Authorization': 'Bearer $token'}).timeout(const Duration(seconds: 5));
        if (r.statusCode == 200 && r.bodyBytes.isNotEmpty) {
          _avatarCache[e.key] = r.bodyBytes;
          f?.writeAsBytesSync(r.bodyBytes);
        }
      } catch (_) {}
    }
  } finally {
    client.close();
  }
}

/// Notification d'un message. Avec [lines] : présentation « conversation » (MessagingStyle), lue
/// correctement par les montres (Galaxy Watch / Wear OS, Garmin) : nom de l'expéditeur, réseau,
/// derniers messages, réponses rapides. Sans [lines] (ou en cas d'échec) : la présentation simple d'avant.
Future<void> showMessageNotification(FlutterLocalNotificationsPlugin plugin,
    {required int id,
    required String title,
    required String body,
    String? roomId,
    String? eventId,
    bool canReply = true,
    List<NotifLine> lines = const [],
    String? network,
    String? groupName,
    int? unread}) async {
  StyleInformation style = BigTextStyleInformation(body);
  var choices = const <String>[];
  if (lines.isNotEmpty) {
    try {
      final history = rememberNotifLines(id, lines, unread: unread);
      final net = network == null || network.isEmpty ? '' : ' · $network';
      final group = groupName != null;
      style = MessagingStyleInformation(
        const Person(name: 'Moi', key: 'moi'),
        conversationTitle: group ? '$groupName$net' : null,
        groupConversation: group,
        messages: [
          for (final l in history)
            Message(
                l.text,
                DateTime.fromMillisecondsSinceEpoch(l.ts),
                Person(
                    name: group ? l.who : '${l.who}$net',
                    key: l.key,
                    icon: _avatarCache[l.key] == null ? null : ByteArrayAndroidIcon(_avatarCache[l.key]!))),
        ],
      );
    } catch (_) {
      style = BigTextStyleInformation(body);
    }
  }
  if (canReply && roomId != null) choices = await WatchSupport.quickReplies();
  final face = lines.isEmpty || groupName != null ? null : _avatarCache[lines.last.key];
  String? code;
  try {
    // réglage lu dans les préférences : ce code tourne aussi appli fermée
    final p = await SharedPreferences.getInstance();
    if (p.getBool('copyCodes') ?? true) code = codeIn(lines.isEmpty ? body : lines.last.text);
  } catch (_) {}
  await _show(plugin, id, title, body, roomId, eventId, canReply, style, choices, face, code);
  // mode voiture : à part, il ne retarde ni n'empêche jamais une notification
  if (roomId != null && eventId != null && lines.isNotEmpty) {
    unawaited(readInCar(id: id, room: roomId, event: eventId, lines: lines, group: groupName, canReply: canReply));
  }
}

Future<void> _show(FlutterLocalNotificationsPlugin plugin, int id, String title, String body, String? roomId,
    String? eventId, bool canReply, StyleInformation style, List<String> choices, [Uint8List? face, String? code]) async {
  final stay = await bannerStaySeconds();
  await plugin.show(
    id: id,
    title: title,
    body: body,
    payload: roomId == null ? null : jsonEncode({'room': roomId, 'event': eventId, 'id': id, 'code': ?code}),
    notificationDetails: NotificationDetails(
      android: AndroidNotificationDetails(
        messagesChannelId,
        'Messages',
        channelDescription: 'Nouveaux messages WhatsApp, Messenger, SMS… en haut de l\'écran, avec réponse rapide',
        importance: Importance.max,
        priority: Priority.max,
        category: AndroidNotificationCategory.message,
        styleInformation: style,
        largeIcon: face == null ? null : ByteArrayAndroidBitmap(face),
        when: DateTime.now().millisecondsSinceEpoch,
        fullScreenIntent: stay > 0,
        actions: roomId == null
            ? null
            : [
                if (code != null)
                  // la notification reste tant que le code n'est pas vraiment copié
                  const AndroidNotificationAction('code', 'Copier le code', cancelNotification: false),
                const AndroidNotificationAction('read', 'Marquer comme lu', semanticAction: SemanticAction.markAsRead),
                // « Répondre » en dernier : à droite, sous le pouce
                if (canReply)
                  AndroidNotificationAction(
                    'reply',
                    'Répondre',
                    // sur la montre : réponses toutes prêtes + dictée / clavier
                    inputs: [AndroidNotificationActionInput(label: 'Ta réponse…', choices: choices)],
                    allowGeneratedReplies: true,
                    semanticAction: SemanticAction.reply,
                  ),
              ],
      ),
      windows: const WindowsNotificationDetails(),
    ),
  );
  if (stay > 0) await endBannerAfter(id, stay);
}

/// Réglages → Notifications → Durée du bandeau.
const bannerChoices = {
  '0': 'Normale (environ 5 secondes)',
  '8': '8 secondes',
  '10': '10 secondes',
  '15': '15 secondes',
  '20': '20 secondes',
  '30': '30 secondes',
  '60': '1 minute',
};

/// Combien de secondes garder le bandeau de la prochaine notification (réglage « Durée du bandeau »).
/// 0 = laisser faire Android : réglage « Normale », téléphone verrouillé, ou autre appareil.
/// Lu dans les préférences : ce code tourne aussi appli fermée.
Future<int> bannerStaySeconds() async {
  if (!Notifications.isAndroid) return 0;
  try {
    final secs = (await SharedPreferences.getInstance()).getInt('bannerSeconds') ?? 10;
    return secs > 0 && await bannerCanStay() ? secs : 0;
  } catch (_) {
    return 0;
  }
}

/// Réponse rapide ou « lu » depuis la notification, même appli fermée : envoi direct au serveur.
@pragma('vm:entry-point')
Future<void> notificationActionInBackground(NotificationResponse r) async {
  WidgetsFlutterBinding.ensureInitialized();
  await handleNotificationAction(r);
}

Future<void> handleNotificationAction(NotificationResponse r) async {
  final p = _payload(r.payload);
  final roomId = p['room'] as String?;
  if (roomId == null) return;
  if (roomId == kWatchTestRoom) {
    final plugin = FlutterLocalNotificationsPlugin();
    try {
      await initLocalNotifications(plugin);
      await WatchSupport.answerTest(plugin, r);
    } catch (_) {}
    return;
  }
  final prefs = await SharedPreferences.getInstance();
  await prefs.reload();
  final token = prefs.getString('token');
  final hs = (prefs.getString('hs') ?? kDefaultHomeserver).replaceFirst(RegExp(r'/+$'), '');
  if (token == null) return;
  final headers = {'Authorization': 'Bearer $token', 'Content-Type': 'application/json'};
  final room = Uri.encodeComponent(roomId);
  final plugin = FlutterLocalNotificationsPlugin();
  try {
    if (r.actionId == 'code') {
      final code = p['code'];
      if (code is! String) return;
      await copyInBackground(code);
    }
    if (r.actionId == 'reply') {
      final text = (r.input ?? '').trim();
      if (text.isEmpty) return;
      final txn = 'n${DateTime.now().millisecondsSinceEpoch}';
      final res = await http
          .put(Uri.parse('$hs/_matrix/client/v3/rooms/$room/send/m.room.message/$txn'),
              headers: headers, body: jsonEncode({'msgtype': 'm.text', 'body': text}))
          .timeout(const Duration(seconds: 20));
      if (res.statusCode >= 400) throw Exception('HTTP ${res.statusCode}');
    }
    final event = p['event'] as String?;
    if (event != null && event.startsWith('\$')) {
      final res = await http
          .post(Uri.parse('$hs/_matrix/client/v3/rooms/$room/receipt/m.read/${Uri.encodeComponent(event)}'),
              headers: headers, body: '{}')
          .timeout(const Duration(seconds: 20));
      if (res.statusCode >= 400) Diag.anomaly('lu_refuse', {'code': res.statusCode, 'action': r.actionId});
      // une réaction, un vote ou une modification arrivés après ce message laissaient la conversation
      // « non lue » dans l'appli : accusé privé jusqu'au dernier évènement s'il n'est pas un nouveau message
      try {
        final last = await http
            .get(Uri.parse('$hs/_matrix/client/v3/rooms/$room/messages?dir=b&limit=1'), headers: headers)
            .timeout(const Duration(seconds: 15));
        final chunk = last.statusCode == 200 ? (jsonDecode(utf8.decode(last.bodyBytes)) as Map)['chunk'] : null;
        final ev = chunk is List && chunk.isNotEmpty && chunk.first is Map ? chunk.first as Map : null;
        final id = ev?['event_id'];
        final me = prefs.getString('userId');
        if (id is String && id != event && (ev!['type'] != 'm.room.message' || ev['sender'] == me || r.actionId == 'reply')) {
          await http
              .post(Uri.parse('$hs/_matrix/client/v3/rooms/$room/receipt/m.read.private/${Uri.encodeComponent(id)}'),
                  headers: headers, body: '{}')
              .timeout(const Duration(seconds: 15));
        }
      } catch (_) {}
    }
    final nid = (p['id'] as num?)?.toInt() ?? roomId.hashCode;
    forgetNotifHistory(nid);
    await plugin.cancel(id: nid);
    Diag.count(switch (r.actionId) { 'reply' => 'reponse_depuis_notif', 'code' => 'code_copie', _ => 'lu_depuis_notif' });
    try {
      final still = await plugin
          .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
          ?.getActiveNotifications();
      if (still != null && still.any((n) => n.id == nid)) Diag.anomaly('notif_restee', {'quand': 'apres_lu_notif'});
    } catch (_) {}
  } catch (e, st) {
    Diag.error('action_notification', e, st);
    if (r.actionId == 'reply') {
      try {
        await initLocalNotifications(plugin);
        await plugin.show(
          id: roomId.hashCode,
          title: 'Réponse non envoyée',
          body: 'Ouvre Messagerie pour réessayer : ${r.input ?? ''}',
          payload: jsonEncode({'room': roomId}),
          notificationDetails: const NotificationDetails(
            android: AndroidNotificationDetails(messagesChannelId, 'Messages', importance: Importance.max, priority: Priority.max),
          ),
        );
      } catch (_) {}
    }
  }
}

/// Salons à ne pas notifier maintenant (service d'arrière-plan) : bloqués, plus les salons pro
/// si le pro est coupé à cette heure-ci (mode « auto » recalculé à chaque fois, appli fermée comprise).
Set<String> mutedRoomsNow(SharedPreferences p, DateTime now) {
  final out = (p.getStringList('blockedRooms') ?? const <String>[]).toSet();
  Map? rule;
  try {
    final raw = p.getString('proRule');
    if (raw != null) rule = jsonDecode(raw) as Map?;
  } catch (_) {}
  if (AppSettings.proMutedByRule(rule, now)) out.addAll(p.getStringList('proMuteRooms') ?? const <String>[]);
  // conversations coupées par l'utilisateur : jusqu'à une heure (ms), 0 = toujours
  try {
    final m = jsonDecode(p.getString('mutedUntil') ?? '{}');
    if (m is Map) {
      for (final e in m.entries) {
        final until = e.value is num ? (e.value as num).toInt() : -1;
        if (until == 0 || until > now.millisecondsSinceEpoch) out.add('${e.key}');
      }
    }
  } catch (_) {}
  return out;
}

/// Push confirmé (un push reçu ces 7 derniers jours, et le réveil par push fonctionne) : le service
/// permanent et sa notification « Messagerie connectée » ne sont plus nécessaires.
bool pushOnlyMode(SharedPreferences p) {
  if (p.getString('pushToken') == null) return false;
  if ((p.getInt('pushWakeFail') ?? 0) >= 3) return false;
  // push peu fiable ces derniers jours (pushs perdus, ou Firebase qui les ralentit) : connexion permanente en secours
  if (pushDegraded(p)) return false;
  final at = p.getInt('pushOkAt') ?? 0;
  return DateTime.now().millisecondsSinceEpoch - at < 7 * 24 * 3600 * 1000;
}

/// Push jugé peu fiable : un rattrapage a trouvé des messages que le push n'avait pas apportés (3 fois en 24 h),
/// ou Firebase a ralenti le push urgent d'un vrai message (vu par PushService). Dure 3 jours, puis le push seul est retenté.
/// 2.9.97 : nouvelles clés (…2) pour repartir de zéro. En 2.9.96 les pushs « compteur » (message lu ailleurs),
/// que Firebase ralentit forcément, relançaient sans fin la notification permanente « Messagerie connectée ».
bool pushDegraded(SharedPreferences p, {int? now}) {
  final t = now ?? DateTime.now().millisecondsSinceEpoch;
  if ((p.getInt('pushDegradedUntil2') ?? 0) > t) return true;
  final down = p.getInt('pushDowngradeAt2') ?? 0;
  return t - down < 3 * 24 * 3600 * 1000;
}

/// Un rattrapage a affiché un message que le push aurait dû apporter.
Future<void> notePushMiss(SharedPreferences p, {int? now}) async {
  final t = now ?? DateTime.now().millisecondsSinceEpoch;
  final misses = [
    for (final x in (p.getString('pushMisses2') ?? '').split(','))
      if (int.tryParse(x) != null && t - int.parse(x) < 24 * 3600 * 1000) int.parse(x),
    t,
  ];
  await p.setString('pushMisses2', misses.join(','));
  if (misses.length >= 3) await p.setInt('pushDegradedUntil2', t + 3 * 24 * 3600 * 1000);
  // journal après les écritures : son reload() lancé en parallèle pourrait sinon effacer pushDegradedUntil2 du cache
  Diag.count('push_manque_rattrape');
  if (misses.length >= 3) Diag.anomaly('push_peu_fiable', {'manques_24h': misses.length});
}

/// Widget de l'écran d'accueil : conversations non lues, mises à jour après chaque synchro.
Future<void> publishWidget({MethodChannel ch = const MethodChannel('fr.louis.messagerie/snap')}) async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android || !store.loggedIn) return;
  try {
    final unread = store.contacts().where((c) => c.isUnread && !store.hiddenInAll(c) && !store.tagMuted(c)).toList();
    final items = [
      // photo, vocal, fichier : « 📷 Photo » plutôt que le nom du fichier
      for (final c in unread.take(3)) '${c.name} : ${notifText(c.lastMsg?.msgtype, c.lastMsg?.body ?? '').replaceAll('\n', ' ')}',
    ];
    final json = jsonEncode({'unread': unread.length, 'items': items});
    final p = await SharedPreferences.getInstance();
    if (p.getString('widgetData') == json) return;
    await p.setString('widgetData', json);
    await ch.invokeMethod('widgetUpdate');
  } catch (_) {}
}

/// Réveil par push, appli fermée et sans service : une synchro, les notifications, puis tout s'arrête.
/// Lancé par Android (PushWake.kt) à chaque push.
Future<void> pushWake() async {
  Diag.source = 'push';
  const ch = MethodChannel('fr.louis.messagerie/pushwake');
  final s = _BackgroundSync();
  var again = true;
  // réveil de rattrapage (toutes les ~15 min, Rattrapage dans Push.kt) plutôt qu'un vrai push ?
  var catchup = false;
  try {
    final p = await SharedPreferences.getInstance();
    await p.reload();
    final at = p.getInt('catchupAt') ?? 0;
    catchup = DateTime.now().millisecondsSinceEpoch - at < 60000;
    if (catchup) await p.remove('catchupAt');
  } catch (_) {}
  try {
    await initLocalNotifications(s._plugin);
  } catch (_) {}
  while (again) {
    try {
      final p = await SharedPreferences.getInstance();
      await p.reload();
      s.shown = 0;
      await s.syncOnce(p, longPoll: false);
      Diag.count(catchup ? 'rattrapage_ok' : 'push_reveil_ok');
      // le rattrapage a trouvé un message que le push n'avait pas apporté : noté (3 en 24 h → secours)
      if (catchup && s.shown > 0 && pushOnlyMode(p)) await notePushMiss(p);
      await s.ensurePusher(p);
    } catch (e, st) {
      Diag.error(catchup ? 'rattrapage' : 'push_reveil', e, st);
    }
    // notifications faites : Android n'attend plus (pas de notification de secours)
    try {
      await ch.invokeMethod('synced');
    } catch (_) {}
    await s.checkMail(await SharedPreferences.getInstance());
    // puis les conversations, préparées pour une ouverture instantanée (pas au rattrapage sans nouveauté : batterie)
    if (!catchup || s.shown > 0) {
      try {
        await store.warmUp().timeout(const Duration(seconds: 40));
        await publishWidget(ch: ch);
      } catch (e, st) {
        Diag.error('prechargement', e, st);
      }
    }
    catchup = false;
    try {
      again = await ch.invokeMethod<bool>('done') ?? false;
    } catch (_) {
      again = false;
    }
  }
}

/// Le serveur envoie à l'heure (il regarde toutes les 15 s), l'appli ouverte prend le relais après 60 s, et ce
/// service en dernier. Tous à la même seconde, un message pouvait partir en double, surtout un envoi à plusieurs.
const kOutboxGrace = Duration(seconds: 90);

/// Messages programmés arrivés à l'heure : envoyés d'ici, même appli fermée. La liste est partagée
/// (compte Matrix) : on retire d'abord les messages de la liste, puis on envoie, pour qu'un seul
/// appareil les envoie. Le numéro de transaction fixe évite tout doublon avec l'appli.
/// Un envoi qui échoue (réseau coupé…) est remis dans la liste : il repart au passage suivant, jamais perdu.
Future<void> sendDueOutbox(http.Client client, SharedPreferences p, String hs, String token, String? me,
    {DateTime? now}) async {
  final next = p.getInt('outboxNext');
  final t = (now ?? DateTime.now()).subtract(kOutboxGrace).millisecondsSinceEpoch;
  if (next == null || next > t || me == null) return;
  final h = {'Authorization': 'Bearer $token', 'Content-Type': 'application/json'};
  final url = Uri.parse('$hs/_matrix/client/v3/user/${Uri.encodeComponent(me)}/account_data/${Outbox.type}');
  Future<void> publishNext(Outbox box) async {
    final rest = box.items.map((x) => x.at).whereType<int>().toList()..sort();
    rest.isEmpty ? await p.remove('outboxNext') : await p.setInt('outboxNext', rest.first);
  }

  try {
    final r = await client.get(url, headers: h).timeout(const Duration(seconds: 20));
    if (r.statusCode == 404) {
      await p.remove('outboxNext');
      return;
    }
    if (r.statusCode != 200) return;
    final box = Outbox.fromJson(jsonDecode(utf8.decode(r.bodyBytes)) as Map);
    final stash = p.getString('outboxFailed');
    if (stash != null) {
      try {
        final old = Outbox.fromJson(jsonDecode(stash) as Map);
        box.items.addAll(old.items.where((f) => !box.items.any((x) => x.id == f.id)));
      } catch (_) {}
    }
    final due = box.items.where((x) => x.at != null && x.at! <= t).toList();
    box.items.removeWhere((x) => due.any((d) => d.id == x.id));
    await publishNext(box);
    if (due.isEmpty) return;
    final put = await client.put(url, headers: h, body: jsonEncode(box.toJson())).timeout(const Duration(seconds: 20));
    if (put.statusCode != 200) return;
    if (stash != null) await p.remove('outboxFailed');
    final failed = <OutboxItem>[];
    for (final d in due) {
      final content = <String, dynamic>{'msgtype': 'm.text', 'body': d.text};
      if (d.replyTo != null) {
        content['m.relates_to'] = {
          'm.in_reply_to': {'event_id': d.replyTo}
        };
      }
      final send = Uri.parse(
          '$hs/_matrix/client/v3/rooms/${Uri.encodeComponent(d.roomId)}/send/m.room.message/sched-${Uri.encodeComponent(d.id)}');
      var ok = false;
      try {
        final s = await client.put(send, headers: h, body: jsonEncode(content)).timeout(const Duration(seconds: 30));
        ok = s.statusCode == 200;
      } catch (_) {}
      Diag.count(ok ? 'programme_envoye_fond' : 'programme_echec_fond');
      if (!ok) failed.add(d);
    }
    if (failed.isEmpty) return;
    // remis dans la liste (relue : un autre appareil a pu la changer entre-temps)
    try {
      final again = await client.get(url, headers: h).timeout(const Duration(seconds: 20));
      final latest = again.statusCode == 200 ? Outbox.fromJson(jsonDecode(utf8.decode(again.bodyBytes)) as Map) : box;
      latest.items.addAll(failed.where((f) => !latest.items.any((x) => x.id == f.id)));
      await client.put(url, headers: h, body: jsonEncode(latest.toJson())).timeout(const Duration(seconds: 20));
      await publishNext(latest);
    } catch (_) {
      // dernier recours (réseau coupé) : gardés sur le téléphone, remis dans la liste au prochain passage
      await p.setString('outboxFailed', jsonEncode(Outbox(failed).toJson()));
      await p.setInt('outboxNext', failed.map((f) => f.at!).reduce((a, b) => a < b ? a : b));
    }
  } catch (e, st) {
    Diag.error('programme_fond', e, st);
  }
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

  ServerSocket? _pokeServer;
  Completer<void>? _poke;

  /// Notifications de messages affichées depuis la remise à zéro (rattrapage : le push en a-t-il manqué ?).
  int shown = 0;

  /// Inscription push entretenue même appli jamais ouverte : jeton Firebase renouvelé par Android, ou
  /// inscription vieille de plus d'un jour (le serveur a pu l'oublier après des échecs) → refaite ici.
  Future<void> ensurePusher(SharedPreferences p) async {
    final token = p.getString('token');
    final gw = p.getString('pushGateway');
    final key = p.getString('pushTokenNew') ?? p.getString('pushToken');
    if (token == null || gw == null || key == null) return;
    final day = DateTime.now().millisecondsSinceEpoch ~/ 86400000;
    if (key == p.getString('pushToken') && p.getInt('pushDay') == day && p.getString('pushGatewayDone') == gw) return;
    final hs = p.getString('hs') ?? kDefaultHomeserver;
    try {
      final r = await _http
          .post(Uri.parse('$hs/_matrix/client/v3/pushers/set'),
              headers: {'Authorization': 'Bearer $token', 'Content-Type': 'application/json'},
              body: jsonEncode({
                'kind': 'http',
                'app_id': 'fr.louis.messagerie',
                'pushkey': key,
                'app_display_name': 'Messagerie',
                'device_display_name': 'Android',
                'lang': 'fr',
                'data': {'url': gw, 'format': 'event_id_only'},
                'append': false,
              }))
          .timeout(const Duration(seconds: 20));
      if (r.statusCode != 200) return;
      await p.setString('pushToken', key);
      await p.setString('pushGatewayDone', gw);
      await p.setInt('pushDay', day);
      await p.remove('pushTokenNew');
      Diag.count('push_reinscrit_fond');
    } catch (_) {}
  }

  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {
    Diag.source = 'fond';
    Diag.count('service_demarre');
    await initLocalNotifications(_plugin);
    // le push (Firebase) frappe à cette porte locale pour déclencher une synchro immédiate
    try {
      _pokeServer = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final p = await SharedPreferences.getInstance();
      await p.setInt('pokePort', _pokeServer!.port);
      _pokeServer!.listen((s) async {
        s.destroy();
        final p = await SharedPreferences.getInstance();
        await p.setInt('pushOkAt', DateTime.now().millisecondsSinceEpoch);
        Diag.count('push_recu');
        final c = _poke;
        if (c != null && !c.isCompleted) c.complete();
      });
    } catch (_) {}
    unawaited(_loop());
  }

  /// Mode push : un push a bien été reçu ces dernières 48 h. Sinon, connexion permanente comme avant.
  bool _pushMode(SharedPreferences p) {
    if (_pokeServer == null) return false;
    final at = p.getInt('pushOkAt') ?? 0;
    return DateTime.now().millisecondsSinceEpoch - at < 48 * 3600 * 1000;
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
    int? port;
    try {
      port = _pokeServer?.port;
      await _pokeServer?.close();
    } catch (_) {}
    // service arrêté : le push ne doit plus frapper à cette porte (sinon il croirait le message traité)
    try {
      final p = await SharedPreferences.getInstance();
      if (port != null && p.getInt('pokePort') == port) await p.remove('pokePort');
    } catch (_) {}
  }

  @override
  void onNotificationPressed() => FlutterForegroundTask.launchApp();

  Future<void> _loop() async {
    var backoff = 5;
    while (_running) {
      final p = await SharedPreferences.getInstance();
      await p.reload();
      if (p.getString('token') == null) {
        await Future.delayed(const Duration(minutes: 1));
        continue;
      }
      final push = p.getString('bgSince') != null && _pushMode(p);
      try {
        if (!await syncOnce(p, longPoll: !push)) {
          await Future.delayed(const Duration(minutes: 5));
          continue;
        }
        backoff = 5;
        await ensurePusher(p);
        await checkMail(p);
        if (push && pushOnlyMode(p) && p.getInt('outboxNext') == null) {
          // le push marche : plus besoin de rester connecté, ni de la notification permanente.
          // Chaque push réveille désormais l'appli le temps d'afficher le message (voir pushWake).
          Diag.count('service_arrete_push');
          _running = false;
          await FlutterForegroundTask.stopService();
          return;
        }
        if (push) {
          // en attente du prochain push ; synchro de secours toutes les 5 min au cas où un push se perdrait
          _poke = Completer<void>();
          var wait = const Duration(minutes: 5);
          final next = p.getInt('outboxNext');
          if (next != null) {
            // un message programmé : réveil juste après son heure, au cas où le serveur ne l'aurait pas envoyé
            final d = Duration(milliseconds: next - DateTime.now().millisecondsSinceEpoch + kOutboxGrace.inMilliseconds + 1000);
            if (d < wait) wait = d.isNegative ? Duration.zero : d;
          }
          await Future.any([_poke!.future, Future.delayed(wait)]);
        }
      } catch (e) {
        Diag.count('fond_sync_erreur');
        await Future.delayed(Duration(seconds: backoff));
        backoff = (backoff * 2).clamp(5, 120);
      }
    }
  }

  /// Une synchro : messages programmés dus, nouveaux messages → notifications, notifications lues → retirées.
  /// false si le serveur refuse la session.
  Future<bool> syncOnce(SharedPreferences p, {required bool longPoll}) async {
    final token = p.getString('token');
    final hs = p.getString('hs') ?? kDefaultHomeserver;
    final me = p.getString('userId');
    if (token == null) return true;
    await sendDueOutbox(_http, p, hs, token, me);
    final since = p.getString('bgSince');
    final filter = jsonEncode({
      'room': {
        'timeline': {
          'limit': since == null ? 0 : 20,
          'types': ['m.room.message', 'm.sticker', 'org.matrix.msc3381.poll.start', 'm.poll.start', 'm.reaction', AppStore.listNoticeType]
        },
        'state': {'lazy_load_members': true, 'types': ['m.room.member', 'm.room.name', 'm.bridge']},
        'ephemeral': {'types': ['m.receipt']},
        'account_data': {'not_types': ['*']},
      },
      'account_data': {'not_types': ['*']},
      'presence': {'not_types': ['*']},
    });
    final uri = Uri.parse('$hs/_matrix/client/v3/sync').replace(queryParameters: {
      'filter': filter,
      if (since != null) 'since': since,
      // le serveur garde la connexion ouverte et répond à l'instant où un message arrive ;
      // sans message, le téléphone se reconnecte toutes les 60 s ; coupure détectée en 75 s au plus
      'timeout': since == null || !longPoll ? '0' : '60000',
    });
    final res =
        await _http.get(uri, headers: {'Authorization': 'Bearer $token'}).timeout(const Duration(seconds: 75));
    if (res.statusCode == 401) {
      Diag.anomaly('fond_session_refusee');
      return false;
    }
    if (res.statusCode >= 400) throw Exception('HTTP ${res.statusCode}');
    final data = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
    blockedRooms = mutedRoomsNow(p, DateTime.now());
    _loadAppNames(p, hs, token);
    final accepted = await _acceptInvites(data, hs, token);
    if (since != null) await _clearRead(data);
    // « Ne pas déranger » : rien, ou seulement les favoris s'ils sont autorisés
    var dndAll = false;
    try {
      final dnd = await Dnd.load();
      if (dnd.activeAt(DateTime.now())) {
        if (!dnd.allowFavorites) {
          dndAll = true;
        } else {
          final fav = (p.getStringList('favRooms') ?? const <String>[]).toSet();
          final join = data['rooms']?['join'];
          if (join is Map) blockedRooms.addAll(join.keys.map((k) => '$k').where((id) => !fav.contains(id)));
        }
      }
    } catch (e, st) {
      Diag.error('dnd_fond', e, st);
    }
    if (since != null && !_appInForeground && !dndAll) {
      await _notify(data, me);
      try {
        await _notifyReactions(data, me, hs, token, p);
      } catch (e, st) {
        Diag.error('reaction_fond', e, st);
      }
    }
    await _clearReactionUnread(data, me, hs, token);

    await p.setString('bgSince', data['next_batch'] as String);
    // conversation tout juste rejointe : ses messages arrivent à la synchro suivante, faite tout de suite
    if (accepted > 0 && !_afterInvite) {
      _afterInvite = true;
      try {
        await syncOnce(p, longPoll: false);
      } finally {
        _afterInvite = false;
      }
    }
    return true;
  }

  bool _afterInvite = false;

  // Noms tels que l'appli les affiche (contacts fusionnés, renommés), écrits par l'appli : jamais d'identifiant.
  Map<String, List> _appRooms = {};
  Map<String, String> _appPeople = {};
  Map<String, String> _appAvatars = {};
  final Map<String, String> _fetchedNames = {};
  String _hs = '';
  String _token = '';

  void _loadAppNames(SharedPreferences p, String hs, String token) {
    _hs = hs;
    _token = token;
    try {
      final j = jsonDecode(p.getString('notifNames') ?? '{}') as Map;
      _appRooms = {for (final e in ((j['r'] as Map?) ?? const {}).entries) '${e.key}': e.value as List};
      _appPeople = {for (final e in ((j['s'] as Map?) ?? const {}).entries) '${e.key}': '${e.value}'};
      _appAvatars = {for (final e in ((j['a'] as Map?) ?? const {}).entries) '${e.key}': '${e.value}'};
    } catch (_) {}
  }

  /// Nom d'une personne : celui de l'appli, sinon celui de la conversation (évènements reçus), sinon
  /// demandé au serveur, sinon un nom de secours lisible (« Contact Messenger », numéro).
  Future<String> _personName(String roomId, String userId, Map<String, String> fromSync) async {
    final known = [_appPeople[userId], fromSync[userId], _fetchedNames[userId]]
        .where((n) => n != null && n.isNotEmpty && !AppStore.isPlaceholderName(n))
        .firstOrNull;
    if (known != null) return AppStore.cleanName(known);
    try {
      final r = await _http
          .get(
              Uri.parse(
                  '$_hs/_matrix/client/v3/rooms/${Uri.encodeComponent(roomId)}/state/m.room.member/${Uri.encodeComponent(userId)}'),
              headers: {'Authorization': 'Bearer $_token'})
          .timeout(const Duration(seconds: 10));
      final dn = r.statusCode == 200 ? (jsonDecode(utf8.decode(r.bodyBytes)) as Map)['displayname'] : null;
      if (dn is String && dn.trim().isNotEmpty && !AppStore.isPlaceholderName(dn)) {
        return AppStore.cleanName(_fetchedNames[userId] = dn);
      }
    } catch (_) {}
    return AppStore.friendlyId(userId);
  }

  /// E-mails (réglage « E-mails » : aucun, importants, tous), au plus toutes les 4 min. Fait après les messages,
  /// pour ne jamais retarder leurs notifications.
  Future<void> checkMail(SharedPreferences p) async {
    final token = p.getString('token');
    if (token == null || _appInForeground || await Dnd.active()) return;
    try {
      await checkMailInBackground(_plugin, _http, p, p.getString('hs') ?? kDefaultHomeserver, token, p.getString('userId'));
    } catch (e, st) {
      Diag.error('mail_fond', e, st);
    }
  }

  /// Conversation « non lue » seulement à cause de réactions : compteur remis à zéro (accusé privé).
  Future<void> _clearReactionUnread(Map<String, dynamic> data, String? me, String hs, String token) async {
    final join = data['rooms']?['join'];
    if (join is! Map) return;
    for (final e in join.entries) {
      if (e.value is! Map) continue;
      final id = reactionOnlyUnread(e.value as Map, me);
      if (id == null) continue;
      try {
        await _http
            .post(Uri.parse('$hs/_matrix/client/v3/rooms/${Uri.encodeComponent('${e.key}')}/receipt/m.read.private/${Uri.encodeComponent(id)}'),
                headers: {'Authorization': 'Bearer $token', 'Content-Type': 'application/json'}, body: '{}')
            .timeout(const Duration(seconds: 15));
      } catch (_) {}
    }
  }

  /// « Marie a réagi 👍 à ton message » : réactions des autres à mes messages (option Réactions).
  Future<void> _notifyReactions(Map<String, dynamic> data, String? me, String hs, String token, SharedPreferences p) async {
    if (p.getBool('notifyReactions') == false || me == null) return;
    final join = data['rooms']?['join'];
    if (join is! Map) return;
    final h = {'Authorization': 'Bearer $token'};
    final now = DateTime.now().millisecondsSinceEpoch;
    var shown = 0;
    for (final entry in join.entries) {
      final roomId = '${entry.key}';
      final room = entry.value;
      if (room is! Map || blockedRooms.contains(roomId)) continue;
      final events = ((room['timeline']?['events'] as List?) ?? const []).whereType<Map>();
      for (final ev in events) {
        if (ev['type'] != 'm.reaction' || ev['sender'] == me || ev['sender'] is! String) continue;
        final ts = ev['origin_server_ts'] is num ? (ev['origin_server_ts'] as num).toInt() : now;
        if (now - ts > kNotifMaxAge.inMilliseconds || shown >= kMaxNotifRooms) continue;
        final rel = ev['content'] is Map ? ev['content']['m.relates_to'] : null;
        if (rel is! Map || rel['event_id'] is! String) continue;
        final r = Uri.encodeComponent(roomId);
        final target = await _http
            .get(Uri.parse('$hs/_matrix/client/v3/rooms/$r/event/${Uri.encodeComponent(rel['event_id'] as String)}'), headers: h)
            .timeout(const Duration(seconds: 15));
        if (target.statusCode != 200) continue;
        final t = jsonDecode(utf8.decode(target.bodyBytes));
        if (t is! Map || t['sender'] != me) continue; // seulement les réactions à MES messages
        final sender = ev['sender'] as String;
        final who = await _personName(roomId, sender, const {});
        final app = _appRooms[roomId];
        final c = t['content'] is Map ? t['content'] as Map : const {};
        final net = app != null && app.length > 2 && '${app[2]}'.isNotEmpty ? '${app[2]}' : _networkLabel(null, sender);
        await showMessageNotification(
          _plugin,
          id: '$roomId|r'.hashCode,
          title: '${app != null ? app[0] : who} · $net',
          body: reactionText(who, '${rel['key'] ?? ''}', notifText(c['msgtype']?.toString(), c['body']?.toString() ?? '')),
          roomId: roomId,
          canReply: false,
          unread: 0,
        );
        shown++;
        Diag.count('reaction_notifiee_fond');
      }
    }
  }

  /// Nouvelle conversation créée par une passerelle (invitation) : acceptée tout de suite, même appli
  /// fermée, pour que ses messages arrivent et notifient (sinon elle resterait invisible).
  Future<int> _acceptInvites(Map<String, dynamic> data, String hs, String token) async {
    final invite = data['rooms']?['invite'];
    if (invite is! Map) return 0;
    var ok = 0;
    for (final id in invite.keys) {
      try {
        final r = await _http
            .post(Uri.parse('$hs/_matrix/client/v3/join/${Uri.encodeComponent('$id')}'),
                headers: {'Authorization': 'Bearer $token', 'Content-Type': 'application/json'}, body: '{}')
            .timeout(const Duration(seconds: 20));
        if (r.statusCode == 200) ok++;
        Diag.count(r.statusCode == 200 ? 'invitation_acceptee_fond' : 'invitation_echec_fond');
      } catch (_) {
        Diag.count('invitation_echec_fond');
      }
    }
    return ok;
  }

  /// Conversation lue ailleurs (appli, autre appareil, WhatsApp…) : on retire sa notification.
  Future<void> _clearRead(Map<String, dynamic> data) async {
    final join = data['rooms']?['join'];
    if (join is! Map) return;
    for (final entry in join.entries) {
      final room = entry.value;
      if (room is! Map) continue;
      final n = room['unread_notifications']?['notification_count'];
      if (n is num && n == 0) {
        final id = (entry.key as String).hashCode;
        try {
          final shown = await _shownIds();
          forgetNotifHistory(id);
          await _plugin.cancel(id: id);
          if (shown.contains(id)) {
            Diag.count('notif_retiree_fond');
            if ((await _shownIds()).contains(id)) {
              Diag.anomaly('notif_restee', {'quand': 'lu_ailleurs_fond', 'conv': Diag.tag(entry.key as String)});
            }
          }
        } catch (e, st) {
          Diag.error('retrait_fond', e, st);
        }
      }
    }
  }

  Future<Set<int>> _shownIds() async {
    final list = await _plugin
        .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
        ?.getActiveNotifications();
    return {for (final n in list ?? const <ActiveNotification>[]) if (n.id != null) n.id!};
  }

  Future<void> _notify(Map<String, dynamic> data, String? me) async {
    final join = data['rooms']?['join'];
    if (join is! Map) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    int tsOf(Map e) => e['origin_server_ts'] is num ? (e['origin_server_ts'] as num).toInt() : now;
    // Vrais nouveaux messages non lus seulement : ni l'historique rapatrié par une passerelle (reconnexion
    // Messenger…), ni ce qui est déjà lu sur le réseau d'origine. Plusieurs dizaines de conversations
    // d'un coup : seules les plus récentes notifient, les autres restent non lues dans l'appli.
    final fresh = <String, List<Map>>{};
    for (final entry in join.entries) {
      final room = entry.value;
      if (room is! Map || entry.key is! String) continue;
      if (room['unread_notifications']?['notification_count'] == 0) continue;
      final events = ((room['timeline']?['events'] as List?) ?? const []).whereType<Map>().toList();
      var readTs = 0;
      for (final ev in ((room['ephemeral']?['events'] as List?) ?? const []).whereType<Map>()) {
        if (ev['type'] != 'm.receipt' || ev['content'] is! Map) continue;
        (ev['content'] as Map).forEach((eventId, kinds) {
          final mine = kinds is Map && kinds['m.read'] is Map && (kinds['m.read'] as Map).containsKey(me);
          if (!mine) return;
          final e = events.where((e) => e['event_id'] == eventId).firstOrNull;
          if (e != null && tsOf(e) > readTs) readTs = tsOf(e);
        });
      }
      fresh[entry.key as String] = [
        for (final e in events)
          if (tsOf(e) > readTs && now - tsOf(e) < kNotifMaxAge.inMilliseconds) e
      ];
    }
    int newestOf(String id) => fresh[id]!.fold(0, (a, e) => tsOf(e) > a ? tsOf(e) : a);
    final allowed = (fresh.keys.where((id) => fresh[id]!.isNotEmpty).toList()
          ..sort((a, b) => newestOf(b).compareTo(newestOf(a))))
        .take(kMaxNotifRooms)
        .toSet();
    for (final entry in join.entries) {
      if (!allowed.contains(entry.key)) continue;
      if (blockedRooms.contains(entry.key)) continue;
      // une conversation au contenu bizarre n'empêche jamais les notifications des autres
      try {
        await _notifyRoom(entry, fresh, me);
      } catch (e, st) {
        Diag.error('notif_fond_salon', e, st);
      }
    }
  }

  Future<void> _notifyRoom(MapEntry entry, Map<String, List<Map>> fresh, String? me) async {
    {
      final room = entry.value as Map;
      // déjà lu (ici ou ailleurs) dans la même synchro : pas de notification qui resterait affichée
      if (room['unread_notifications']?['notification_count'] == 0) return;
      final names = <String, String>{};
      final avatars = <String, String>{};
      String? roomName;
      String? protocol;
      final states = [
        ...((room['state']?['events'] as List?) ?? const []),
        ...((room['timeline']?['events'] as List?) ?? const []),
      ];
      for (final ev in states) {
        // un évènement sans contenu (effacé, bizarre) est ignoré, il n'annule jamais la notification
        if (ev is! Map) continue;
        final c = ev['content'];
        if (c is! Map) continue;
        if (ev['type'] == 'm.room.member' && c['displayname'] is String && ev['state_key'] is String &&
            !AppStore.isPlaceholderName(c['displayname'] as String)) {
          names[ev['state_key']] = c['displayname'];
        }
        if (ev['type'] == 'm.room.member' && c['avatar_url'] is String && ev['state_key'] is String) {
          avatars[ev['state_key']] = c['avatar_url'];
        }
        if (ev['type'] == 'm.room.name' && c['name'] is String && !AppStore.isPlaceholderName(c['name'] as String)) {
          roomName = c['name'];
        }
        if (ev['type'] == 'm.bridge' && c['protocol'] is Map) protocol = c['protocol']['id']?.toString();
      }
      final events = fresh[entry.key]!;
      // liste partagée : « Marie a coché « Lait » »
      final notices = events
          .where((e) => e['type'] == AppStore.listNoticeType && e['sender'] != me && e['sender'] is String && e['content'] is Map)
          .toList();
      if (notices.isNotEmpty) {
        final n = notices.last;
        final c = n['content'] as Map;
        final who = await _personName(entry.key as String, n['sender'] as String, names);
        await showMessageNotification(
          _plugin,
          id: (entry.key as String).hashCode,
          title: '📝 ${c['title'] ?? roomName ?? 'Liste'} · Liste partagée',
          body: '$who ${c['says'] ?? 'a modifié la liste'}${notices.length > 1 ? '  (+${notices.length - 1})' : ''}',
          roomId: entry.key as String,
          eventId: null,
          canReply: false,
          lines: const [],
          network: 'Liste',
          unread: 0,
        );
        shown++;
        return;
      }
      final msgs = events.where((e) =>
          (e['type'] == 'm.room.message' ||
              e['type'] == 'm.sticker' ||
              e['type'] == 'org.matrix.msc3381.poll.start' ||
              e['type'] == 'm.poll.start') &&
          e['sender'] != me &&
          e['sender'] is String &&
          e['content'] is Map &&
          e['content']['m.relates_to']?['rel_type'] != 'm.replace');
      if (msgs.isEmpty) return;
      final last = msgs.last;
      String textOf(Map e) {
        if (e['type'] == 'm.sticker') return 'Autocollant';
        if (e['type'] == 'org.matrix.msc3381.poll.start' || e['type'] == 'm.poll.start') return '📊 Sondage';
        final content = e['content'] as Map;
        return notifText(content['msgtype']?.toString(), content['body']?.toString() ?? '');
      }

      final sender = last['sender'] as String;
      // noms résolus d'abord (appli, conversation, serveur), jamais d'identifiant technique
      final people = <String, String>{};
      for (final e in msgs) {
        final u = e['sender'] as String;
        people[u] ??= await _personName(entry.key as String, u, names);
      }
      String nameOf(String u) => people[u] ?? AppStore.friendlyId(u);
      // photos : celles de l'appli (photo choisie du contact), sinon celles de la conversation
      await loadNotifAvatars({
        for (final u in people.keys)
          if ((_appAvatars[u] ?? avatars[u]) != null) u: (_appAvatars[u] ?? avatars[u])!,
      }, _hs, _token);
      final app = _appRooms[entry.key];
      final who = nameOf(sender);
      final net = app != null && app.length > 2 && '${app[2]}'.isNotEmpty ? '${app[2]}' : _networkLabel(protocol, sender);
      final body = textOf(last);
      final count = msgs.length;
      final group = app != null ? app[1] == 1 : roomName != null && AppStore.cleanName(roomName) != who;
      final title = app != null ? '${app[0]}' : (group ? AppStore.cleanName(roomName!) : who);
      final unreadN = room['unread_notifications']?['notification_count'];
      await showMessageNotification(
        _plugin,
        id: (entry.key as String).hashCode,
        title: '$title · $net',
        body: '${group ? '$who : ' : ''}$body${count > 1 ? '  (+${count - 1})' : ''}',
        roomId: entry.key as String,
        eventId: last['event_id'] is String ? last['event_id'] as String : null,
        canReply: protocol != 'snapchat' && protocol != 'tiktok',
        lines: [
          for (final e in msgs)
            NotifLine(
              who: group ? nameOf(e['sender'] as String) : title,
              key: e['sender'] as String,
              text: textOf(e),
              ts: (e['origin_server_ts'] as num?)?.toInt() ?? DateTime.now().millisecondsSinceEpoch,
            ),
        ],
        network: net,
        groupName: group ? title : null,
        unread: unreadN is num ? unreadN.toInt() : null,
      );
      shown++;
      Diag.count('notif_affichee_fond');
    }
  }

  static String _networkLabel(String? protocol, String sender) {
    final s = '${protocol ?? ''} $sender'.toLowerCase();
    if (s.contains('whatsapp')) return 'WhatsApp';
    if (s.contains('gmessages')) return 'SMS';
    if (s.contains('instagram')) return 'Instagram';
    if (s.contains('meta') || s.contains('facebook') || s.contains('messenger')) return 'Messenger';
    for (final n in const [
      Network.telegram, Network.signal, Network.discord, Network.slack, Network.bluesky,
      Network.linkedin, Network.snapchat, Network.tiktok,
    ]) {
      if (s.contains(n.name)) return n.label;
    }
    if (s.contains('twitter')) return Network.twitter.label;
    return 'Message';
  }
}
