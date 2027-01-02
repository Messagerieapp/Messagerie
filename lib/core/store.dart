import 'diag.dart';
import 'dart:ui' as ui;
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:cross_file/cross_file.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'local_cache.dart';
import 'matrix_api.dart';
import 'server_move.dart';
import 'models.dart';
import 'send_groups.dart';
import 'settings.dart';

export 'models.dart';
export 'send_groups.dart';
export 'settings.dart';

/// Aucune adresse de serveur dans le code : elle vient de l'invitation, ou se tape une fois.
/// (Possible de la fixer à la compilation : --dart-define=DEFAULT_HS=https://…)
const String _definedHomeserver = String.fromEnvironment('DEFAULT_HS');

/// Version web hébergée sur le serveur : le serveur est celui qui sert la page (rien à taper).
String get kDefaultHomeserver =>
    _definedHomeserver.isNotEmpty ? _definedHomeserver : (kIsWeb && Uri.base.scheme == 'https' ? Uri.base.origin : '');

/// Un nouveau message reçu (pour les notifications).
typedef IncomingListener = void Function(Contact contact, RoomInfo room, Msg msg);

/// Cœur de l'appli : synchronisation avec le serveur, salons, contacts unifiés, envoi.
/// Au-delà, un message rapatrié est de l'historique : il reste non lu dans l'appli, sans notification.
const kNotifMaxAge = Duration(hours: 12);

/// Règles de notification ajoutées au compte (voir AppStore._ensurePushRules). Par défaut le serveur ne notifie
/// que les messages « texte » : les avis des passerelles (photo MMS « Waiting for attachment », appel manqué…),
/// les autocollants et les sondages arrivaient sans notification. Ordre : la première règle qui correspond gagne.
const _notifyAction = <dynamic>[
  'notify',
  {'set_tweak': 'sound', 'value': 'default'},
];
/// Réactions des autres (option « Réactions » des notifications) : réveillent le téléphone. L'appli retire
/// ensuite le « non lu » qu'elles laisseraient (accusé privé), seuls les vrais messages comptent.
const kReactionRule = (
  'fr.louis.reactions',
  <String, dynamic>{
    'conditions': [
      {'kind': 'event_match', 'key': 'type', 'pattern': 'm.reaction'},
    ],
    'actions': _notifyAction,
  }
);

/// Réactions arrivées dans une synchro de salon : la conversation n'est « non lue » qu'à cause d'elles ?
/// Alors on remet son compteur à zéro (accusé privé sur la dernière réaction). Partagé avec l'arrière-plan.
String? reactionOnlyUnread(Map roomSync, String? me) {
  final events = ((roomSync['timeline']?['events'] as List?) ?? const []).whereType<Map>().toList();
  final n = roomSync['unread_notifications']?['notification_count'];
  if (n is! int || n == 0) return null;
  final reacts = events.where((e) => e['type'] == 'm.reaction' && e['sender'] != me).toList();
  if (reacts.isEmpty || n > reacts.length) return null;
  final others = events.any((e) =>
      e['sender'] != me &&
      (e['type'] == 'm.room.message' || e['type'] == 'm.sticker' || e['type'] == 'org.matrix.msc3381.poll.start' || e['type'] == 'm.poll.start'));
  if (others) return null;
  final id = reacts.last['event_id'];
  return id is String ? id : null;
}

/// Règles par défaut du serveur qui doivent réveiller le téléphone en priorité haute (voir _ensurePushRules).
const kHighPriorityDefaults = ['.m.rule.message', '.m.rule.room_one_to_one', '.m.rule.encrypted'];

final kPushRules = <(String, Map<String, dynamic>)>[
  // une modification (photo MMS qui remplace son avis, texte corrigé) ne notifie jamais une 2e fois
  (
    'fr.louis.edits',
    {
      'conditions': [
        {'kind': 'event_property_is', 'key': r'content.m\.relates_to.rel_type', 'value': 'm.replace'},
      ],
      'actions': <dynamic>[],
    }
  ),
  // avis envoyé par une personne d'un réseau (@whatsapp_…, @gmessages_…) : photo MMS en route, appel manqué…
  // (pas les robots des passerelles, @whatsappbot…, qui n'ont pas de « _ »)
  (
    'fr.louis.notices',
    {
      'conditions': [
        {'kind': 'event_match', 'key': 'type', 'pattern': 'm.room.message'},
        {'kind': 'event_match', 'key': 'content.msgtype', 'pattern': 'm.notice'},
        {'kind': 'event_match', 'key': 'sender', 'pattern': '@*_*'},
      ],
      'actions': _notifyAction,
    }
  ),
  (
    'fr.louis.stickers',
    {
      'conditions': [
        {'kind': 'event_match', 'key': 'type', 'pattern': 'm.sticker'},
      ],
      'actions': _notifyAction,
    }
  ),
  (
    'fr.louis.polls',
    {
      'conditions': [
        {'kind': 'event_match', 'key': 'type', 'pattern': 'org.matrix.msc3381.poll.start'},
      ],
      'actions': _notifyAction,
    }
  ),
  // liste partagée changée par quelqu'un (« Marie a coché « Lait » ») : notification, comme un message
  (
    'fr.louis.listes',
    {
      'conditions': [
        {'kind': 'event_match', 'key': 'type', 'pattern': 'fr.louis.messagerie.list.notice'},
      ],
      'actions': _notifyAction,
    }
  ),
  (
    'fr.louis.polls2',
    {
      'conditions': [
        {'kind': 'event_match', 'key': 'type', 'pattern': 'm.poll.start'},
      ],
      'actions': _notifyAction,
    }
  ),
];


/// Une synchro qui apporte des messages dans plus de conversations que ça (reconnexion d'un réseau)
/// ne notifie que les plus récentes.
const kMaxNotifRooms = 5;

class AppStore extends ChangeNotifier {
  /// Prévenu quand l'heure du prochain message programmé change (le service de fond s'allume au besoin).
  void Function()? onOutboxNextChanged;

  /// Image d'une vidéo sur l'appareil (JPEG, largeur, hauteur), jointe à l'envoi comme vignette. Branchée par l'appli.
  Future<(Uint8List, int, int)?> Function(String path)? videoThumbnailer;

  /// Allège une vidéo ou une photo pour qu'elle passe sous la limite du réseau (null = pas possible ici).
  Future<XFile?> Function(XFile file, String mime, int maxBytes, void Function(double) onProgress)? mediaFitter;

  /// Efface la version allégée (fichier temporaire) une fois envoyée.
  Future<void> Function(XFile file)? mediaDiscard;

  /// Range un fichier déjà envoyé sur le serveur dans mon Cloud et renvoie son lien de partage (30 jours).
  Future<String> Function({required String mxc, required String name, required String mime, required int size, String? thumb})?
      bigFileLinker;

  MatrixApi? api;
  bool restoring = true;
  bool initialSyncDone = false;
  String? syncError;
  String? _since;
  bool _running = false;
  // Android, appli en arrière-plan : le service de notifications prend le relais, la synchro de l'appli se met en pause
  // (une seule connexion au lieu de deux = moins de batterie).
  bool _syncPaused = false;

  /// Nombre de synchros réussies (sert au journal technique : « l'appli est-elle à jour ? »).
  int syncCount = 0;
  Completer<void>? _resume;
  bool _quietNext = false;
  int _generation = 0;
  Timer? _saveTimer;

  final Map<String, RoomInfo> rooms = {};
  ContactsData data = ContactsData();
  AppSettings settings = AppSettings();

  /// Salons actuellement affichés à l'écran (pas de notification pour eux).
  final Set<String> visibleRooms = {};
  final List<IncomingListener> incomingListeners = [];

  bool get loggedIn => api?.accessToken != null;
  String? get myUserId => api?.userId;

  // ---------- Session ----------

  /// Tout le démarrage d'un coup (mini-fenêtre « bulle », tests).
  Future<void> restore() async {
    await restoreHome();
    await completeRestore();
  }

  /// Présent seulement entre l'affichage de l'accueil (instantané) et l'arrivée de tout l'historique local.
  Completer<void>? _filling;

  /// Faux tant que seul l'instantané de l'accueil est là.
  bool get complete => _filling == null;

  /// Attend la copie complète (historique, repères) : aucun échange avec le serveur ne part avant.
  Future<void> get whenComplete async => _filling?.future;

  /// Démarrage, 1re partie : juste de quoi afficher l'accueil. Sans instantané utilisable
  /// (première ouverture après la mise à jour…), la copie complète est relue tout de suite.
  Future<void> restoreHome() async {
    final p = await SharedPreferences.getInstance();
    _localCopyHere = p.getBool(_localCopyKey);
    try {
      drafts.addAll(Map<String, String>.from(jsonDecode(p.getString('drafts') ?? '{}') as Map));
    } catch (_) {}
    final token = p.getString('token');
    if (token != null) {
      api = MatrixApi(p.getString('hs') ?? kDefaultHomeserver,
          accessToken: token, userId: p.getString('userId'), deviceId: p.getString('deviceId'));
      if (await _loadHome()) {
        _filling = Completer<void>();
      } else {
        await _loadCache();
      }
    } else if (kIsWeb) {
      unawaited(LocalCache.clear()); // session disparue du navigateur : la copie n'a plus à y rester
    }
    restoring = false;
    notifyListeners();
  }

  /// Démarrage, 2e partie (accueil déjà affiché) : tout l'historique local, puis la synchro.
  /// [before] : ce qui doit être prêt avant les premiers messages (notifications). S'il traîne ou échoue,
  /// la synchro démarre quand même au bout de [maxWait].
  Future<void> completeRestore({Future<void>? before, Duration maxWait = const Duration(seconds: 5)}) async {
    final a = api;
    final filling = _filling;
    if (filling != null) {
      try {
        await _completeFromCache();
      } catch (e, st) {
        Diag.error('demarrage_copie', e, st);
      }
      _filling = null;
      filling.complete();
      notifyListeners();
    }
    if (before != null) {
      try {
        await before.timeout(maxWait);
      } catch (_) {}
    }
    // déconnecté ou reconnecté entre-temps : la nouvelle session a sa propre synchro
    if (a != null && identical(a, api) && !_running) {
      _startSync();
      // le serveur a peut-être déménagé : l'appli suit toute seule (sinon rien ne change)
      unawaited(ServerMove.checkAndApply(api!).then((n) {
        if (n != null) notifyListeners();
      }));
    }
    unawaited(_restoreHeld());
  }

  Future<void> login(String homeserver, String user, String password) async {
    final a = MatrixApi(MatrixApi.normalizeHomeserver(homeserver));
    await a.login(user, password);
    await _openSession(a);
  }

  /// Création d'un compte avec une invitation (QR ou code), sans e-mail ni numéro.
  Future<void> registerWithInvite(String homeserver, String user, String password, String token) async {
    final a = MatrixApi(MatrixApi.normalizeHomeserver(homeserver));
    await a.register(user, password, token);
    await _openSession(a);
  }

  Future<void> _openSession(MatrixApi a) async {
    api = a;
    final p = await SharedPreferences.getInstance();
    await p.setString('hs', a.homeserver);
    await p.setString('token', a.accessToken!);
    await p.setString('userId', a.userId!);
    await p.setString('lastUser', a.userId!.split(':').first.replaceFirst('@', ''));
    if (a.deviceId != null) await p.setString('deviceId', a.deviceId!);
    _startSync();
    notifyListeners();
  }

  Future<void> logout() async {
    await flushAllHeld().timeout(const Duration(seconds: 5), onTimeout: () {});
    _running = false;
    _generation++;
    await api?.logout();
    final p = await SharedPreferences.getInstance();
    for (final k in p.getKeys().where((k) => k.startsWith(_heldPrefix)).toList()) {
      await p.remove(k);
    }
    await p.remove('token');
    // rien du compte ne reste sur le téléphone : brouillons, widget, envois en attente
    for (final k in const ['drafts', 'widgetData', 'outboxNext', 'outboxFailed', 'envoiGroupe', 'bgSince', 'transcripts', 'cloudCache', 'sharedListsCache', 'listSeen']) {
      await p.remove(k);
    }
    drafts.clear();
    pendingReceipts.clear();
    _invites.clear();
    _dirtyAccount.clear();
    await LocalCache.clear();
    if (kIsWeb) {
      // le prochain à se connecter dans ce navigateur choisira lui-même
      _localCopyHere = null;
      await p.remove(_localCopyKey);
    }
    api = null;
    rooms.clear();
    data = ContactsData();
    outbox = Outbox();
    sendGroups = [];
    mailingOpened = {};
    _accountToFetch.clear();
    mailConfig = null;
    cloudRoomId = null;
    sharedListRooms.clear();
    settings = AppSettings();
    _since = null;
    initialSyncDone = false;
    notifyListeners();
  }

  // ---------- Copie locale ----------

  Future<void> _loadCache() async {
    final c = await LocalCache.load();
    if (c == null || c.$1['user'] != myUserId) return;
    _useCopy(c.$1, c.$2);
  }

  void _useCopy(Map<String, dynamic> c, List<RoomInfo> list) {
    try {
      rooms.addEntries(list.map((r) => MapEntry(r.id, r)));
      if (c['contacts'] != null) data = ContactsData.fromJson(c['contacts']);
      settings = AppSettings.fromJson(c['settings']);
      _useLists(c);
      _since = c['since'];
      initialSyncDone = rooms.isNotEmpty;
    } catch (_) {
      rooms.clear();
      _since = null;
    }
  }

  /// Messages programmés et groupes d'envoi : le serveur ne les renvoie que quand ils changent, ils sont donc
  /// gardés dans la copie locale. Une copie d'une ancienne version ne les a pas : ils sont demandés au serveur.
  /// Sans ça, programmer un message après un redémarrage effaçait ceux déjà programmés.
  final Set<String> _accountToFetch = {};

  void _useLists(Map<String, dynamic> c) {
    bool mine(String t) => _dirtyAccount.containsKey(t) || _writingAccount.contains(t);
    if (!mine(Outbox.type)) {
      if (c['outbox'] is Map) {
        outbox = Outbox.fromJson(c['outbox']);
      } else {
        _accountToFetch.add(Outbox.type);
      }
    }
    if (!mine(SendGroup.type)) {
      if (c['sendGroups'] is Map) {
        sendGroups = SendGroup.listFromJson(c['sendGroups']);
        mailingOpened = SendGroup.openedFromJson(c['sendGroups']);
      } else {
        _accountToFetch.add(SendGroup.type);
      }
    }
  }

  /// Complète avec ce que le serveur connaît, sans rien perdre de ce qui vient d'être ajouté ici.
  Future<void> _fetchLists() async {
    for (final t in _accountToFetch.toList()) {
      try {
        final m = await api!.getAccountData(t);
        if (!_accountToFetch.remove(t) || m == null) continue; // reçu entre-temps par la synchro
        if (t == Outbox.type) {
          final have = {for (final x in outbox.items) x.id};
          outbox.items.addAll(Outbox.fromJson(m).items.where((x) => !have.contains(x.id)));
          unawaited(_publishOutboxNext());
        } else {
          mailingOpened = {...SendGroup.openedFromJson(m), ...mailingOpened};
          final have = {for (final g in sendGroups) g.id};
          sendGroups = [...sendGroups, ...SendGroup.listFromJson(m).where((g) => !have.contains(g.id))];
        }
        notifyListeners();
      } catch (_) {} // hors ligne : redemandé après la prochaine synchro
    }
  }

  /// Avant de modifier une de ces listes. Faux : la liste du serveur n'est pas connue, l'écrire en effacerait une partie.
  Future<bool> _listReady(String type) async {
    if (_accountToFetch.contains(type)) await _fetchLists();
    return !_accountToFetch.contains(type);
  }

  /// Repère de synchro de l'instantané affiché (pour savoir s'il va avec la copie complète).
  String? _homeSince;

  /// Affiche l'instantané de l'accueil. [_since] reste vide : ni synchro ni enregistrement
  /// ne peuvent partir de cet état incomplet.
  Future<bool> _loadHome() async {
    final h = await LocalCache.loadHome();
    if (h == null || h.$1['user'] != myUserId || h.$2.isEmpty) return false;
    _useCopy(h.$1, h.$2);
    _homeSince = _since;
    _since = null;
    return rooms.isNotEmpty;
  }

  /// Complète l'accueil déjà affiché avec tout l'historique, sans perdre ce qui a été fait entre-temps
  /// (message envoyé, conversation lue).
  Future<void> _completeFromCache() async {
    final a = api;
    final c = await LocalCache.load();
    if (!identical(a, api)) return; // déconnecté pendant la lecture
    if (c == null || c.$1['user'] != myUserId) {
      initialSyncDone = false; // copie illisible : le serveur renvoie tout
      return;
    }
    final (meta, full) = c;
    final same = meta['since'] == _homeSince;
    final shown = Map.of(rooms);
    if (!same) rooms.clear();
    for (final f in full) {
      final r = shown[f.id];
      if (r == null) {
        rooms[f.id] = f;
        continue;
      }
      // l'historique prend la place du dernier message seul ; les envois faits depuis restent à la fin
      final have = {for (final m in f.timeline) m.eventId};
      f.timeline.addAll(r.timeline.where((m) => m.txnId != null && !have.contains(m.eventId)));
      r.timeline = f.timeline;
      r.reactions.addAll({...f.reactions, ...r.reactions});
      r.prevBatch = f.prevBatch;
      r.hasMoreHistory = f.hasMoreHistory;
      // même instant : l'objet affiché est gardé (il porte ce que l'utilisateur vient de faire) ;
      // sinon la copie complète fait foi
      rooms[f.id] = same ? r : f;
    }
    if (!same) {
      bool mine(String t) => _dirtyAccount.containsKey(t) || _writingAccount.contains(t);
      if (meta['contacts'] != null && !mine(ContactsData.type)) data = ContactsData.fromJson(meta['contacts']);
      if (!mine(AppSettings.type)) settings = AppSettings.fromJson(meta['settings']);
      _useLists(meta);
    }
    _since = meta['since'];
    initialSyncDone = rooms.isNotEmpty;
  }

  /// Choix fait sur cet appareil pour la copie locale ; null = jamais choisi ici, on suit le réglage du compte
  /// (avant la 2.10.26, le choix d'un appareil s'appliquait à tous).
  bool? _localCopyHere;
  static const _localCopyKey = 'localCopyHere';

  /// Les conversations sont-elles gardées sur cet appareil ?
  /// Dans un navigateur (peut-être l'ordinateur de quelqu'un d'autre) : jamais sans un « oui » donné ici.
  bool get localCopy => _localCopyHere ?? (!kIsWeb && settings.localCopy);

  /// Garde (ou non) une copie des conversations ici, sans rien changer sur les autres appareils.
  Future<void> setLocalCopy(bool on) async {
    _localCopyHere = on;
    notifyListeners();
    final p = await SharedPreferences.getInstance();
    await p.setBool(_localCopyKey, on);
    // couper efface tout de suite ; activer attend d'avoir tout reçu
    if (!on && (kIsWeb || !complete || _since == null)) {
      await LocalCache.clear();
    } else if (complete) {
      await _saveNow();
    }
  }

  DateTime? _saveAsked;

  /// Enregistre 3 s après le dernier changement, mais au plus 8 s après le premier : des messages qui
  /// s'enchaînent ne doivent pas repousser la copie sans fin.
  void _scheduleSave() {
    final asked = _saveAsked ??= DateTime.now();
    final left = const Duration(seconds: 8) - DateTime.now().difference(asked);
    _saveTimer?.cancel();
    _saveTimer = Timer(left < const Duration(seconds: 3) ? (left.isNegative ? Duration.zero : left) : const Duration(seconds: 3), () {
      unawaited(_saveNow());
    });
  }

  Future<void> _saveNow() async {
    _saveTimer?.cancel();
    _saveAsked = null;
    if (!loggedIn || _since == null) return;
    if (kIsWeb && !localCopy) return; // rien n'est jamais écrit dans le navigateur sans accord
    await LocalCache.save(localCopy
        ? _cacheSnapshot()
        // réglage « serveur seulement » : rien n'est gardé sur l'appareil
        : {'user': myUserId, 'settings': settings.toJson(), 'rooms': const []});
  }

  Map<String, dynamic> _cacheSnapshot() => {
        'user': myUserId,
        'since': _since,
        'contacts': data.toJson(),
        'settings': settings.toJson(),
        if (!_accountToFetch.contains(Outbox.type)) 'outbox': outbox.toJson(),
        if (!_accountToFetch.contains(SendGroup.type)) 'sendGroups': SendGroup.listToJson(sendGroups, mailingOpened),
        'rooms': [for (final r in rooms.values) r.toJson()],
      };

  /// Sans écran (réveil par push, ou juste après une mise à jour) : une synchro enregistrée tout de suite
  /// dans la copie locale, pour que l'appli s'ouvre déjà à jour, sans actualisation visible.
  Future<void> warmUp() async {
    final p = await SharedPreferences.getInstance();
    final token = p.getString('token');
    if (token == null) return;
    api ??= MatrixApi(p.getString('hs') ?? kDefaultHomeserver,
        accessToken: token, userId: p.getString('userId'), deviceId: p.getString('deviceId'));
    if (rooms.isEmpty) await _loadCache();
    await ServerMove.checkAndApply(api!);
    _localCopyHere = p.getBool(_localCopyKey);
    if (!localCopy) return;
    final res = await api!.sync(since: _since, timeoutMs: 0);
    _processSync(res, notify: false);
    _since = res['next_batch'] as String?;
    initialSyncDone = true;
    if (_since != null) await LocalCache.save(_cacheSnapshot());
  }

  // ---------- Synchronisation ----------

  void setSyncPaused(bool p) {
    if (p == _syncPaused) return;
    _syncPaused = p;
    if (p) {
      _resume = Completer<void>();
    } else {
      // au retour, le rattrapage ne refait pas les notifications déjà affichées par le service
      _quietNext = true;
      _resume?.complete();
      _resume = null;
    }
  }

  /// Tirer vers le bas sur l'accueil : relance tout de suite une synchronisation (sans attendre la fin
  /// de l'attente en cours) et rend la main quand elle est arrivée, au plus 10 s.
  Future<void> refresh() async {
    await whenComplete;
    if (api == null) return;
    final before = syncCount;
    if (_syncPaused) setSyncPaused(false);
    _startSync(); // nouvelle génération : l'attente en cours est abandonnée
    for (var i = 0; i < 100 && syncCount == before; i++) {
      await Future.delayed(const Duration(milliseconds: 100));
    }
  }

  void _startSync() {
    _running = true;
    final gen = ++_generation;
    () async {
      var backoff = 2;
      while (_running && gen == _generation) {
        if (_syncPaused && _resume != null) {
          await _resume!.future;
          continue;
        }
        try {
          final firstRun = !initialSyncDone;
          final quiet = _quietNext;
          _quietNext = false;
          final res = await api!.sync(since: _since);
          if (gen != _generation) return;
          _processSync(res, notify: !firstRun && !quiet);
          _since = res['next_batch'] as String?;
          initialSyncDone = true;
          syncCount++;
          syncError = null;
          backoff = 2;
          notifyListeners();
          _scheduleSave();
          unawaited(_afterSync());
        } on MatrixException catch (e) {
          if (e.errcode == 'M_UNKNOWN_TOKEN') {
            await logout();
            return;
          }
          syncError = e.errcode == 'M_USER_LOCKED' ? 'Compte bloqué par l\'administrateur' : e.toString();
          notifyListeners();
          await Future.delayed(Duration(seconds: backoff));
          backoff = (backoff * 2).clamp(2, 30);
        } catch (e) {
          Diag.count('sync_erreur');
          syncError = 'Connexion au serveur impossible';
          notifyListeners();
          await Future.delayed(Duration(seconds: backoff));
          backoff = (backoff * 2).clamp(2, 30);
        }
      }
    }();
  }

  void _processSync(Map<String, dynamic> res, {required bool notify}) {
    for (final ev in _list(res['account_data']?['events'])) {
      try {
        _applyAccountData(ev);
      } catch (e, st) {
        Diag.error('synchro_compte', e, st);
      }
    }
    // Un évènement bizarre (envoyé par une passerelle…) ne doit jamais bloquer tous les autres messages :
    // chaque salon et chaque évènement est traité à part ; une erreur est notée et on continue.
    final incoming = <Msg>[];
    _notifySync = notify;
    final join = res['rooms']?['join'];
    if (join is Map) {
      join.forEach((id, d) {
        if (id is! String || d is! Map) return;
        // le salon du Cloud (fichiers, listes) n'est pas une conversation : jamais dans la liste
        if (id == cloudRoomId || _isCloudRoom(d)) {
          cloudRoomId ??= id;
          rooms.remove(id);
          return;
        }
        // liste partagée (features/cloud) : pas une conversation, elle va à l'onglet Listes
        if (sharedListRooms.contains(id) || _hasCreateType(d, sharedListRoomType)) {
          final isNew = sharedListRooms.add(id);
          rooms.remove(id);
          try {
            onSharedListSync?.call(id, d, isNew);
          } catch (e, st) {
            Diag.error('synchro_liste_partagee', e, st);
          }
          return;
        }
        try {
          _processJoinedRoom(id, d, incoming);
        } catch (e, st) {
          Diag.error('synchro_salon', e, st);
        }
      });
    }
    _afterRooms(res, incoming, notify: notify);
  }

  /// Cloud (features/cloud) : salon privé où sont rangés fichiers, dossiers et listes, sur le serveur de la maison.
  static const cloudType = 'fr.louis.messagerie.cloud';
  static const cloudRoomType = 'fr.louis.messagerie.cloud';
  String? cloudRoomId;

  /// Listes partagées avec d'autres comptes du serveur : un salon par liste (features/cloud/shared_lists.dart).
  static const sharedListRoomType = 'fr.louis.messagerie.sharedlist';
  static const sharedListsType = 'fr.louis.messagerie.sharedlists';
  /// Avis « Marie a coché « Lait » » envoyé dans le salon de la liste (réveille le téléphone des autres).
  static const listNoticeType = 'fr.louis.messagerie.list.notice';
  final Set<String> sharedListRooms = {};
  /// Branché par l'onglet Listes : nouveautés d'une liste partagée (isNew = liste tout juste rejointe).
  void Function(String roomId, Map d, bool isNew)? onSharedListSync;
  void Function(String roomId)? onSharedListLeft;

  static bool _isCloudRoom(Map d) => _hasCreateType(d, cloudRoomType);

  static bool _hasCreateType(Map d, String type) {
    for (final part in [d['state']?['events'], d['timeline']?['events']]) {
      if (part is! List) continue;
      for (final ev in part) {
        if (ev is Map && ev['type'] == 'm.room.create' && ev['content'] is Map && ev['content']['type'] == type) {
          return true;
        }
      }
    }
    return false;
  }

  void _applyAccountData(Map<String, dynamic> ev) {
    {
      // une modification faite ici et pas encore arrivée au serveur n'est pas écrasée par l'ancienne version
      if (ev['type'] == ContactsData.type && !_dirtyAccount.containsKey(ContactsData.type) && !_writingAccount.contains(ContactsData.type)) {
        data = ContactsData.fromJson(ev['content']);
      }
      if (ev['type'] == AppSettings.type && !_dirtyAccount.containsKey(AppSettings.type) && !_writingAccount.contains(AppSettings.type)) {
        settings = AppSettings.fromJson(ev['content']);
      }
      if (ev['type'] == SendGroup.type && !_dirtyAccount.containsKey(SendGroup.type) && !_writingAccount.contains(SendGroup.type)) {
        sendGroups = SendGroup.listFromJson(ev['content']);
        mailingOpened = SendGroup.openedFromJson(ev['content']);
        _accountToFetch.remove(SendGroup.type);
      }
      if (ev['type'] == Outbox.type && !_dirtyAccount.containsKey(Outbox.type) && !_writingAccount.contains(Outbox.type)) {
        _accountToFetch.remove(Outbox.type);
        outbox = Outbox.fromJson(ev['content']);
        unawaited(_publishOutboxNext());
      }
      if (ev['type'] == cloudType && ev['content'] is Map) {
        final r = ev['content']['room'];
        if (r is String && r.isNotEmpty) {
          cloudRoomId = r;
          rooms.remove(r);
        }
      }
      if (ev['type'] == sharedListsType && ev['content'] is Map) {
        final r = ev['content']['rooms'];
        if (r is List) {
          for (final id in r.whereType<String>()) {
            sharedListRooms.add(id);
            rooms.remove(id);
          }
        }
      }
      if (ev['type'] == mailType && ev['content'] is Map) {
        mailConfig = _mailNormalize(Map<String, dynamic>.from(ev['content'] as Map));
      }
    }
  }

  /// Nouvelle réaction d'un autre sur un de mes messages : annoncée (si l'option est active), sans laisser
  /// la conversation en non lu.
  final List<void Function(RoomInfo room, String sender, String key, Msg target)> reactionListeners = [];
  bool _notifySync = false;

  void _handleReactions(RoomInfo room, Map d) {
    final only = reactionOnlyUnread(d, myUserId);
    if (only != null) {
      room.unread = 0;
      unawaited(api?.sendPrivateReceipt(room.id, only));
    }
    if (!_notifySync || !settings.notifyReactions) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    for (final ev in _list(d['timeline']?['events'])) {
      if (ev['type'] != 'm.reaction' || ev['sender'] == myUserId) continue;
      final rel = ev['content']?['m.relates_to'];
      if (rel is! Map) continue;
      final target = room.findMsg('${rel['event_id']}');
      final ts = ev['origin_server_ts'] is int ? ev['origin_server_ts'] as int : now;
      if (target == null || !target.mine || now - ts > kNotifMaxAge.inMilliseconds) continue;
      for (final l in reactionListeners) {
        try {
          l(room, '${ev['sender']}', '${rel['key'] ?? ''}', target);
        } catch (_) {}
      }
    }
  }

  void _processJoinedRoom(String id, Map d, List<Msg> incoming) {
    {
      {
        final room = rooms.putIfAbsent(id, () => RoomInfo(id));
        final summary = d['summary'];
        if (summary is Map) {
          if (summary['m.heroes'] is List) room.heroes = List<String>.from(summary['m.heroes']);
          if (summary['m.joined_member_count'] is int) room.joinedCount = summary['m.joined_member_count'];
        }
        for (final ev in _list(d['state']?['events'])) {
          try {
            _applyState(room, ev);
          } catch (e, st) {
            Diag.error('synchro_etat', e, st);
          }
        }
        final timeline = d['timeline'];
        if (timeline is Map) {
          final pb = timeline['prev_batch'] is String ? timeline['prev_batch'] as String : null;
          if (timeline['limited'] == true) {
            room.timeline = room.timeline.where((m) => m.pending).toList();
            room.prevBatch = pb;
            room.hasMoreHistory = true;
          } else if (room.prevBatch == null && room.timeline.isEmpty) {
            room.prevBatch = pb;
          }
          for (final ev in _list(timeline['events'])) {
            final eid = ev['event_id'];
            if (eid is String && eid.startsWith('\$')) room.lastEventId = eid;
            try {
              if (ev['state_key'] != null) _applyState(room, ev);
              final m = _addTimelineEvent(room, ev, append: true);
              if (m != null && !m.mine) incoming.add(m);
            } catch (e, st) {
              Diag.error('synchro_message', e, st);
            }
          }
        }
        // accusés de lecture des autres (relayés par les passerelles : coches bleues WhatsApp, « Vu » Messenger…)
        for (final ev in _list(d['ephemeral']?['events'])) {
          if (ev['type'] == 'm.typing' && ev['content'] is Map) {
            final ids = ev['content']['user_ids'];
            room.typing = [
              if (ids is List)
                for (final u in ids)
                  if (u is String && u != myUserId && !_isBot(u.split(':').first)) u
            ];
            room.typingAt = DateTime.now().millisecondsSinceEpoch;
            continue;
          }
          if (ev['type'] != 'm.receipt' || ev['content'] is! Map) continue;
          try {
            _applyReceipts(room, ev);
          } catch (e, st) {
            Diag.error('synchro_accuse', e, st);
          }
        }
        final un = d['unread_notifications'];
        if (un is Map && un['notification_count'] is int) room.unread = un['notification_count'];
        if (_readElsewhere.remove(room.id) && room.unread > 0) {
          final tail = room.lastEventId;
          final lastShown = room.timeline.where((m) => !m.pending && !m.eventId.startsWith('local-')).lastOrNull;
          if (tail != null && tail != lastShown?.eventId) {
            room.unread = 0;
            unawaited(_sendReceipt(room.id, tail, private: true));
          }
        }
        _handleReactions(room, d);
        for (final ev in _list(d['account_data']?['events'])) {
          if (ev['type'] == 'm.marked_unread' || ev['type'] == 'com.famedly.marked_unread') {
            room.markedUnread = ev['content']?['unread'] == true;
          }
        }
      }
    }
  }

  /// Conversations lues ailleurs jusqu'à leur dernier message pendant cette synchro.
  final Set<String> _readElsewhere = {};

  void _applyReceipts(RoomInfo room, Map<String, dynamic> ev) {
    (ev['content'] as Map).forEach((eventId, kinds) {
      if (kinds is! Map) return;
      final read = kinds['m.read'];
      if (read is! Map) return;
      read.forEach((user, info) {
        if (user == myUserId) {
          final mine = room.findMsg('$eventId');
          if (mine != null && mine.ts > room.myReadMsgTs) room.myReadMsgTs = mine.ts;
          // lu ailleurs (WhatsApp sur le téléphone…) jusqu'au dernier message : ce qui reste compté après
          // (réaction, vote, modification) ne doit pas laisser la conversation « non lue »
          final lastShown = room.timeline.where((m) => !m.pending && !m.eventId.startsWith('local-')).lastOrNull;
          if (lastShown != null && lastShown.eventId == '$eventId') _readElsewhere.add(room.id);
          return;
        }
        final msg = room.findMsg('$eventId');
        if (msg == null) return;
        final at = info is Map && info['ts'] is int ? info['ts'] as int : msg.ts;
        // qui a lu jusqu'où (pour « Lu par » dans les groupes) ; pas les robots des passerelles
        if (user is String && !_isBot(user.split(':').first)) {
          final prev = room.readBy[user];
          if (prev == null || msg.ts >= prev[0]) room.readBy[user] = [msg.ts, at];
        }
        if (msg.ts >= room.othersReadMsgTs) {
          room.othersReadMsgTs = msg.ts;
          room.othersReadAt = at;
        }
      });
    });
  }

  void _afterRooms(Map<String, dynamic> res, List<Msg> incoming, {required bool notify}) {
    final invite = res['rooms']?['invite'];
    if (invite is Map) {
      for (final id in invite.keys) {
        if (id is String) _invites.add(id);
      }
    }
    final leave = res['rooms']?['leave'];
    if (leave is Map) {
      for (final id in leave.keys) {
        rooms.remove(id);
        if (id is String && sharedListRooms.remove(id)) {
          try {
            onSharedListLeft?.call(id);
          } catch (_) {}
        }
      }
    }
    if (incoming.isEmpty) return;
    // Un nouveau message sort automatiquement sa conversation de la corbeille.
    final all = contacts(includeTrash: true);
    var restored = false;
    final now = DateTime.now().millisecondsSinceEpoch;
    // si une reconnexion ramène beaucoup de conversations d'un coup, seules les plus récentes notifient
    final newest = <String, int>{};
    for (final m in incoming) {
      final room = rooms[m.roomId];
      if (room != null && notifyWorthy(room, m, now) && m.ts > (newest[m.roomId] ?? 0)) newest[m.roomId] = m.ts;
    }
    final allowed = (newest.keys.toList()..sort((a, b) => newest[b]!.compareTo(newest[a]!))).take(kMaxNotifRooms).toSet();
    for (final m in incoming) {
      final room = rooms[m.roomId];
      if (room == null) continue;
      final key = contactKeyOf(room);
      if (data.blocked.containsKey(key)) continue; // bloqué : jamais de retour, jamais de notification
      final t = data.trash[key];
      if (t != null && m.ts > t) {
        data.trash.remove(key);
        restored = true;
      }
      if (notify && allowed.contains(room.id) && notifyWorthy(room, m, now)) {
        final c = all.where((c) => c.key == key).firstOrNull;
        if (c != null) {
          for (final l in incomingListeners) {
            l(c, room, m);
          }
        }
      }
    }
    if (restored) _saveContactsData();
  }

  /// Une notification seulement pour un vrai nouveau message non lu : pas pour l'historique rapatrié
  /// par une passerelle (reconnexion Messenger…), ni pour ce qui est déjà lu ici ou sur le réseau d'origine.
  static bool notifyWorthy(RoomInfo room, Msg m, int now) =>
      room.unread > 0 && m.ts > room.myReadMsgTs && now - m.ts < kNotifMaxAge.inMilliseconds;

  static String? _str(dynamic v) => v is String ? v : null;
  static int? _int(dynamic v) => v is num ? v.toInt() : null;

  List<Map<String, dynamic>> _list(dynamic v) =>
      v is List ? v.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList() : const [];

  void _applyState(RoomInfo room, Map<String, dynamic> ev) {
    final type = ev['type'];
    final content = ev['content'];
    if (content is! Map) return;
    switch (type) {
      case 'm.room.create':
        final t = content['type'];
        room.createType = t is String ? t : '';
      case 'm.room.name':
        final n = content['name'];
        room.explicitName = (n is String && n.trim().isNotEmpty) ? n : null;
      case 'm.room.canonical_alias':
        room.canonicalAlias = _str(content['alias']);
      case 'm.room.avatar':
        room.avatarMxc = _str(content['url']);
      case 'm.room.member':
        final uid = _str(ev['state_key']);
        if (uid == null) return;
        room.knownMembers.add(uid);
        final dn = content['displayname'];
        // « Marketplace », « Utilisateur de Facebook »… : nom de remplacement de la passerelle, jamais
        // celui de la personne. On garde le vrai nom déjà connu (ici ou dans une autre conversation).
        if (dn is String && dn.isNotEmpty) {
          if (!isPlaceholderName(dn)) {
            room.displayNames[uid] = dn;
            _goodNames[uid] = dn;
          } else if (_goodNames[uid] != null) {
            room.displayNames[uid] = _goodNames[uid]!;
          } else {
            room.displayNames.remove(uid);
          }
        }
        final av = content['avatar_url'];
        if (av is String && av.startsWith('mxc://')) room.memberAvatars[uid] = av;
      case 'm.bridge':
      case 'uk.half-shot.bridge':
        final p = content['protocol'];
        if (p is Map && p['id'] is String) room.bridgeProtocol = p['id'];
        final ch = content['channel'];
        if (ch is Map && ch['id'] is String) room.bridgeChannel = ch['id'];
        if (ch is Map && ch['displayname'] is String) room.bridgeChannelName = ch['displayname'];
    }
  }

  /// Modifications arrivées avant leur message d'origine : salon|id -> (expéditeur, nouveau contenu).
  final Map<String, (String, Map<String, dynamic>)> _pendingEdits = {};

  /// Applique une modification (m.replace) en entier : texte, mais aussi type et média. Les passerelles
  /// s'en servent pour remplacer « Waiting for attachment… » par la vraie photo (MMS) : ce n'est pas
  /// une vraie modification, donc pas de mention « modifié » quand un média arrive.
  Msg _withEdit(RoomInfo room, Msg old, Map<String, dynamic> nc) {
    final p = _parseMessage(room, {
      'type': 'm.room.message',
      'event_id': old.eventId,
      'sender': old.sender,
      'origin_server_ts': old.ts,
      'content': nc,
    });
    if (p == null) return old;
    return Msg(
        eventId: old.eventId,
        roomId: old.roomId,
        sender: old.sender,
        ts: old.ts,
        body: p.body,
        msgtype: p.msgtype,
        mxc: p.mxc,
        mimetype: p.mimetype,
        durationMs: p.durationMs,
        voice: p.voice,
        replyTo: p.replyTo ?? old.replyTo,
        mine: old.mine,
        pending: old.pending,
        failed: old.failed,
        deleted: old.deleted,
        edited: p.mxc != null ? old.edited : true,
        txnId: old.txnId,
        width: p.width,
        height: p.height);
  }

  Msg? _parseMessage(RoomInfo room, Map<String, dynamic> ev) {
    final type = ev['type'];
    final content = ev['content'];
    if (content is! Map) return null;
    var sender = _str(ev['sender']) ?? '';
    var ts = (ev['origin_server_ts'] is int ? ev['origin_server_ts'] as int : 0);
    var mine = sender == myUserId;
    // SMS du téléphone : heure réelle du SMS (l'import peut arriver plus tard)
    final smsTime = content['fr.louis.sms.time'] ?? content['fr.louis.snap.time'];
    if (smsTime is int && smsTime > 0) ts = smsTime;
    // Snapchat : message reçu, recopié depuis une notification du téléphone
    final snapFrom = content['fr.louis.snap.from'];
    if (snapFrom is String && snapFrom.isNotEmpty) {
      mine = false;
      sender = '@snap:${snapFrom.hashCode}';
      room.displayNames[sender] = snapFrom;
    }
    final smsFrom = content['fr.louis.sms.from'];
    if (smsFrom is String && smsFrom.isNotEmpty) {
      mine = false;
      sender = '@sms:${smsFrom.hashCode}';
      room.displayNames[sender] = smsFrom;
    }
    final txn = ev['unsigned'] is Map ? _str(ev['unsigned']['transaction_id']) : null;
    final id = _str(ev['event_id']) ?? '';
    if (type == 'm.room.encrypted') {
      return Msg(
          eventId: id,
          roomId: room.id,
          sender: sender,
          ts: ts,
          body: '🔒 Message chiffré (pas lisible dans cette appli)',
          msgtype: 'm.notice',
          mine: mine,
          txnId: txn);
    }
    if (type == 'm.sticker') {
      return Msg(
          eventId: id,
          roomId: room.id,
          sender: sender,
          ts: ts,
          body: content['body']?.toString() ?? 'Autocollant',
          msgtype: 'm.image',
          mxc: _str(content['url']),
          mimetype: content['info'] is Map ? content['info']['mimetype'] : null,
          mine: mine,
          txnId: txn);
    }
    // sondage (WhatsApp, Messenger…) : la question et les choix, au lieu de rien du tout
    if (type == 'org.matrix.msc3381.poll.start' || type == 'm.poll.start') {
      final poll = content['org.matrix.msc3381.poll.start'] ?? content['m.poll.start'] ?? content['m.poll'];
      String textOf(dynamic v) {
        if (v is String) return v;
        if (v is Map) {
          final t = v['org.matrix.msc1767.text'] ?? v['m.text'] ?? v['body'];
          if (t is String) return t;
          if (t is List && t.isNotEmpty && t.first is Map) return '${t.first['body'] ?? ''}';
        }
        return '';
      }

      final q = poll is Map ? textOf(poll['question']) : '';
      final answers = poll is Map && poll['answers'] is List
          ? [for (final a in poll['answers'] as List) textOf(a)].where((a) => a.isNotEmpty).toList()
          : <String>[];
      final fallback = textOf(content['org.matrix.msc1767.text'] ?? content['body']);
      final body = q.isEmpty && fallback.isNotEmpty
          ? fallback
          : '📊 Sondage : ${q.isEmpty ? '(sans titre)' : q}${answers.isEmpty ? '' : '\n${answers.map((a) => '• $a').join('\n')}'}';
      // choix touchables (vote) : identifiant et texte de chaque réponse
      final choices = poll is Map && poll['answers'] is List
          ? [
              for (final a in poll['answers'] as List)
                if (a is Map && a['id'] != null && textOf(a).isNotEmpty) [a['id'].toString(), textOf(a)]
            ]
          : <List<String>>[];
      return Msg(
          eventId: id,
          roomId: room.id,
          sender: sender,
          ts: ts,
          body: body,
          msgtype: 'm.text',
          mine: mine,
          txnId: txn,
          preview: choices.isEmpty
              ? null
              : {
                  'pollQ': q,
                  'pollA': jsonEncode(choices),
                  if (poll is Map && poll['max_selections'] is int && (poll['max_selections'] as int) > 1)
                    'pollMax': '${poll['max_selections']}',
                });
    }
    if (type != 'm.room.message') return null;
    final rel = content['m.relates_to'];
    if (rel is Map && rel['rel_type'] == 'm.replace') return null; // modification gérée à part
    final msgtype = content['msgtype']?.toString() ?? 'm.text';
    var body = content['body']?.toString() ?? '';
    String? replyTo;
    if (rel is Map && rel['m.in_reply_to'] is Map) {
      replyTo = _str(rel['m.in_reply_to']['event_id']);
      body = _stripReplyFallback(body);
    }
    final info = content['info'] is Map ? content['info'] as Map : const {};
    final voice = content['org.matrix.msc3245.voice'] != null;
    // légende d'une photo, vidéo ou fichier (MSC2530) : le corps n'est pas le nom du fichier
    final fname = _str(content['filename']);
    final caption = (msgtype == 'm.video' || msgtype == 'm.image' || msgtype == 'm.file') &&
            fname != null && body.trim().isNotEmpty && body != fname
        ? body.trim()
        : null;
    final thumbInfo = info['thumbnail_url'];
    Map<String, String>? preview;
    final lp = content['com.beeper.linkpreviews'];
    if (lp is List && lp.isNotEmpty && lp.first is Map) {
      final m = lp.first as Map;
      final url = _str(m['matched_url']) ?? _str(m['og:url']);
      if (url != null) {
        preview = {
          'url': url,
          if (_str(m['og:title']) != null) 'title': _str(m['og:title'])!,
          if (_str(m['og:image']) != null) 'image': _str(m['og:image'])!,
          if (_str(m['og:site_name']) != null) 'site': _str(m['og:site_name'])!,
          if (_str(m['og:description']) != null) 'desc': _str(m['og:description'])!,
        };
      }
    }
    // publication, annonce ou vidéo partagée depuis Facebook / Instagram (Messenger) : la passerelle met le lien
    // en légende (« lien\n\ntexte ») et donne le titre à part. On garde le lien et le titre pour une carte
    // façon Messenger, et seulement le texte écrit par la personne comme légende.
    var caption2 = caption;
    final shareUrl = _str(content['external_url']);
    if (shareUrl != null && (msgtype == 'm.image' || msgtype == 'm.video')) {
      final title = _str(content['com.beeper.meta.full_post_title'])?.trim();
      final desc = _str(content['com.beeper.meta.caption_body_text'])?.trim();
      preview = {
        ...?preview,
        'share': shareUrl,
        if (title != null && title.isNotEmpty) 'title': title,
        if (desc != null && desc.isNotEmpty) 'desc': desc,
      };
      final rest = (caption ?? '').replaceAll(shareUrl, '').trim();
      caption2 = rest.isEmpty ? null : rest;
    }
    final shared = preview != null && preview['share'] != null;
    switch (msgtype) {
      case 'm.image' when shared:
        body = '🔗 ${preview['title'] ?? 'Lien partagé'}';
      case 'm.image':
        body = (info['mimetype'] == 'image/gif') ? 'GIF' : '📷 Photo';
      case 'm.video':
        body = '🎬 Vidéo';
      case 'm.audio':
        body = voice ? '🎤 Message vocal' : '🎵 Audio';
      case 'm.file':
        final n = caption != null ? fname! : body;
        body = '📎 ${n.isEmpty ? 'Fichier' : n}';
      case 'm.location':
        body = '📍 Position';
        final g = geoOf(content);
        if (g != null) preview = {'geo': g};
    }
    final hasMedia = msgtype == 'm.image' || msgtype == 'm.audio' || msgtype == 'm.video' || msgtype == 'm.file';
    return Msg(
        eventId: id,
        roomId: room.id,
        sender: sender,
        ts: ts,
        body: body,
        msgtype: msgtype,
        mxc: hasMedia ? _str(content['url']) : null,
        mimetype: _str(info['mimetype']),
        durationMs: _int(info['duration']),
        voice: voice,
        replyTo: replyTo,
        mine: mine,
        txnId: txn,
        smsToSend: content['fr.louis.sms.pending'] == true,
        relayPending: content['fr.louis.relay.pending'] == true,
        width: _int(info['w']),
        height: _int(info['h']),
        thumb: _str(thumbInfo),
        size: hasMedia ? _int(info['size']) : null,
        caption: caption2,
        preview: preview);
  }

  /// « 48.85,2.35 » depuis geo:48.85,2.35;u=20 (m.location ou MSC3488), sinon null.
  static String? geoOf(Map content) {
    var uri = content['geo_uri'];
    final loc = content['org.matrix.msc3488.location'] ?? content['m.location'];
    if (uri is! String && loc is Map) uri = loc['uri'];
    if (uri is! String || !uri.startsWith('geo:')) return null;
    final parts = uri.substring(4).split(';').first.split(',');
    if (parts.length < 2) return null;
    final lat = double.tryParse(parts[0].trim()), lon = double.tryParse(parts[1].trim());
    if (lat == null || lon == null || lat.abs() > 90 || lon.abs() > 180) return null;
    return '$lat,$lon';
  }

  static String mapsUrl(String geo) => 'https://maps.google.com/?q=$geo';

  /// Réseaux qui reçoivent une vraie position (carte) ; ailleurs, un lien vers la carte.
  static bool nativeLocation(Network? n) =>
      n == null || n == Network.whatsapp || n == Network.telegram || n == Network.signal || n == Network.matrix;

  /// Réseaux où le sondage est un vrai sondage (WhatsApp, Matrix) ; ailleurs, un texte numéroté.
  static bool nativePoll(Network? n) => n == null || n == Network.whatsapp || n == Network.matrix;

  /// Envoyer ma position (lat, lon) : carte sur WhatsApp, Telegram, Signal ; lien Google Maps ailleurs.
  Future<void> sendLocation(RoomInfo room, double lat, double lon, {String? replyTo}) async {
    final geo = '${lat.toStringAsFixed(6)},${lon.toStringAsFixed(6)}';
    final url = mapsUrl(geo);
    if (!nativeLocation(networkOf(room))) {
      await sendText(room, '📍 Ma position : $url', replyTo: replyTo);
      return;
    }
    final txn = MatrixApi.txnId();
    final local = _localEcho(room, '📍 Position', 'm.location', txn, replyTo: replyTo);
    local.preview = {'geo': geo};
    await _sendWithEcho(
        room,
        local,
        () async => _withReply({
              'msgtype': 'm.location',
              'body': '📍 Ma position : $url',
              'geo_uri': 'geo:$geo',
              'org.matrix.msc3488.location': {'uri': 'geo:$geo'},
              'org.matrix.msc3488.asset': {'type': 'm.self'},
              'org.matrix.msc3488.ts': DateTime.now().millisecondsSinceEpoch,
            }, replyTo));
  }

  /// Créer un sondage : vrai sondage sur WhatsApp / Matrix, texte numéroté ailleurs (réponse par le numéro).
  Future<void> sendPoll(RoomInfo room, String question, List<String> answers, {bool multiple = false}) async {
    final q = question.trim();
    final a = answers.map((x) => x.trim()).where((x) => x.isNotEmpty).toList();
    if (q.isEmpty || a.length < 2) throw ArgumentError('sondage incomplet');
    final text = '📊 Sondage : $q\n${[for (var i = 0; i < a.length; i++) '${i + 1}. ${a[i]}'].join('\n')}';
    if (!nativePoll(networkOf(room))) {
      // pas de sondage sur ce réseau : on vote en réagissant 1️⃣ 2️⃣… (cocher, sans écrire de réponse)
      if (a.length > keycaps.length) throw ArgumentError('10 choix au plus');
      await sendText(room, '$text\n$textPollHint');
      return;
    }
    await api!.sendEvent(room.id, 'org.matrix.msc3381.poll.start', {
      'org.matrix.msc3381.poll.start': {
        'kind': 'org.matrix.msc3381.poll.disclosed',
        'max_selections': multiple ? a.length : 1,
        'question': {'org.matrix.msc1767.text': q, 'body': q},
        'answers': [
          for (var i = 0; i < a.length; i++) {'id': 'r$i', 'org.matrix.msc1767.text': a[i]}
        ],
      },
      'org.matrix.msc1767.text': text,
      'body': text,
    });
  }

  static const keycaps = ['1️⃣', '2️⃣', '3️⃣', '4️⃣', '5️⃣', '6️⃣', '7️⃣', '8️⃣', '9️⃣', '🔟'];
  static const textPollHint = '(vote en réagissant avec le numéro : 1️⃣, 2️⃣…)';

  /// Sondage en texte (réseau sans sondages) : question et choix numérotés, sinon null.
  static (String, List<String>)? textPoll(String body) {
    if (!body.startsWith('📊 Sondage : ')) return null;
    final lines = body.split('\n');
    final q = lines.first.substring('📊 Sondage : '.length).trim();
    final answers = <String>[];
    for (final l in lines.skip(1)) {
      final m = RegExp(r'^(\d+)\. (.+)$').firstMatch(l.trim());
      if (m == null) continue;
      if (int.parse(m.group(1)!) != answers.length + 1) return null;
      answers.add(m.group(2)!);
    }
    if (answers.length < 2 || answers.length > keycaps.length) return null;
    return (q, answers);
  }

  /// Mes choix cochés sur un sondage (vrai sondage ou sondage en texte).
  Set<String> myPollChoices(Msg poll) {
    final room = rooms[poll.roomId];
    if (room == null) return {};
    if (poll.preview?['pollA'] != null) {
      return {for (final e in room.pollVotes(poll.eventId).entries) if (e.value.contains(myUserId)) e.key};
    }
    final r = room.reactionsFor(poll.eventId);
    return {for (var i = 0; i < keycaps.length; i++) if (r[keycaps[i]]?.containsKey(myUserId) ?? false) '${i + 1}'};
  }

  /// Cocher / décocher un choix. Vrai sondage : vote WhatsApp / Matrix ; sondage en texte : réaction 1️⃣ 2️⃣…
  /// Choix unique : cocher un autre choix remplace le précédent ; recocher le même le retire.
  Future<bool> votePoll(Msg poll, String answerId, {bool multiple = false}) async {
    final room = rooms[poll.roomId];
    if (room == null || poll.eventId.startsWith('local-')) return false;
    final mine = myPollChoices(poll);
    final next = multiple
        ? (mine.contains(answerId) ? (Set.of(mine)..remove(answerId)) : (Set.of(mine)..add(answerId)))
        : (mine.contains(answerId) ? <String>{} : {answerId});
    if (poll.preview?['pollA'] == null) {
      // sondage en texte : une réaction par choix coché
      for (final a in {...mine, ...next}) {
        if (mine.contains(a) != next.contains(a)) {
          final i = int.tryParse(a);
          if (i != null && i >= 1 && i <= keycaps.length) await toggleReaction(poll, keycaps[i - 1]);
        }
      }
      return true;
    }
    final before = [for (final a in mine) a];
    final localId = 'local-${MatrixApi.txnId()}';
    room.setPollVote(poll.eventId, myUserId!, next.toList(), localId);
    notifyListeners();
    try {
      final id = await api!.sendEvent(poll.roomId, 'org.matrix.msc3381.poll.response', {
        'm.relates_to': {'rel_type': 'm.reference', 'event_id': poll.eventId},
        'org.matrix.msc3381.poll.response': {'answers': next.toList()},
      });
      room.setPollVote(poll.eventId, myUserId!, next.toList(), id);
      notifyListeners();
      return true;
    } catch (_) {
      room.setPollVote(poll.eventId, myUserId!, before, 'local-${MatrixApi.txnId()}');
      notifyListeners();
      return false;
    }
  }

  String _stripReplyFallback(String body) {
    final lines = body.split('\n');
    var i = 0;
    while (i < lines.length && lines[i].startsWith('>')) {
      i++;
    }
    if (i == 0) return body;
    while (i < lines.length && lines[i].trim().isEmpty) {
      i++;
    }
    return lines.sublist(i).join('\n');
  }

  /// Ajoute un évènement à la frise d'un salon. Retourne le message s'il est nouveau.
  Msg? _addTimelineEvent(RoomInfo room, Map<String, dynamic> ev, {required bool append}) {
    final type = ev['type'];
    final content = ev['content'];
    if (type == 'm.room.redaction') {
      final target = ev['redacts'] ?? (content is Map ? content['redacts'] : null);
      if (room.reactions.remove(target) != null) return null;
      final m = room.findMsg(target ?? '');
      if (m != null) {
        m.deleted = true;
        m.body = 'Message supprimé';
      }
      return null;
    }
    // la passerelle dit si mon message est vraiment parti (ex. SMS déconnecté → échec)
    if (type == 'com.beeper.message_send_status' && content is Map) {
      final rel = content['m.relates_to'] ?? content['relates_to'];
      final target = rel is Map ? _str(rel['event_id']) : null;
      if (target != null) {
        final st = '${content['status'] ?? ''}';
        if (st.startsWith('FAIL')) {
          _remoteFailed[target] = true;
        } else if (st == 'SUCCESS') {
          _remoteFailed.remove(target);
        }
        final m = room.findMsg(target);
        if (m != null && !m.deleted) m.failed = _remoteFailed[target] == true;
      }
      return null;
    }
    // vote à un sondage (WhatsApp, Matrix) : coché par quelqu'un, remplace son vote précédent
    if ((type == 'org.matrix.msc3381.poll.response' || type == 'm.poll.response') && content is Map) {
      final rel = content['m.relates_to'];
      final resp = content['org.matrix.msc3381.poll.response'] ?? content['m.selections'] ?? content['m.poll.response'];
      final raw = resp is Map ? resp['answers'] : resp;
      if (rel is Map && raw is List && ev['unsigned']?['redacted_because'] == null) {
        final target = _str(rel['event_id']) ?? '';
        final sender = _str(ev['sender']) ?? '';
        if (target.isNotEmpty && sender.isNotEmpty) {
          room.setPollVote(target, sender, [for (final a in raw) '$a'], _str(ev['event_id']) ?? 'poll-${MatrixApi.txnId()}');
        }
      }
      return null;
    }
    if (type == 'm.reaction' && content is Map) {
      final rel = content['m.relates_to'];
      if (rel is Map && rel['rel_type'] == 'm.annotation' && ev['unsigned']?['redacted_because'] == null) {
        final sender = _str(ev['sender']) ?? '';
        final target = _str(rel['event_id']) ?? '';
        final key = _str(rel['key']) ?? '';
        // une réaction locale en attente est remplacée par la vraie
        room.reactions.removeWhere((k, r) => k.startsWith('local-') && r.targetId == target && r.key == key && r.sender == sender);
        room.reactions[ev['event_id']] = Reaction(target, key, sender);
      }
      return null;
    }
    if (type == 'm.room.message' && content is Map) {
      final rel = content['m.relates_to'];
      if (rel is Map && rel['rel_type'] == 'm.replace') {
        final nc = content['m.new_content'];
        final target = rel['event_id']?.toString() ?? '';
        if (nc is Map) {
          final m = room.findMsg(target);
          if (m == null) {
            // l'original n'est pas encore là (historique pas chargé) : appliqué à son arrivée
            _pendingEdits['${room.id}|$target'] = (ev['sender']?.toString() ?? '', Map<String, dynamic>.from(nc));
          } else if (ev['sender'] == m.sender) {
            final i = room.timeline.indexOf(m);
            if (i >= 0) room.timeline[i] = _withEdit(room, m, Map<String, dynamic>.from(nc));
          }
        }
        return null;
      }
    }
    if (ev['unsigned'] is Map && ev['unsigned']['redacted_because'] != null) return null;
    final parsed = _parseMessage(room, ev);
    if (parsed == null) return null;
    final pendingEdit = _pendingEdits.remove('${room.id}|${parsed.eventId}');
    final Msg msg =
        pendingEdit != null && pendingEdit.$1 == parsed.sender ? _withEdit(room, parsed, pendingEdit.$2) : parsed;
    final known = room.findMsg(msg.eventId);
    if (known != null) {
      // mon envoi déjà confirmé : on remplace l'écho local par la version du serveur (photo, dimensions…)
      // (ou par le lien, quand le fichier était trop lourd pour le réseau)
      if (known.txnId != null && known.mxc == null && (msg.mxc != null || known.msgtype != msg.msgtype)) {
        final i = room.timeline.indexOf(known);
        if (i >= 0) room.timeline[i] = msg;
      }
      return null;
    }
    if (_remoteFailed[msg.eventId] == true) msg.failed = true;
    if (append) {
      if (msg.txnId != null) {
        final i = room.timeline.indexWhere((m) => (m.pending || m.eventId.startsWith('local-') || m.eventId == msg.eventId) && m.txnId == msg.txnId);
        if (i >= 0) {
          room.timeline[i] = msg;
          return null;
        }
      }
      // message envoyé par nous et déjà confirmé (même id) : rien à faire
      room.timeline.add(msg);
      if (room.timeline.length > 1 && room.timeline[room.timeline.length - 2].ts > msg.ts) {
        room.timeline.sort((a, b) => a.ts.compareTo(b.ts));
      }
      return msg;
    } else {
      room.timeline.insert(0, msg);
      return null;
    }
  }

  // ---------- Réseaux, noms et contacts ----------

  Network? networkOf(RoomInfo room) {
    final p = room.bridgeProtocol?.toLowerCase();
    if (p != null) {
      if (p.contains('whatsapp')) return Network.whatsapp;
      if (p.contains('gmessages') || p.contains('sms')) return Network.sms;
      if (p.contains('instagram')) return Network.instagram;
      if (p.contains('facebook') || p.contains('messenger') || p.contains('meta')) return Network.messenger;
      for (final n in _extraNets) {
        if (p.contains(n.$1)) return n.$2;
      }
    }
    final ids = {...room.heroes, ...room.knownMembers};
    final local = ids.map((u) => u.split(':').first).toList();
    if (local.any((l) => l.startsWith('@whatsapp_'))) return Network.whatsapp;
    if (local.any((l) => l.startsWith('@gmessages_'))) return Network.sms;
    if (local.any((l) => l.startsWith('@instagram_'))) return Network.instagram;
    if (local.any((l) => l.startsWith('@meta_') || l.startsWith('@facebook_'))) return Network.messenger;
    for (final n in _extraNets) {
      if (local.any((l) => l.startsWith('@${n.$1}_'))) return n.$2;
    }
    // Salon de gestion d'une passerelle (seulement le bot) : on le cache.
    if (local.any(_isBot)) return null;
    return Network.matrix;
  }

  /// Passerelles supplémentaires (mautrix) : préfixe des identifiants -> réseau.
  static const _extraNets = [
    ('telegram', Network.telegram),
    ('signal', Network.signal),
    ('discord', Network.discord),
    ('slack', Network.slack),
    ('twitter', Network.twitter),
    ('bluesky', Network.bluesky),
    ('linkedin', Network.linkedin),
    ('snapchat', Network.snapchat), // salons créés par l'appli à partir des notifications Snapchat
    ('tiktok', Network.tiktok), // idem pour TikTok
  ];

  static bool _isBot(String localpart) =>
      const ['@whatsappbot', '@gmessagesbot', '@metabot', '@instagrambot', '@facebookbot'].contains(localpart) ||
      _extraNets.any((n) => localpart == '@${n.$1}bot');

  /// Réseaux présents dans mes conversations (pour les filtres et les couleurs), dans l'ordre habituel.
  List<Network> get usedNetworks {
    final used = <Network>{Network.whatsapp, Network.messenger, Network.instagram, Network.sms};
    for (final r in rooms.values) {
      final n = networkOf(r);
      // Snapchat / TikTok ne sont plus relayés : leurs anciennes conversations restent, sans filtre dédié
      if (n != null && n != Network.matrix && !n.viaPhone) used.add(n);
    }
    return Network.values.where(used.contains).toList();
  }

  List<String> _otherPeople(RoomInfo room) {
    final ids = room.heroes.isNotEmpty ? room.heroes : room.knownMembers.toList();
    return ids.where((u) => u != myUserId && !_isBot(u.split(':').first)).toList();
  }

  List<String> otherPeople(RoomInfo room) => _otherPeople(room);

  /// Participants d'un groupe, sans moi ni mon propre double sur le réseau (même nom que moi).
  List<String> groupMembers(RoomInfo room) {
    final ids = {...room.heroes, ...room.knownMembers, ...room.displayNames.keys}
        .where((u) => u != myUserId && !_isBot(u.split(':').first))
        .toList();
    final me = room.displayNames[myUserId ?? ''];
    final mine = me == null ? null : AppStore.normalize(cleanName(me));
    final out = <String>[];
    final seenNames = <String>{};
    for (final u in ids) {
      final n = AppStore.normalize(senderName(room, u));
      if (mine != null && n == mine) continue;
      if (seenNames.add(n)) out.add(u);
    }
    out.sort((a, b) => AppStore.normalize(senderName(room, a)).compareTo(AppStore.normalize(senderName(room, b))));
    return out;
  }

  /// La fiche (conversation seule à seul) d'un participant de groupe, s'il en a une.
  Contact? contactOfUser(String userId) => contacts(focus: false)
      .where((c) => c.rooms.any((r) => !isGroup(r) && _otherPeople(r).contains(userId) && namesPerson(c, r)))
      .firstOrNull;

  /// Le nom de cette conversation à deux peut-il servir de nom à la personne ? Oui pour une conversation
  /// de réseau (WhatsApp, Messenger…) ou un contact que j'ai renommé. Non pour un salon entre comptes de
  /// l'appli qui porte son propre titre (liste partagée « Sin », salon « Courses »…) : ce titre n'est pas
  /// le nom de la personne, et ne doit jamais apparaître à la place du sien (notifications, groupes).
  bool namesPerson(Contact c, RoomInfo r) {
    if (data.names.containsKey(c.key)) return true;
    final t = r.createType;
    if (t != null && t.isNotEmpty) return false;
    if (networkOf(r) != Network.matrix) return true;
    final n = r.explicitName;
    if (n == null || n.trim().isEmpty || isPlaceholderName(n)) return true;
    final title = normalize(cleanName(n));
    return _otherPeople(r).any((u) => normalize(cleanName(_plainName(r, u))) == title);
  }

  /// « Jason, Donovan » : qui est dans le groupe.
  String membersLabel(Contact c) {
    final r = c.rooms.where(isGroup).firstOrNull;
    if (r == null) return '';
    return groupMembers(r).map((u) => senderName(r, u)).join(', ');
  }

  /// Renomme un groupe : tout de suite dans l'appli, et sur le réseau d'origine quand le pont le permet.
  /// Renvoie les réseaux à qui le nouveau nom a été transmis (les SMS n'ont pas de nom de groupe).
  Future<List<Network>> renameGroup(Contact c, String name) async {
    await renameContact(c.key, name);
    notifyListeners();
    final sent = <Network>[];
    if (name.trim().isEmpty) return sent;
    for (final r in c.rooms.where(isGroup)) {
      final net = networkOf(r);
      if (net == null || net == Network.sms || net.viaPhone) continue;
      try {
        await api!.setRoomName(r.id, name.trim());
        sent.add(net);
      } catch (_) {}
    }
    return sent;
  }

  bool isGroup(RoomInfo room) => _otherPeople(room).length > 1 || room.joinedCount > 3;

  String roomName(RoomInfo room) {
    var n = isPlaceholderName(room.explicitName) ? null : room.explicitName;
    if (n == null) {
      final others = _otherPeople(room);
      if (others.isNotEmpty) {
        n = others.map((u) => _plainName(room, u)).join(', ');
      }
    }
    n ??= room.canonicalAlias ?? 'Conversation';
    return cleanName(n);
  }

  /// « @jason:serveur » → « jason » (jamais d'erreur sur un identifiant vide ou bizarre).
  static String _localName(String userId) => friendlyId(userId);

  /// Nom de secours, jamais un identifiant technique : « @whatsapp_33612345678:x » → « +33612345678 »,
  /// « @meta_1500336220:x » → « Contact Messenger », « @jason:x » → « jason ».
  static String friendlyId(String userId) {
    final l0 = userId.split(':').first;
    final l = l0.startsWith('@') ? l0.substring(1) : l0;
    if (l.isEmpty) return 'Quelqu\'un';
    final m = RegExp(r'^(whatsapp|meta|facebook|messenger|instagram|gmessages|signal|telegram|discord|slack|twitter|bluesky|linkedin)_(.+)$')
        .firstMatch(l.toLowerCase());
    if (m == null) return l;
    final rest = m.group(2)!;
    final phone = RegExp(r'^\+?(\d{8,15})$').firstMatch(rest);
    if (phone != null && m.group(1) != 'meta' && m.group(1) != 'instagram') return '+${phone.group(1)}';
    final label = switch (m.group(1)) {
      'whatsapp' => 'WhatsApp',
      'meta' || 'facebook' || 'messenger' => 'Messenger',
      'instagram' => 'Instagram',
      'gmessages' => 'SMS',
      final x => '${x![0].toUpperCase()}${x.substring(1)}',
    };
    return 'Contact $label';
  }

  /// Noms tels que l'appli les affiche, pour les notifications faites appli fermée :
  /// {r: {salon: [titre, groupe 0/1, réseau]}, s: {personne: nom}}.
  String notifNamesJson() {
    final rr = <String, List<Object>>{};
    final ss = <String, String>{};
    final aa = <String, String>{};
    final dmNamed = <String>{};
    for (final c in contacts(includeTrash: true, focus: false)) {
      final face = avatarOf(c);
      for (final r in c.rooms) {
        final group = isGroup(r);
        rr[r.id] = [group ? roomName(r) : c.name, group ? 1 : 0, networkOf(r)?.label ?? ''];
        for (final e in r.displayNames.entries) {
          if (ss.length > 5000) break;
          // le nom de la conversation seul à seul (plus bas) l'emporte toujours sur celui vu dans un groupe
          if (e.key != myUserId && !dmNamed.contains(e.key) && !isPlaceholderName(e.value)) ss[e.key] = cleanName(e.value);
        }
        // conversation à deux : la personne porte le nom du contact (fusionné, renommé), sauf si ce nom
        // n'est que le titre du salon (liste partagée, salon nommé entre comptes de l'appli)
        if (!group && namesPerson(c, r)) {
          for (final u in _otherPeople(r)) {
            ss[u] = c.name;
            dmNamed.add(u);
            if (face != null) aa[u] = face;
          }
        } else {
          for (final e in r.memberAvatars.entries) {
            if (aa.length < 3000) aa.putIfAbsent(e.key, () => e.value);
          }
        }
      }
    }
    return jsonEncode({'r': rr, 's': ss, 'a': aa});
  }

  /// Vrais noms vus pour chaque personne (toutes conversations) : remplacent un nom de remplacement.
  final Map<String, String> _goodNames = {};

  /// Nom que la passerelle donne faute de mieux (Messenger : « Marketplace » pour une personne
  /// rencontrée via Marketplace, « Utilisateur de Facebook »…) : jamais affiché comme nom de personne.
  static bool isPlaceholderName(String? n) {
    if (n == null) return false;
    final k = normalize(n);
    return const {
      'marketplace',
      'facebook marketplace',
      'utilisateur de facebook',
      'utilisateur facebook',
      'facebook user',
      'utilisateur de messenger',
      'messenger user',
      'instagram user',
      'utilisateur d instagram',
      'utilisateur instagram',
    }.contains(k);
  }

  static String cleanName(String n) => n
      .replaceAll(RegExp(r'\s*\((WA|WhatsApp|SMS|Messenger|Facebook|Instagram)\)\s*$', caseSensitive: false), '')
      .trim();

  /// Nom d'une personne d'après les conversations seulement (sans passer par les contacts).
  String _plainName(RoomInfo room, String userId) {
    final n = room.displayNames[userId] ?? _goodNames[userId];
    return n != null && !isPlaceholderName(n) ? n : _localName(userId);
  }

  String senderName(RoomInfo room, String userId) {
    if (userId == myUserId) return 'Toi';
    final n = room.displayNames[userId] ?? _goodNames[userId];
    if (n != null && !isPlaceholderName(n)) return cleanName(n);
    // pas de vrai nom dans ce groupe : celui de sa conversation seul à seul (contact fusionné, renommé)
    if (_contactsCache != null && isGroup(room)) {
      final own = contactOfUser(userId)?.name;
      if (own != null && own.isNotEmpty && !isPlaceholderName(own)) return own;
    }
    return _localName(userId);
  }

  static String normalize(String s) {
    const from = 'àáâãäåçèéêëìíîïñòóôõöùúûüýÿœæ';
    const to = 'aaaaaaceeeeiiiinooooouuuuyyoa';
    final b = StringBuffer();
    for (final ch in s.toLowerCase().split('')) {
      final i = from.indexOf(ch);
      b.write(i >= 0 ? to[i] : ch);
    }
    return b.toString().replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();
  }

  static String? phoneKey(String s) {
    final digits = s.replaceAll(RegExp(r'[\s.\-()]'), '');
    if (!RegExp(r'^\+?\d{8,15}$').hasMatch(digits)) return null;
    final d = digits.replaceAll('+', '');
    return 'tel:${d.substring(d.length - 9)}';
  }

  static bool looksLikePhone(String s) => phoneKey(s) != null;

  String autoKey(RoomInfo room) {
    if (isGroup(room)) return 'room:${room.id}';
    final name = roomName(room);
    final phone = phoneKey(name);
    if (phone != null) return phone;
    final n = normalize(name);
    return n.isEmpty ? 'room:${room.id}' : 'name:$n';
  }

  String contactKeyOf(RoomInfo room) => data.links[room.id] ?? autoKey(room);

  List<Contact>? _contactsCache;
  int _contactsStamp = -1;
  int _stamp = 0;

  @override
  void notifyListeners() {
    _stamp++;
    super.notifyListeners();
  }

  /// Toutes les conversations unifiées (hors corbeille par défaut), les plus récentes d'abord.
  List<Contact> contacts({bool includeTrash = false, bool focus = true}) {
    if (_contactsCache == null || _contactsStamp != _stamp) {
      final map = <String, Contact>{};
      for (final room in rooms.values) {
        if (networkOf(room) == null) continue;
        _markMailing(room);
        final key = contactKeyOf(room);
        map.putIfAbsent(key, () => Contact(key, '')).rooms.add(room);
      }
      for (final c in map.values) {
        c.rooms.sort((a, b) => (b.homeMsg?.ts ?? 0).compareTo(a.homeMsg?.ts ?? 0));
        c.name = data.names[c.key] ?? _bestName(c);
      }
      _contactsCache = map.values.toList()..sort((a, b) => b.lastTs.compareTo(a.lastTs));
      _contactsStamp = _stamp;
    }
    final visible = _contactsCache!.where((c) => !data.blocked.containsKey(c.key));
    if (includeTrash) return _contactsCache!;
    final list = visible.where((c) => !data.trash.containsKey(c.key));
    if (!focus || !settings.proMuted(DateTime.now())) return list.toList();
    // mode pro/perso : on retire les identités pro coupées (le contact disparaît s'il ne reste rien)
    final out = <Contact>[];
    for (final c in list) {
      // seulement la règle pro (une conversation coupée par l'utilisateur reste visible)
      final keep = c.rooms.where((r) => !wouldMuteWhenProOff(r, contactKey: c.key)).toList();
      if (keep.length == c.rooms.length) {
        out.add(c);
      } else if (keep.isNotEmpty) {
        out.add(Contact(c.key, c.name)..rooms.addAll(keep));
      }
    }
    return out;
  }

  List<Contact> get trashed => contacts(includeTrash: true)
      .where((c) => data.trash.containsKey(c.key) && !data.blocked.containsKey(c.key))
      .toList();

  List<Contact> get blocked => contacts(includeTrash: true).where((c) => data.blocked.containsKey(c.key)).toList();

  Future<void> block(String key) async {
    data.blocked[key] = DateTime.now().millisecondsSinceEpoch;
    data.favorites.remove(key);
    await _saveContactsData();
  }

  Future<void> unblock(String key) async {
    data.blocked.remove(key);
    data.trash.remove(key);
    await _saveContactsData();
  }

  /// Salons bloqués, pour que le service d'arrière-plan ne notifie jamais.
  Set<String> get blockedRoomIds => {
        for (final c in blocked)
          for (final r in c.rooms) r.id
      };

  String _bestName(Contact c) {
    final names = c.rooms.map(roomName).toList();
    final real = names.where((n) => !looksLikePhone(n)).toList();
    if (real.isEmpty) return names.first;
    return real.firstWhere((n) => n.runes.any((r) => r > 127), orElse: () => real.first);
  }

  Contact? contactByKey(String key) => contacts(includeTrash: true).where((c) => c.key == key).firstOrNull;

  Set<Network> networksOf(Contact c) => c.rooms.map(networkOf).whereType<Network>().toSet();

  // ---------- Photos de profil ----------

  /// Toutes les photos possibles d'un contact (une par réseau, quand elle existe).
  List<(Network, String)> avatarChoices(Contact c) {
    final out = <(Network, String)>[];
    final seen = <String>{};
    for (final r in c.rooms) {
      final net = networkOf(r) ?? Network.matrix;
      // un groupe n'a que sa propre photo : jamais celle d'un participant (sinon il passe pour une personne)
      final candidates = <String?>[
        r.avatarMxc,
        if (!isGroup(r))
          for (final u in _otherPeople(r)) r.memberAvatars[u],
      ];
      for (final mxc in candidates) {
        if (mxc != null && seen.add(mxc)) out.add((net, mxc));
      }
    }
    return out;
  }

  /// La photo affichée : celle choisie, sinon la première disponible.
  String? avatarOf(Contact c) {
    final chosen = data.avatars[c.key];
    if (chosen == 'none') return null;
    if (chosen != null) return chosen;
    final choices = avatarChoices(c);
    return choices.isEmpty ? null : choices.first.$2;
  }

  Future<void> setAvatar(String key, String? mxc) async {
    if (mxc == null) {
      data.avatars.remove(key);
    } else {
      data.avatars[key] = mxc;
    }
    await _saveContactsData();
  }

  /// Fond de conversation : pour une personne, ou partout ([key] null). [value] null = réglage d'origine.
  Future<void> setChatBackground(String? key, String? value) async {
    if (key == null) {
      settings.chatBackground = value;
      notifyListeners();
      return saveSettings();
    }
    if (value == null) {
      data.backgrounds.remove(key);
    } else {
      data.backgrounds[key] = value;
    }
    await _saveContactsData();
  }

  Future<String> uploadCustomAvatar(String key, Uint8List bytes, String mime) async {
    final mxc = await api!.upload(bytes, mime, 'avatar');
    await setAvatar(key, mxc);
    return mxc;
  }

  // ---------- Regroupement, favoris, corbeille ----------

  Future<void> _saveContactsData() async {
    notifyListeners();
    _scheduleSave();
    try {
      await _syncMutedRooms();
    } catch (_) {}
    await _putAccount(ContactsData.type, () => data.toJson());
  }

  /// Écritures des données de compte, une à la fois et toujours avec la dernière version : deux
  /// changements rapides (favori ajouté puis retiré) ne peuvent pas arriver dans le désordre au serveur.
  /// Hors ligne, rien n'est perdu : la dernière version repart après la synchro suivante.
  final Map<String, Map<String, dynamic> Function()> _dirtyAccount = {};
  final Set<String> _writingAccount = {};

  Future<void> _putAccount(String type, Map<String, dynamic> Function() content) async {
    _dirtyAccount[type] = content;
    if (_writingAccount.contains(type)) return; // l'écriture en cours renverra la dernière version
    _writingAccount.add(type);
    try {
      while (_dirtyAccount.containsKey(type) && api != null) {
        final next = _dirtyAccount.remove(type)!;
        try {
          await api!.setAccountData(type, next());
        } catch (_) {
          _dirtyAccount.putIfAbsent(type, () => next); // réessayé après la prochaine synchro
          Diag.count('reglages_reessai');
          break;
        }
      }
    } finally {
      _writingAccount.remove(type);
    }
  }

  Future<void> _retryAccountWrites() async {
    for (final e in _dirtyAccount.entries.toList()) {
      await _putAccount(e.key, e.value);
    }
  }

  // ---------- E-mail (Gmail) ----------
  static const mailType = 'fr.louis.messagerie.mail';

  /// {email, password} : boîte Gmail reliée (mot de passe d'application Google, révocable chez Google).
  Map<String, dynamic>? mailConfig;

  Future<Map<String, dynamic>?> loadMailConfig() async {
    if (mailConfig != null || api == null) return mailConfig;
    try {
      final m = await api!.getAccountData(mailType);
      if (m != null) mailConfig = _mailNormalize(m);
    } catch (_) {}
    return mailConfig;
  }

  /// {accounts: [{email, password, imapHost…}]} ; l'ancien format {email, password} (Gmail seul) est repris.
  static Map<String, dynamic>? _mailNormalize(Map<String, dynamic> m) {
    final list = <Map<String, dynamic>>[
      for (final a in (m['accounts'] as List? ?? const [])) Map<String, dynamic>.from(a as Map),
      if (m['email'] is String && (m['email'] as String).isNotEmpty) {'email': m['email'], 'password': m['password']},
    ];
    return list.isEmpty ? null : {'accounts': list};
  }

  List<Map<String, dynamic>> get mailAccounts =>
      [for (final a in (mailConfig?['accounts'] as List? ?? const [])) Map<String, dynamic>.from(a as Map)];

  Future<void> setMailAccounts(List<Map<String, dynamic>> accounts) async {
    mailConfig = accounts.isEmpty ? null : {'accounts': accounts};
    notifyListeners();
    await api!.setAccountData(mailType, mailConfig ?? {'accounts': []});
  }

  Future<void> saveSettings() async {
    _pushRulesDone = false;
    unawaited(_ensurePushRules());
    notifyListeners();
    _scheduleSave();
    try {
      await _syncMutedRooms();
    } catch (_) {}
    await _putAccount(AppSettings.type, () => settings.toJson());
  }

  /// Salons à ne jamais notifier, lus par le service d'arrière-plan : les bloqués (« blockedRooms ») et
  /// les salons pro à couper quand le pro est coupé (« proMuteRooms »), avec la règle horaire (« proRule »)
  /// que le service applique lui-même à l'heure de chaque message.
  String _mutedStamp = '';
  Future<void> _syncMutedRooms() async {
    final blocked = blockedRoomIds.toList()..sort();
    final pro = <String>{
      if (settings.proSplit != false)
        for (final c in contacts(includeTrash: true))
          for (final r in c.rooms)
            if (wouldMuteWhenProOff(r, contactKey: c.key)) r.id,
    }.toList()
      ..sort();
    // étiquettes « Pas de notifications » : jamais notifiées, comme les bloqués
    if (data.tagFlags.values.any((f) => f.contains('mute'))) {
      blocked
        ..addAll({
          for (final c in contacts(includeTrash: true, focus: false))
            if (tagMuted(c))
              for (final r in c.rooms) r.id
        }.where((id) => !blocked.contains(id)))
        ..sort();
    }
    final rule = jsonEncode(settings.proRule);
    // conversations coupées (1 h, 8 h… ou toujours) : l'arrière-plan regarde l'heure lui-même
    final mutedRooms = <String, int>{
      for (final e in data.muted.entries)
        for (final r in contactByKey(e.key)?.rooms ?? const <RoomInfo>[]) r.id: e.value,
    };
    final muted = jsonEncode(mutedRooms);
    // favoris : ils peuvent sonner pendant « Ne pas déranger » (si l'option est gardée)
    final favRooms = <String>{
      for (final k in data.favorites)
        for (final r in contactByKey(k)?.rooms ?? const <RoomInfo>[]) r.id,
    }.toList()
      ..sort();
    final names = notifNamesJson();
    final notif = '${settings.copyCodes}|${settings.bannerSeconds}|${settings.notifyReactions}|${settings.mailNotify}|${settings.importantSenders.join(',')}|${names.hashCode}';
    final stamp = '${blocked.join(',')}|${pro.join(',')}|$rule|$notif|$muted|${favRooms.join(',')}';
    if (stamp == _mutedStamp) return;
    _mutedStamp = stamp;
    final p = await SharedPreferences.getInstance();
    await p.setStringList('blockedRooms', blocked);
    await p.setStringList('proMuteRooms', pro);
    await p.setString('proRule', rule);
    await p.setString('mutedUntil', muted);
    await p.setStringList('favRooms', favRooms);
    // lus par l'arrière-plan (appli fermée) : réactions, e-mails
    await p.setBool('notifyReactions', settings.notifyReactions);
    await p.setBool('copyCodes', settings.copyCodes);
    await p.setInt('bannerSeconds', settings.bannerSeconds);
    await p.setString('mailNotify', settings.mailNotify);
    await p.setStringList('importantSenders', settings.importantSenders);
    await p.setString('notifNames', names);
  }

  Future<void> linkRoom(String contactKey, String roomId) async {
    final c = contactByKey(contactKey);
    for (final r in c?.rooms ?? <RoomInfo>[]) {
      data.links[r.id] = contactKey;
    }
    final other = rooms[roomId];
    if (other != null) data.renameKey(contactKeyOf(other), contactKey);
    data.links[roomId] = contactKey;
    await _saveContactsData();
  }

  Future<void> unlinkRoom(String roomId) async {
    data.links[roomId] = 'room:$roomId';
    await _saveContactsData();
  }

  /// Regroupe plusieurs contacts (et toutes leurs identités) en un seul contact nommé.
  Future<String> mergeContacts(List<String> keys, String name) async {
    final selected = keys.map(contactByKey).whereType<Contact>().toList();
    if (selected.isEmpty) return keys.first;
    final key = selected.map((c) => c.key).firstWhere((k) => k.startsWith('contact:'),
        orElse: () => 'contact:${DateTime.now().millisecondsSinceEpoch}');
    for (final c in selected) {
      for (final r in c.rooms) {
        data.links[r.id] = key;
      }
      data.renameKey(c.key, key);
    }
    if (name.trim().isNotEmpty) {
      data.names[key] = name.trim();
    } else {
      data.names.remove(key);
    }
    await _saveContactsData();
    return key;
  }

  Future<void> renameContact(String key, String name) async {
    if (name.trim().isEmpty) {
      data.names.remove(key);
    } else {
      data.names[key] = name.trim();
    }
    await _saveContactsData();
  }

  bool isFavorite(String key) => data.favorites.contains(key);

  // ---------- Épingler, « Me le rappeler », brouillons ----------

  bool isPinned(String key) => data.pinned.contains(key);

  Future<void> togglePin(String key) async {
    if (!data.pinned.remove(key)) data.pinned.insert(0, key);
    await _saveContactsData();
  }

  /// Notifications coupées pour cette conversation ? (jusqu'à une heure, ou toujours)
  bool convMuted(String key, [DateTime? now]) {
    final until = data.muted[key];
    return until != null && (until == 0 || until > (now ?? DateTime.now()).millisecondsSinceEpoch);
  }

  /// Jusqu'à quand (null = pas coupée, 0 = toujours).
  int? mutedUntil(String key) => convMuted(key) ? data.muted[key] : null;

  /// Coupe les notifications d'une conversation pendant [d] (null = toujours), ou les réactive ([on] faux).
  Future<void> setConvMuted(String key, {bool on = true, Duration? d}) async {
    if (on) {
      data.muted[key] = d == null ? 0 : DateTime.now().add(d).millisecondsSinceEpoch;
    } else {
      data.muted.remove(key);
    }
    // les échéances passées ne restent pas dans le compte
    final now = DateTime.now().millisecondsSinceEpoch;
    data.muted.removeWhere((_, v) => v != 0 && v <= now);
    notifyListeners();
    await _saveContactsData();
    await _syncMutedRooms();
  }

  int? reminderOf(String key) => data.reminders[key];
  bool reminderDue(String key) {
    final at = data.reminders[key];
    return at != null && at <= DateTime.now().millisecondsSinceEpoch;
  }

  /// Prévenu à chaque rappel posé ou retiré (l'alarme du téléphone suit).
  void Function(String key, int? at)? onReminderChanged;

  Future<void> setReminder(String key, int? at) async {
    if (at == null) {
      if (data.reminders.remove(key) == null) return;
    } else {
      data.reminders[key] = at;
    }
    onReminderChanged?.call(key, at);
    await _saveContactsData();
  }

  /// Accueil : épinglées d'abord, puis les rappels arrivés à l'heure, puis le reste (ordre inchangé).
  List<Contact> pinnedFirst(List<Contact> l) {
    final pinned = <Contact>[], due = <Contact>[], rest = <Contact>[];
    for (final c in l) {
      if (isPinned(c.key)) {
        pinned.add(c);
      } else if (reminderDue(c.key)) {
        due.add(c);
      } else {
        rest.add(c);
      }
    }
    if (pinned.isEmpty && due.isEmpty) return l;
    pinned.sort((a, b) => data.pinned.indexOf(a.key).compareTo(data.pinned.indexOf(b.key)));
    return [...pinned, ...due, ...rest];
  }

  /// Texte commencé et pas envoyé, par conversation (gardé sur ce téléphone).
  final Map<String, String> drafts = {};
  Timer? _draftTimer;
  String draftFor(String key) => drafts[key] ?? '';

  void setDraft(String key, String text) {
    final had = (drafts[key] ?? '').isNotEmpty;
    final has = text.trim().isNotEmpty;
    if (has) {
      drafts[key] = text;
    } else {
      drafts.remove(key);
    }
    _draftTimer?.cancel();
    _draftTimer = Timer(const Duration(milliseconds: 600), () async {
      try {
        final p = await SharedPreferences.getInstance();
        await p.setString('drafts', jsonEncode(drafts));
      } catch (_) {}
    });
    if (had != has) notifyListeners();
  }

  Future<void> toggleFavorite(String key) async {
    if (!data.favorites.remove(key)) data.favorites.add(key);
    await _saveContactsData();
  }

  List<Contact> get favorites {
    final all = contacts();
    return [
      for (final k in data.favorites) ...all.where((c) => c.key == k),
    ];
  }

  Future<void> moveToTrash(String key) async {
    data.trash[key] = DateTime.now().millisecondsSinceEpoch;
    await _saveContactsData();
  }

  Future<void> restoreFromTrash(String key) async {
    data.trash.remove(key);
    await _saveContactsData();
  }

  /// Suppression définitive : quitte les salons de cette conversation sur le serveur.
  Future<void> deleteForever(Contact c) async {
    for (final r in c.rooms) {
      try {
        await api!.leaveAndForget(r.id);
      } catch (_) {}
      rooms.remove(r.id);
    }
    data.trash.remove(c.key);
    data.favorites.remove(c.key);
    await _saveContactsData();
  }

  // ---------- Suggestions de regroupement ----------

  List<MergeSuggestion>? _suggestionsCache;
  int _suggestionsStamp = -1;

  /// Calculé une fois par changement (et pas à chaque affichage) : avec des centaines de contacts,
  /// comparer toutes les paires à chaque message reçu ralentissait l'accueil.
  List<MergeSuggestion> get suggestions {
    if (!settings.suggestions) return const [];
    if (_suggestionsCache != null && _suggestionsStamp == _stamp) return _suggestionsCache!;
    final list = contacts().where((c) => !c.rooms.any(isGroup)).toList();
    // regroupés par prénom : on ne compare que les contacts qui ont le même
    final byFirst = <String, List<(Contact, List<String>, Set<Network>)>>{};
    for (final c in list) {
      final words = normalize(c.name).split(' ');
      if (words.first.length < 3) continue;
      (byFirst[words.first] ??= []).add((c, words, networksOf(c)));
    }
    final out = <MergeSuggestion>[];
    for (final group in byFirst.values) {
      for (var i = 0; i < group.length; i++) {
        for (var j = i + 1; j < group.length; j++) {
          final (a, na, sa) = group[i];
          final (b, nb, sb) = group[j];
          if (!_samePerson(na, nb, sa, sb)) continue;
          final s = MergeSuggestion(a, b);
          if (!data.dismissed.contains(s.id)) out.add(s);
        }
      }
    }
    // même ordre qu'avant : les conversations les plus récentes d'abord
    final rank = {for (final (i, c) in list.indexed) c.key: i};
    int pos(MergeSuggestion s) => (rank[s.a.key] ?? 0) < (rank[s.b.key] ?? 0) ? rank[s.a.key] ?? 0 : rank[s.b.key] ?? 0;
    out.sort((x, y) => pos(x).compareTo(pos(y)));
    _suggestionsCache = out.take(5).toList();
    _suggestionsStamp = _stamp;
    return out;
  }

  static bool _samePerson(List<String> na, List<String> nb, Set<Network> sa, Set<Network> sb) {
    if (na.first.length < 3 || na.first != nb.first) return false;
    // même prénom ; si les deux ont un nom de famille, l'initiale doit correspondre
    if (na.length > 1 && nb.length > 1 && na[1].isNotEmpty && nb[1].isNotEmpty && na[1][0] != nb[1][0]) return false;
    // réseaux différents (sinon ce sont sans doute deux personnes)
    return sa.intersection(sb).isEmpty;
  }

  Future<void> dismissSuggestion(MergeSuggestion s) async {
    data.dismissed.add(s.id);
    await _saveContactsData();
  }

  // ---------- Messages ----------

  List<Msg> mergedTimeline(Contact c) {
    final all = <Msg>[for (final r in c.rooms) ...r.timeline];
    // tri stable : des photos reçues à la même seconde gardent leur ordre d'envoi
    mergeSort(all, compare: (a, b) => a.ts.compareTo(b.ts));
    return all;
  }

  /// Photos et fichiers plus anciens que [from], du plus récent au plus ancien, et le repère pour continuer
  /// (null = début de la conversation). Ne touche pas aux messages affichés.
  Future<(List<Msg>, String?)> mediaBefore(RoomInfo room, String? from) async {
    final res = await api!.messages(room.id, from: from, limit: 50, mediaOnly: true);
    for (final ev in _list(res['state'])) {
      _applyState(room, ev);
    }
    final out = <Msg>[];
    for (var ev in _list(res['chunk'])) {
      if (ev['unsigned'] is Map && ev['unsigned']['redacted_because'] != null) continue;
      final content = ev['content'];
      final rel = content is Map ? content['m.relates_to'] : null;
      if (rel is Map && rel['rel_type'] == 'm.replace') {
        // photo arrivée après coup (MMS « en attente ») : c'est la modification qui porte l'image
        if (content['m.new_content'] is! Map) continue;
        ev = {...ev, 'event_id': rel['event_id'], 'content': content['m.new_content']};
      }
      try {
        final m = _parseMessage(room, ev);
        if (m != null) out.add(m);
      } catch (_) {} // un message mal formé n'arrête pas les autres
    }
    return (out, _str(res['end']));
  }

  Future<void> loadHistory(Contact c) async {
    await Future.wait([
      for (final room in c.rooms)
        if (room.hasMoreHistory && !room.loadingHistory) _loadRoomHistory(room),
    ]);
    notifyListeners();
  }

  Future<void> _loadRoomHistory(RoomInfo room) async {
    if (!complete) {
      // appli qui vient de s'ouvrir : l'historique gardé sur l'appareil arrive, inutile de le demander au serveur
      await whenComplete;
      room = rooms[room.id] ?? room;
      if (room.timeline.length >= 25 || room.loadingHistory || api == null) return;
    }
    room.loadingHistory = true;
    try {
      final res = await api!.messages(room.id, from: room.prevBatch);
      for (final ev in _list(res['state'])) {
        _applyState(room, ev);
      }
      final chunk = _list(res['chunk']);
      for (final ev in chunk) {
        _addTimelineEvent(room, ev, append: false);
      }
      room.prevBatch = _str(res['end']);
      if (chunk.isEmpty || room.prevBatch == null) room.hasMoreHistory = false;
    } catch (_) {
    } finally {
      room.loadingHistory = false;
    }
  }

  Msg _localEcho(RoomInfo room, String body, String msgtype, String txn, {String? replyTo, bool voice = false}) {
    final m = Msg(
        eventId: 'local-$txn',
        roomId: room.id,
        sender: myUserId ?? '',
        ts: DateTime.now().millisecondsSinceEpoch,
        body: body,
        msgtype: msgtype,
        replyTo: replyTo,
        voice: voice,
        mine: true,
        pending: true,
        txnId: txn);
    room.timeline.add(m);
    notifyListeners();
    return m;
  }

  Future<void> _sendWithEcho(RoomInfo room, Msg local, Future<Map<String, dynamic>> Function() content,
      {bool held = false}) async {
    // un message encore annulable dans cette conversation part d'abord : l'ordre est gardé
    if (!held && (_held.any((h) => h.room.id == room.id) || _heldFlight.containsKey(room.id))) await flushHeld(room.id);
    try {
      final c = await content();
      // photo : elle s'affiche tout de suite en grand, sans attendre le retour du serveur
      if (c['url'] is String) {
        local.mxc = c['url'];
        final info = c['info'];
        if (info is Map) {
          local.mimetype = info['mimetype'] as String?;
          local.width = (info['w'] as num?)?.toInt();
          local.height = (info['h'] as num?)?.toInt();
        }
        notifyListeners();
      }
      final id = await api!.sendEvent(room.id, 'm.room.message', c, txnId: local.txnId);
      if (room.timeline.contains(local)) {
        local.eventId = id;
        local.pending = false;
      }
    } catch (_) {
      local.failed = true;
      local.pending = false;
    }
    notifyListeners();
  }

  Map<String, dynamic> _withReply(Map<String, dynamic> c, String? replyTo) {
    if (replyTo != null) {
      c['m.relates_to'] = {
        'm.in_reply_to': {'event_id': replyTo}
      };
    }
    return c;
  }

  /// [mentions] : « @Jason » -> identifiant. Envoyées comme de vraies mentions (lien matrix.to +
  /// m.mentions) : WhatsApp et Messenger les reçoivent comme des tags, les SMS comme du texte « @Jason ».
  Future<void> sendText(RoomInfo room, String text, {String? replyTo, Map<String, String>? mentions, String? txnId}) async {
    final txn = txnId ?? MatrixApi.txnId();
    final local = _localEcho(room, text, 'm.text', txn, replyTo: replyTo);
    await _sendWithEcho(room, local, () async => _textContent(text, replyTo, mentions));
  }

  // ---------- Annuler un envoi ----------

  static const _heldPrefix = 'retenu.';
  final List<HeldMsg> _held = [];
  final Map<String, Future<void>> _heldFlight = {}; // salon -> envoi en cours d'un message retenu
  AppLifecycleListener? _heldLife;

  /// Messages de cette conversation encore annulables (le plus ancien d'abord).
  List<HeldMsg> heldFor(Contact c) => [for (final h in _held) if (c.rooms.any((r) => r.id == h.room.id)) h];

  /// Envoi depuis la zone d'écriture : le message s'affiche tout de suite et part après quelques secondes
  /// (réglable), le temps de toucher « Annuler ». Il part sans attendre si on quitte l'appli ou si un autre
  /// message suit. Une copie est gardée sur l'appareil : appli tuée pendant l'attente = envoyé au retour,
  /// avec le même identifiant d'envoi (le serveur ne le compte jamais deux fois).
  Future<void> sendTextUndoable(RoomInfo room, String text, {String? replyTo, Map<String, String>? mentions}) async {
    final secs = settings.undoSendSeconds;
    if (secs <= 0) return sendText(room, text, replyTo: replyTo, mentions: mentions);
    unawaited(flushHeld(room.id));
    final txn = MatrixApi.txnId();
    final wait = Duration(seconds: secs);
    final h = HeldMsg(
        room: room,
        msg: _localEcho(room, text, 'm.text', txn, replyTo: replyTo),
        mentions: mentions ?? const {},
        due: DateTime.now().add(wait));
    _held.add(h);
    h.timer = Timer(wait, () => unawaited(_sendHeld(h)));
    try {
      _heldLife ??= AppLifecycleListener(onHide: () => unawaited(flushAllHeld()));
    } catch (_) {} // pas d'interface (tests) : le minuteur suffit
    notifyListeners();
    try {
      final p = await SharedPreferences.getInstance();
      if (!_held.contains(h)) return; // déjà parti ou annulé
      await p.setString(
          '$_heldPrefix$txn',
          jsonEncode({
            'user': myUserId,
            'room': room.id,
            'text': text,
            'reply': replyTo,
            'mentions': h.mentions,
            'due': h.due.millisecondsSinceEpoch,
          }));
      if (!_held.contains(h) && !_heldFlight.containsKey(room.id)) await p.remove('$_heldPrefix$txn');
    } catch (_) {}
  }

  /// « Annuler » : le message disparaît sans être parti. Faux si c'est trop tard.
  bool cancelHeld(HeldMsg h) {
    if (!_held.remove(h)) return false;
    h.timer?.cancel();
    h.room.timeline.remove(h.msg);
    unawaited(_forgetHeld(h.msg.txnId!));
    notifyListeners();
    return true;
  }

  /// Fait partir tout de suite les messages encore annulables d'une conversation.
  Future<void> flushHeld(String roomId) async {
    for (final h in _held.where((h) => h.room.id == roomId).toList()) {
      unawaited(_sendHeld(h));
    }
    await _heldFlight[roomId];
  }

  Future<void> flushAllHeld() async {
    await Future.wait([for (final id in {for (final h in _held) h.room.id, ..._heldFlight.keys}) flushHeld(id)]);
  }

  Future<void> _sendHeld(HeldMsg h) {
    if (!_held.remove(h)) return Future.value();
    h.timer?.cancel();
    notifyListeners();
    final before = _heldFlight[h.room.id];
    late final Future<void> f;
    f = () async {
      await before;
      await _sendWithEcho(h.room, h.msg, () async => _textContent(h.msg.body, h.msg.replyTo, h.mentions), held: true);
      await _forgetHeld(h.msg.txnId!);
    }()
        .whenComplete(() {
      if (identical(_heldFlight[h.room.id], f)) _heldFlight.remove(h.room.id);
    });
    return _heldFlight[h.room.id] = f;
  }

  Future<void> _forgetHeld(String txn) async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.remove('$_heldPrefix$txn');
    } catch (_) {}
  }

  /// Au démarrage : un message retenu quand l'appli a été tuée part maintenant.
  Future<void> _restoreHeld() async {
    try {
      final p = await SharedPreferences.getInstance();
      for (final k in p.getKeys().where((k) => k.startsWith(_heldPrefix)).toList()..sort()) {
        final j = Map<String, dynamic>.from(jsonDecode(p.getString(k) ?? '{}') as Map);
        final text = j['text'], roomId = j['room'];
        if (j['user'] != myUserId || text is! String || roomId is! String) {
          await p.remove(k);
          continue;
        }
        // une autre fenêtre (bulle) l'a peut-être encore en main : on attend son heure, puis on revérifie
        final left = ((j['due'] as num?)?.toInt() ?? 0) + 2000 - DateTime.now().millisecondsSinceEpoch;
        if (left > 0) await Future.delayed(Duration(milliseconds: left.clamp(0, 60000)));
        await p.reload();
        if (!p.containsKey(k) || api == null) continue;
        final txn = k.substring(_heldPrefix.length);
        final reply = j['reply'] as String?;
        final mentions = Map<String, String>.from(j['mentions'] as Map? ?? const {});
        final room = rooms[roomId];
        if (room != null) {
          await sendText(room, text, replyTo: reply, mentions: mentions, txnId: txn);
        } else {
          await api!.sendEvent(roomId, 'm.room.message', _textContent(text, reply, mentions), txnId: txn);
        }
        await p.remove(k);
      }
    } catch (e, st) {
      Diag.error('message_retenu', e, st); // la copie reste : nouvel essai au prochain démarrage
    }
  }

  Map<String, dynamic> _textContent(String text, String? replyTo, Map<String, String>? mentions) {
    final used = {
      for (final e in (mentions ?? const <String, String>{}).entries)
        if (text.contains(e.key)) e.key: e.value
    };
    final content = <String, dynamic>{'msgtype': 'm.text', 'body': text};
    if (used.isNotEmpty) {
      String esc(String s) => s.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;').replaceAll('"', '&quot;');
      // les plus longs d'abord, pour que « @Jean-Pierre » ne soit pas pris pour « @Jean »
      final keys = used.keys.toList()..sort((a, b) => b.length.compareTo(a.length));
      final pattern = RegExp(keys.map(RegExp.escape).join('|'));
      final html = StringBuffer();
      var i = 0;
      for (final m in pattern.allMatches(text)) {
        html.write(esc(text.substring(i, m.start)));
        final k = m.group(0)!;
        html.write('<a href="https://matrix.to/#/${used[k]}">${esc(k)}</a>');
        i = m.end;
      }
      html.write(esc(text.substring(i)));
      content['format'] = 'org.matrix.custom.html';
      content['formatted_body'] = html.toString().replaceAll('\n', '<br>');
      content['m.mentions'] = {'user_ids': used.values.toSet().toList()};
    }
    return _withReply(content, replyTo);
  }

  Future<void> sendImage(RoomInfo room, Uint8List bytes, String mime, String filename,
      {int? width, int? height, String? replyTo, String? caption}) async {
    if (bytes.length > _smallEnough) {
      return sendMedia(room, XFile.fromData(bytes, name: filename, mimeType: mime),
          mime: mime, name: filename, replyTo: replyTo, caption: caption);
    }
    final txn = MatrixApi.txnId();
    final cap = caption?.trim() ?? '';
    final local = _localEcho(room, mime == 'image/gif' ? 'GIF' : '📷 Photo', 'm.image', txn, replyTo: replyTo);
    if (cap.isNotEmpty) local.caption = cap;
    await _sendWithEcho(room, local, () async {
      final mxc = await api!.upload(bytes, mime, filename);
      if (width == null || height == null) {
        // dimensions lues dans l'image : la miniature garde ses proportions chez tout le monde
        try {
          final codec = await ui.instantiateImageCodec(bytes);
          final f = await codec.getNextFrame();
          width = f.image.width;
          height = f.image.height;
          f.image.dispose();
        } catch (_) {}
      }
      return _withReply({
        'msgtype': 'm.image',
        // légende (MSC2530) : le texte dans body, le nom du fichier à part ; les passerelles l'envoient avec la photo
        'body': cap.isNotEmpty ? cap : filename,
        if (cap.isNotEmpty) 'filename': filename,
        'url': mxc,
        'info': {
          'mimetype': mime,
          'size': bytes.length,
          if (width != null) 'w': width,
          if (height != null) 'h': height,
        },
      }, replyTo);
    });
  }

  /// Envoie un fichier quelconque (PDF, document, fichier Drive…).
  /// Une vidéo part en vraie vidéo (lisible dans la conversation), le reste en fichier.
  Future<void> sendFile(RoomInfo room, Uint8List bytes, String mime, String filename, {String? replyTo, String? caption}) async {
    if (bytes.length > _smallEnough) {
      return sendMedia(room, XFile.fromData(bytes, name: filename, mimeType: mime),
          mime: mime, name: filename, replyTo: replyTo, caption: caption);
    }
    final txn = MatrixApi.txnId();
    final video = mime.startsWith('video/');
    final type = video ? 'm.video' : 'm.file';
    final cap = caption?.trim() ?? '';
    final local = _localEcho(room, video ? '🎬 Vidéo' : '📎 $filename', type, txn, replyTo: replyTo);
    if (cap.isNotEmpty) local.caption = cap;
    await _sendWithEcho(room, local, () async {
      final mxc = await api!.upload(bytes, mime, filename);
      return _withReply({
        'msgtype': type,
        'body': cap.isNotEmpty ? cap : filename,
        'filename': filename,
        'url': mxc,
        'info': {'mimetype': mime, 'size': bytes.length},
      }, replyTo);
    });
  }

  /// En dessous, tous les réseaux acceptent : inutile de demander la limite.
  static const _smallEnough = 5 * 1000 * 1000;

  /// Taille maximale acceptée par le réseau de cette conversation (null = pas de limite connue).
  /// La passerelle l'annonce dans le salon ; sinon, limites habituelles.
  Future<int?> mediaLimit(RoomInfo room, String kind) async {
    try {
      for (final e in await api!.roomState(room.id)) {
        if (e['type'] != 'com.beeper.room_features') continue;
        final content = e['content'];
        final file = content is Map ? content['file'] : null;
        final caps = file is Map ? file[kind] : null;
        final max = caps is Map ? caps['max_size'] : null;
        if (max is num && max > 0) return max.toInt();
      }
    } catch (_) {}
    return switch (networkOf(room)) {
      Network.messenger || Network.instagram => 25 * 1000 * 1000,
      Network.linkedin => 20 * 1024 * 1024,
      Network.twitter => kind == 'm.image' ? 5 * 1024 * 1024 : 100 * 1024 * 1024,
      Network.signal || Network.sms => 100 * 1024 * 1024,
      _ => null,
    };
  }

  /// Message qui remplace un fichier trop lourd pour le réseau : son nom, sa taille et le lien pour l'ouvrir.
  Future<Map<String, dynamic>> _linkContent(
      {required String kind, required String mxc, required String name, required String mime, required int size, String? thumb, String caption = ''}) async {
    final url = await bigFileLinker!(mxc: mxc, name: name, mime: mime, size: size, thumb: thumb);
    final icon = switch (kind) { 'm.image' => '📷', 'm.video' => '🎬', _ => '📎' };
    final text = '${caption.isEmpty ? '' : '$caption\n'}$icon $name (${(size / 1000 / 1000).round()} Mo, lien valable 30 jours)\n$url';
    return {'msgtype': 'm.text', 'body': text};
  }

  /// Envoi d'une photo, vidéo ou d'un fichier de n'importe quelle taille, lu par morceaux (jamais en entier
  /// en mémoire), avec l'avancement affiché dans la bulle. En cas d'échec, « Réessayer » reprend le même fichier.
  /// Plus lourd que ce que le réseau accepte (Messenger : 25 Mo) : la vidéo ou la photo est allégée toute seule ;
  /// si ce n'est pas possible, le fichier d'origine part sous forme de lien. Jamais de refus pour la taille.
  /// [uploadedMxc] : fichier d'origine déjà sur le serveur (nouvel essai), à ne pas renvoyer.
  Future<void> sendMedia(RoomInfo room, XFile file,
      {required String mime,
      String? name,
      int? width,
      int? height,
      int? durationMs,
      String? replyTo,
      String? caption,
      String? uploadedMxc}) async {
    final filename = (name != null && name.isNotEmpty) ? name : (file.name.isNotEmpty ? file.name : 'fichier');
    final kind = mime.startsWith('image/') && mime != 'image/heic'
        ? 'm.image'
        : mime.startsWith('video/')
            ? 'm.video'
            : 'm.file';
    final txn = MatrixApi.txnId();
    final cap = caption?.trim() ?? '';
    final local = _localEcho(
        room,
        switch (kind) { 'm.image' => '📷 Photo', 'm.video' => '🎬 Vidéo', _ => '📎 $filename' },
        kind,
        txn,
        replyTo: replyTo);
    if (cap.isNotEmpty) local.caption = cap;
    local.progress = 0;
    // l'original n'est jamais modifié : « Réessayer » repart de lui
    final w0 = width, h0 = height;
    var original = uploadedMxc;
    _pendingMedia[local.eventId] = (target) => sendMedia(target, file,
        mime: mime, name: name, width: w0, height: h0, durationMs: durationMs, caption: caption, uploadedMxc: original);
    XFile? lighter;
    await _sendWithEcho(room, local, () async {
      var source = file;
      var size = await file.length();
      var sentMime = mime;
      var sentName = filename;
      var asLink = false;
      final limit = size > _smallEnough ? await mediaLimit(room, kind) : null;
      if (limit != null && size > limit) {
        if (kind != 'm.file' && mediaFitter != null) {
          local.preparing = true;
          notifyListeners();
          try {
            var at = 0.0;
            lighter = await mediaFitter!(file, mime, limit, (p) {
              if (p - at < 0.01) return;
              at = p;
              local.progress = p;
              notifyListeners();
            });
          } catch (_) {}
          local.preparing = false;
          local.progress = 0;
          notifyListeners();
        }
        final n = lighter == null ? 0 : await lighter!.length();
        if (n > 0 && n <= limit) {
          source = lighter!;
          size = n;
          sentMime = kind == 'm.video' ? 'video/mp4' : 'image/jpeg';
          final dot = filename.lastIndexOf('.');
          sentName = '${dot > 0 ? filename.substring(0, dot) : filename}${kind == 'm.video' ? '.mp4' : '.jpg'}';
          // dimensions relues sur la version allégée
          width = null;
          height = null;
        } else {
          // sans service de liens, on envoie quand même : le réseau décidera
          asLink = bigFileLinker != null;
        }
      }
      // vidéo : une image de la vidéo part avec elle (vignette visible par tous, sur tous les appareils).
      // Si on n'y arrive pas, la vidéo part quand même, sans vignette.
      Map<String, dynamic>? thumbInfo;
      if (kind == 'm.video' && videoThumbnailer != null && source.path.isNotEmpty) {
        try {
          final t = await videoThumbnailer!(source.path);
          if (t != null) {
            final (bytes, tw, th) = t;
            final tmxc = await api!.upload(bytes, 'image/jpeg', 'vignette.jpg');
            thumbInfo = {
              'thumbnail_url': tmxc,
              'thumbnail_info': {'mimetype': 'image/jpeg', 'size': bytes.length, 'w': tw, 'h': th},
            };
            local.thumb = tmxc;
            // proportions de la vidéo (PC : vignette toujours carrée, donc rien à en tirer)
            if (tw != th && width == null && height == null) {
              width = tw;
              height = th;
              local.width = tw;
              local.height = th;
            }
            notifyListeners();
          }
        } catch (_) {}
      }
      var shown = 0.0;
      final mxc = (asLink ? original : null) ??
          await api!.uploadStream(source.openRead(), size, sentMime, sentName, onProgress: (p) {
        // pas plus d'un rafraîchissement par pour cent
        if (p - shown >= 0.01 || p >= 1) {
          shown = p;
          local.progress = p;
          notifyListeners();
        }
      });
      if (asLink) {
        original = mxc;
        return _withReply(
            await _linkContent(
                kind: kind,
                mxc: mxc,
                name: filename,
                mime: mime,
                size: size,
                thumb: thumbInfo?['thumbnail_url'] as String?,
                caption: cap),
            replyTo);
      }
      if (kind == 'm.image' && (width == null || height == null) && size < 40 * 1024 * 1024) {
        try {
          final codec = await ui.instantiateImageCodec(await source.readAsBytes());
          final f = await codec.getNextFrame();
          width = f.image.width;
          height = f.image.height;
          f.image.dispose();
        } catch (_) {}
      }
      return _withReply({
        'msgtype': kind,
        'body': cap.isNotEmpty ? cap : sentName,
        'filename': sentName,
        'url': mxc,
        'info': {
          'mimetype': sentMime,
          'size': size,
          if (width != null) 'w': width,
          if (height != null) 'h': height,
          if (durationMs != null) 'duration': durationMs,
          ...?thumbInfo,
        },
      }, replyTo);
    });
    local.progress = null;
    if (lighter != null) unawaited(mediaDiscard?.call(lighter!) ?? Future.value());
    if (!local.failed) _pendingMedia.remove('local-$txn');
  }

  /// Fichiers dont l'envoi a échoué avant d'arriver sur le serveur : de quoi les renvoyer à l'identique.
  final Map<String, Future<void> Function(RoomInfo)> _pendingMedia = {};

  Future<void> sendVoice(RoomInfo room, Uint8List bytes, String mime, int durationMs, {String? replyTo}) async {
    final txn = MatrixApi.txnId();
    final ext = mime.contains('ogg') ? 'ogg' : 'm4a';
    final local = _localEcho(room, '🎤 Message vocal', 'm.audio', txn, replyTo: replyTo, voice: true);
    await _sendWithEcho(room, local, () async {
      final mxc = await api!.upload(bytes, mime, 'vocal.$ext');
      return _withReply({
        'msgtype': 'm.audio',
        'body': 'Message vocal',
        'url': mxc,
        'info': {'mimetype': mime, 'size': bytes.length, 'duration': durationMs},
        'org.matrix.msc1767.audio': {'duration': durationMs},
        'org.matrix.msc3245.voice': {},
      }, replyTo);
    });
  }

  /// Messages que la passerelle n'a pas pu remettre (statut FAIL), par identifiant.
  final Map<String, bool> _remoteFailed = {};

  /// Réessaie un message non parti, sur le même réseau ou sur [via].
  Future<void> retry(Msg m, {RoomInfo? via}) async {
    final room = rooms[m.roomId];
    if (room == null) return;
    room.timeline.remove(m);
    notifyListeners();
    // déjà sur le serveur mais jamais remis : on retire l'original pour ne pas laisser de doublon
    if (!m.eventId.startsWith('local-')) {
      _remoteFailed.remove(m.eventId);
      try {
        await api!.redact(room.id, m.eventId);
      } catch (_) {}
    }
    await resend(m, via ?? room, keepReply: via == null);
  }

  /// Envoie à nouveau le contenu d'un message (texte, photo, vocal, fichier) dans [target].
  Future<void> resend(Msg m, RoomInfo target, {bool keepReply = false}) async {
    final reply = keepReply && target.id == m.roomId ? m.replyTo : null;
    // gros fichier jamais arrivé sur le serveur : on renvoie le même fichier
    final again = m.mxc == null ? _pendingMedia.remove(m.eventId) : null;
    if (again != null) return again(target);
    if (m.msgtype == 'm.text' || m.msgtype == 'm.notice' || m.mxc == null) {
      await sendText(target, m.body, replyTo: reply);
      return;
    }
    final txn = MatrixApi.txnId();
    final local = _localEcho(target, m.body, m.msgtype, txn, replyTo: reply);
    await _sendWithEcho(target, local, () async {
      // déjà refusé (ou trop lourd pour cet autre réseau) : le fichier, déjà sur le serveur, part en lien
      final size = m.size ?? 0;
      final limit = size > _smallEnough && bigFileLinker != null ? await mediaLimit(target, m.msgtype) : null;
      if (limit != null && size > limit) {
        return _withReply(
            await _linkContent(
                kind: m.msgtype,
                mxc: m.mxc!,
                name: switch (m.msgtype) {
                  'm.video' => 'Vidéo.mp4',
                  'm.image' => 'Photo.jpg',
                  _ => m.body.replaceFirst('📎 ', ''),
                },
                mime: m.mimetype ?? 'application/octet-stream',
                size: size,
                thumb: m.thumb,
                caption: m.caption ?? ''),
            reply);
      }
      return _withReply({
          'msgtype': m.msgtype,
          'body': m.body,
          'url': m.mxc,
          'info': {
            if (m.mimetype != null) 'mimetype': m.mimetype,
            if (m.durationMs != null) 'duration': m.durationMs,
          },
          if (m.voice) 'org.matrix.msc3245.voice': {},
        }, reply);
    });
  }

  void discard(Msg m) {
    rooms[m.roomId]?.timeline.remove(m);
    notifyListeners();
  }

  /// Ajoute ou retire ma réaction [key] sur un message.
  Future<void> toggleReaction(Msg m, String key) async {
    final room = rooms[m.roomId];
    if (room == null || m.eventId.startsWith('local-')) return;
    final mine = room.reactions.entries
        .where((e) => e.value.targetId == m.eventId && e.value.key == key && e.value.sender == myUserId)
        .firstOrNull;
    if (mine != null) {
      room.reactions.remove(mine.key);
      notifyListeners();
      if (!mine.key.startsWith('local-')) {
        try {
          await api!.redact(room.id, mine.key);
        } catch (_) {}
      }
      return;
    }
    final localId = 'local-${MatrixApi.txnId()}';
    room.reactions[localId] = Reaction(m.eventId, key, myUserId!);
    notifyListeners();
    try {
      final id = await api!.sendEvent(room.id, 'm.reaction', {
        'm.relates_to': {'rel_type': 'm.annotation', 'event_id': m.eventId, 'key': key}
      });
      final r = room.reactions.remove(localId);
      if (r != null) room.reactions[id] = r;
    } catch (_) {
      room.reactions.remove(localId);
    }
    notifyListeners();
  }

  // ---------- Messages importants, message épinglé, réponse en privé ----------

  bool isStarred(String eventId) => data.starred.containsKey(eventId);

  /// Listes en message : mes coches (suivies sur tous mes appareils). [asSent] = coches écrites dans le
  /// message lui-même : identiques, on ne garde rien (les corrections de l'auteur s'affichent alors telles quelles).
  Future<void> setListChecks(String eventId, Set<int> on, {Set<int>? asSent}) async {
    data.checks.remove(eventId);
    if (asSent == null || !setEquals(on, asSent)) {
      data.checks[eventId] = on.toList()..sort();
      // les plus anciennes s'effacent : jamais plus de 300 listes gardées
      while (data.checks.length > 300) {
        data.checks.remove(data.checks.keys.first);
      }
    }
    notifyListeners();
    await _saveContactsData();
  }

  /// Étoile sur un message (gardée dans le compte : visible sur tous les appareils).
  Future<void> toggleStar(Msg m) async {
    if (data.starred.remove(m.eventId) == null) {
      data.starred[m.eventId] = {'r': m.roomId, 't': m.ts, 'b': m.caption ?? m.body};
    }
    notifyListeners();
    await _saveContactsData();
  }

  Future<void> unstar(String eventId) async {
    if (data.starred.remove(eventId) == null) return;
    notifyListeners();
    await _saveContactsData();
  }

  /// Messages importants d'une conversation (ou de toutes), le plus récent d'abord.
  List<(String, Map<String, dynamic>)> starredIn([Contact? c]) {
    final ids = c?.rooms.map((r) => r.id).toSet();
    final out = [
      for (final e in data.starred.entries)
        if (ids == null || ids.contains(e.value['r'])) (e.key, e.value)
    ]..sort((a, b) => ((b.$2['t'] as num?) ?? 0).compareTo((a.$2['t'] as num?) ?? 0));
    return out;
  }

  /// Message épinglé en haut de la conversation (null = aucun, ou plus chargé).
  Msg? pinnedMsgOf(Contact c) {
    final id = data.pinnedMsg[c.key];
    if (id == null) return null;
    for (final r in c.rooms) {
      final m = r.findMsg(id);
      if (m != null) return m.deleted ? null : m;
    }
    // trop ancien pour être chargé : sa copie, pour qu'il reste toujours visible en haut
    final snap = data.pinnedSnap[c.key];
    if (snap == null || c.rooms.isEmpty) return null;
    final roomId = '${snap['r'] ?? c.rooms.first.id}';
    return _pinnedCopies[id] ??= Msg(
      eventId: id,
      roomId: rooms.containsKey(roomId) ? roomId : c.rooms.first.id,
      sender: '${snap['s'] ?? ''}',
      ts: (snap['t'] as num?)?.toInt() ?? 0,
      body: '${snap['b'] ?? ''}',
      msgtype: '${snap['m'] ?? 'm.text'}',
      mine: snap['s'] == myUserId,
    );
  }

  final Map<String, Msg> _pinnedCopies = {};

  bool isPinnedMsg(Contact c, Msg m) => data.pinnedMsg[c.key] == m.eventId;

  Future<void> setPinnedMsg(String contactKey, Msg? m) async {
    if (m == null) {
      data.pinnedMsg.remove(contactKey);
      data.pinnedSnap.remove(contactKey);
    } else {
      data.pinnedMsg[contactKey] = m.eventId;
      data.pinnedSnap[contactKey] = {
        'r': m.roomId,
        's': m.sender,
        't': m.ts,
        'b': m.caption ?? m.body,
        'm': m.mxc != null ? 'm.text' : m.msgtype,
      };
    }
    notifyListeners();
    await _saveContactsData();
  }

  /// Conversation directe avec quelqu'un d'un groupe (pour lui répondre en privé), s'il y en a une.
  Contact? directWith(String userId) {
    for (final c in contacts()) {
      for (final r in c.rooms) {
        if (!isGroup(r) && _otherPeople(r).contains(userId)) return c;
      }
    }
    return null;
  }

  /// Messages non lus d'une liste de conversations (une marquée « non lue » compte pour 1).
  static int unreadSum(Iterable<Contact> cs) {
    var n = 0;
    for (final c in cs) {
      final u = c.rooms.fold<int>(0, (a, r) => a + r.unread);
      n += u > 0 ? u : (c.isUnread ? 1 : 0);
    }
    return n;
  }

  /// Non lus par puce de l'accueil : « all » (Tout), une étiquette, ou un réseau.
  int unreadForChip({String? tag, Network? network}) {
    var cs = contacts();
    if (tag == 'all') {
      cs = cs.where((c) => !hiddenInAll(c)).toList();
    } else if (tag != null) {
      cs = cs.where((c) => hasTag(c, tag)).toList();
    }
    if (network != null) cs = cs.where((c) => networksOf(c).contains(network)).toList();
    return unreadSum(cs);
  }

  /// Qui a lu ce message (nom, heure de lecture), le plus tôt d'abord. Jamais moi ni l'auteur.
  List<(String, int)> readersOf(Msg m) {
    final room = rooms[m.roomId];
    if (room == null) return const [];
    final out = <(String, int)>[
      for (final e in room.readBy.entries)
        if (e.key != myUserId && e.key != m.sender && e.value[0] >= m.ts) (senderName(room, e.key), e.value[1])
    ]..sort((a, b) => a.$2.compareTo(b.$2));
    return out;
  }

  /// Membres d'un groupe qui n'ont pas encore lu ce message.
  List<String> notReadYet(Msg m) {
    final room = rooms[m.roomId];
    if (room == null) return const [];
    return [
      for (final u in groupMembers(room))
        if (u != m.sender && (room.readBy[u]?[0] ?? -1) < m.ts) senderName(room, u)
    ];
  }

  /// Qui écrit en ce moment dans cette conversation (noms). Oublié après 30 s sans nouvelle.
  List<String> typingIn(Contact c) {
    final now = DateTime.now().millisecondsSinceEpoch;
    return [
      for (final r in c.rooms)
        if (r.typing.isNotEmpty && now - r.typingAt < 30000)
          for (final u in r.typing) senderName(r, u)
    ];
  }

  final Map<String, int> _typingSentAt = {};

  /// Je suis en train d'écrire (au plus un envoi toutes les 4 s), ou j'ai fini.
  Future<void> sendTyping(RoomInfo room, bool typing) async {
    final net = networkOf(room);
    if (api == null || (net != null && net.viaPhone)) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final last = _typingSentAt[room.id];
    if (typing && last != null && now - last < 4000) return;
    if (!typing && last == null) return;
    if (typing) {
      _typingSentAt[room.id] = now;
    } else {
      _typingSentAt.remove(room.id);
    }
    try {
      await api!.setTyping(room.id, typing);
    } catch (_) {}
  }

  /// Peut-on encore modifier ce message ? (délais des réseaux : WhatsApp et Meta 15 min, Signal 24 h, Telegram 48 h)
  bool canEdit(Msg m, [DateTime? now]) {
    if (!m.mine || m.pending || m.failed || m.deleted || m.msgtype != 'm.text' || m.eventId.startsWith('local-')) return false;
    final room = rooms[m.roomId];
    if (room == null) return false;
    final age = (now ?? DateTime.now()).millisecondsSinceEpoch - m.ts;
    return switch (networkOf(room)) {
      Network.whatsapp || Network.messenger || Network.instagram => age < 15 * 60 * 1000,
      Network.signal => age < 24 * 3600 * 1000,
      Network.telegram => age < 48 * 3600 * 1000,
      null || Network.matrix => true,
      _ => false,
    };
  }

  /// Modifie un de mes messages (m.replace) : la passerelle le corrige chez la personne.
  Future<bool> editMessage(Msg m, String text) async {
    final t = text.trim();
    if (t.isEmpty || t == m.body) return true;
    final before = m.body;
    m.body = t;
    m.edited = true;
    notifyListeners();
    try {
      await api!.sendEvent(m.roomId, 'm.room.message', {
        'msgtype': 'm.text',
        'body': '* $t',
        'm.new_content': {'msgtype': 'm.text', 'body': t},
        'm.relates_to': {'rel_type': 'm.replace', 'event_id': m.eventId},
      });
      return true;
    } catch (_) {
      m.body = before;
      notifyListeners();
      return false;
    }
  }

  /// Transfère un message dans une autre conversation : le texte, ou le même média (photo, vidéo, vocal,
  /// fichier) sans le re-télécharger. Le contenu d'origine est relu sur le serveur ; à défaut, rebâti.
  Future<void> forwardMsg(RoomInfo room, Msg m) async {
    if (m.mxc == null) {
      await sendText(room, m.body);
      return;
    }
    final txn = MatrixApi.txnId();
    final local = _localEcho(room, m.body, m.msgtype, txn);
    local.mxc = m.mxc;
    local.caption = m.caption;
    await _sendWithEcho(room, local, () async {
      Map<String, dynamic>? content;
      try {
        final ev = await api!.getEvent(m.roomId, m.eventId);
        final c = ev['content'];
        if (c is Map && c['url'] == m.mxc) {
          content = {
            for (final e in Map<String, dynamic>.from(c).entries)
              if (e.key != 'm.relates_to' && e.key != 'm.new_content' && !e.key.startsWith('fi.mau') && !e.key.startsWith('com.beeper'))
                e.key: e.value,
          };
        }
      } catch (_) {}
      return content ??
          {
            'msgtype': m.msgtype,
            'body': m.caption ?? m.body.replaceFirst(RegExp(r'^(📎|🎬|📷|🎤|🎵)\s*'), ''),
            'url': m.mxc,
            'info': {if (m.mimetype != null) 'mimetype': m.mimetype, if (m.durationMs != null) 'duration': m.durationMs},
            if (m.voice) 'org.matrix.msc3245.voice': {},
          };
    });
  }

  /// Renvoie faux si le serveur n'a pas pu supprimer (le message réapparaît, rien n'est caché à tort).
  Future<bool> deleteMessage(Msg m) async {
    final room = rooms[m.roomId];
    if (room == null) return false;
    // pas encore parti : il suffit de le retirer de l'écran
    if (m.eventId.startsWith('local-')) {
      room.timeline.remove(m);
      notifyListeners();
      return true;
    }
    final before = m.body;
    m.deleted = true;
    m.body = 'Message supprimé';
    notifyListeners();
    try {
      await api!.redact(room.id, m.eventId);
      return true;
    } catch (_) {
      m.deleted = false;
      m.body = before;
      notifyListeners();
      return false;
    }
  }

  /// Marquer une conversation comme non lue (ou lue), synchronisé avec le PC.
  Future<void> setMarkedUnread(Contact c, bool unread) async {
    if (!unread) return markRead(c);
    final r = c.lastMsg == null ? c.rooms.firstOrNull : rooms[c.lastMsg!.roomId];
    if (r == null) return;
    r.markedUnread = true;
    notifyListeners();
    await _putMarked(r, true);
  }

  Future<void> _putMarked(RoomInfo r, bool v) async {
    for (final t in const ['m.marked_unread', 'com.famedly.marked_unread']) {
      try {
        await api!.setRoomAccountData(r.id, t, {'unread': v});
      } catch (_) {}
    }
  }

  void markRead(Contact c) {
    for (final r in c.rooms) {
      if (r.markedUnread) {
        r.markedUnread = false;
        _putMarked(r, false);
      }
      if (r.unread <= 0) continue;
      r.unread = 0;
      final last = r.timeline.where((m) => !m.pending && !m.eventId.startsWith('local-')).lastOrNull;
      // accusé public sur le dernier message affiché : coches bleues / « Vu » sur le réseau
      if (last != null) unawaited(_sendReceipt(r.id, last.eventId));
      // Le serveur compte aussi ce qui n'est pas une bulle (réaction, vote, modification, avis de la
      // passerelle…) : arrivé après le dernier message, la conversation restait « non lue » pour
      // toujours (WhatsApp surtout). Accusé privé jusqu'au tout dernier évènement : compteur à zéro.
      final tail = r.lastEventId;
      if (tail != null && tail != last?.eventId) unawaited(_sendReceipt(r.id, tail, private: true));
      // dernier évènement inconnu (conversation pas encore chargée, appli mise à jour) : demandé au serveur
      if (tail == null) unawaited(_readLatest(r.id, shown: last?.eventId));
    }
    notifyListeners();
  }

  /// Accusé jusqu'au dernier évènement de la conversation, demandé au serveur. [shown] = dernier message
  /// affiché (accusé public déjà parti) : l'accusé est alors privé, seulement pour remettre le compteur à zéro.
  Future<void> _readLatest(String roomId, {String? shown}) async {
    try {
      final res = await api!.messages(roomId, limit: 1);
      final chunk = res['chunk'];
      final id = chunk is List && chunk.isNotEmpty && chunk.first is Map ? chunk.first['event_id'] : null;
      if (id is! String || id == shown) return;
      rooms[roomId]?.lastEventId ??= id;
      await _sendReceipt(roomId, id, private: shown != null);
    } catch (_) {}
  }

  /// Accusés de lecture pas encore acceptés par le serveur (hors ligne…) : renvoyés après la synchro suivante,
  /// sinon la conversation redeviendrait « non lue » ailleurs (téléphone, montre, WhatsApp).
  /// Clé : salon (accusé public) ou salon + « |p » (accusé privé).
  final pendingReceipts = <String, String>{};

  Future<void> _sendReceipt(String roomId, String eventId, {bool private = false}) async {
    final key = private ? '$roomId|p' : roomId;
    pendingReceipts[key] = eventId;
    final ok = await (private ? api?.sendPrivateReceipt(roomId, eventId) : api?.sendReadReceipt(roomId, eventId)) ?? false;
    if (ok && pendingReceipts[key] == eventId) pendingReceipts.remove(key);
    if (!ok) Diag.count('lu_reessai');
  }

  Future<void> _retryReceipts() async {
    for (final e in pendingReceipts.entries.toList()) {
      final private = e.key.endsWith('|p');
      await _sendReceipt(private ? e.key.substring(0, e.key.length - 2) : e.key, e.value, private: private);
    }
  }

  // ---------- Recherche ----------

  /// Recherche dans tous les messages : sur le serveur, plus la copie locale (utile hors ligne).
  /// Recherche dans une seule conversation (tous ses réseaux), la plus récente d'abord.
  Future<List<Msg>> searchIn(Contact c, String term) async {
    final ids = c.rooms.map((r) => r.id).toSet();
    return [
      for (final r in await searchMessages(term))
        if (ids.contains(r.$2.roomId) && !r.$2.deleted) r.$2
    ];
  }

  Future<List<(Contact, Msg)>> searchMessages(String term) async {
    final results = <String, (Contact, Msg)>{};
    // corbeille comprise, mais jamais les contacts bloqués
    final all = contacts(includeTrash: true).where((c) => !data.blocked.containsKey(c.key)).toList();
    Contact? contactOf(String roomId) {
      final room = rooms[roomId];
      if (room == null) return null;
      final key = contactKeyOf(room);
      return all.where((c) => c.key == key).firstOrNull;
    }

    if (term.trim().isEmpty) return const [];
    // texte sans lettres latines (emoji, autre alphabet) : seulement la recherche du serveur
    final q = normalize(term);
    for (final room in q.isEmpty ? const <RoomInfo>[] : rooms.values) {
      for (final m in room.timeline) {
        if ((m.msgtype == 'm.text' && normalize(m.body).contains(q)) || (m.caption != null && normalize(m.caption!).contains(q))) {
          final c = contactOf(room.id);
          if (c != null) results[m.eventId] = (c, m);
        }
      }
    }
    try {
      for (final ev in await api!.search(term)) {
        final room = rooms[ev['room_id']];
        if (room == null) continue;
        final m = _parseMessage(room, ev);
        final c = contactOf(room.id);
        if (m != null && c != null) results[m.eventId] = (c, m);
      }
    } catch (_) {}
    final list = results.values.toList()..sort((a, b) => b.$2.ts.compareTo(a.$2.ts));
    return list;
  }


  // ---------- Fiches contact ----------

  /// Fiche d'un contact (téléphones, e-mails, anniversaire, société…). Jamais null.
  Map<String, dynamic> cardOf(String key) => data.cards[key] ?? <String, dynamic>{};

  List<Map<String, dynamic>> cardList(String key, String field) =>
      ((cardOf(key)[field] as List?) ?? const []).map((x) => Map<String, dynamic>.from(x as Map)).toList();

  /// Numéros connus d'un contact : ceux de la fiche + ceux visibles dans les identités (SMS, WhatsApp).
  List<String> phonesOf(Contact c) {
    final out = <String>[];
    final seen = <String>{};
    void add(String v) {
      final k = ContactsData.cardValueKey('phones', v);
      if (k.length >= 9 && seen.add(k)) out.add(v);
    }

    for (final p in cardList(c.key, 'phones')) {
      add('${p['v']}');
    }
    for (final r in c.rooms) {
      final n = roomName(r);
      if (phoneKey(n) != null) add(n);
      // WhatsApp : le numéro est dans l'identifiant de la personne (@whatsapp_33612345678:serveur)
      if (networkOf(r) == Network.whatsapp && !isGroup(r)) {
        for (final u in _otherPeople(r)) {
          final m = RegExp(r'^@whatsapp_(\d{8,15})(?::|$)').firstMatch(u);
          if (m != null) add('+${m.group(1)}');
        }
      }
    }
    return out;
  }

  // ---------- Analyse (regroupement, tri) ----------

  bool isDismissed(String id) => data.dismissed.contains(id);

  Future<void> restoreDismissed(Iterable<String> ids) async {
    data.dismissed.removeWhere(ids.contains);
    await _saveContactsData();
  }

  Future<void> dismissAll(Iterable<String> ids) async {
    for (final id in ids) {
      if (!data.dismissed.contains(id)) data.dismissed.add(id);
    }
    await _saveContactsData();
  }

  /// Charge un peu plus d'historique dans chaque conversation, pour mieux analyser (langue, alphabet).
  Future<void> deepScan({void Function(int done, int total)? progress}) async {
    final todo = rooms.values.where((r) => r.hasMoreHistory && !r.loadingHistory && r.timeline.length < 40).toList();
    var done = 0;
    progress?.call(0, todo.length);
    for (var i = 0; i < todo.length; i += 4) {
      await Future.wait([
        for (final r in todo.skip(i).take(4)) _loadRoomHistory(r),
      ]);
      done = (i + 4).clamp(0, todo.length);
      progress?.call(done, todo.length);
    }
    notifyListeners();
  }

  /// Plusieurs conversations à mettre à la corbeille d'un coup (réversible).
  Future<void> trashAll(Iterable<String> keys) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    for (final k in keys) {
      data.trash[k] = now;
    }
    await _saveContactsData();
  }

  Future<void> restoreAll(Iterable<String> keys) async {
    for (final k in keys) {
      data.trash.remove(k);
    }
    await _saveContactsData();
  }

  /// Qui possède déjà cet identifiant (numéro, e-mail) ? Un identifiant n'appartient qu'à une seule fiche.
  /// Conversation déjà ouverte avec ce numéro (WhatsApp, SMS…), pour y aller directement.
  Contact? chatForPhone(String number) {
    final k = ContactsData.cardValueKey('phones', number);
    if (k.length < 9) return null;
    for (final c in contacts(focus: false)) {
      if (c.rooms.isEmpty || c.rooms.any(isGroup)) continue;
      if (phonesOf(c).any((p) => ContactsData.cardValueKey('phones', p) == k)) return c;
    }
    return null;
  }

  Contact? ownerOf(String field, String value, {String? except}) {
    final k = ContactsData.cardValueKey(field, value);
    if (k.isEmpty) return null;
    for (final c in contacts(includeTrash: true, focus: false)) {
      if (c.key == except) continue;
      if (cardList(c.key, field).any((x) => ContactsData.cardValueKey(field, x['v']) == k)) return c;
      if (field == 'phones' && c.rooms.any((r) => ContactsData.cardValueKey('phones', roomName(r)) == k)) return c;
    }
    return null;
  }

  Future<void> saveCard(String key, Map<String, dynamic> card) async {
    card.removeWhere((k, v) => v == null || (v is String && v.trim().isEmpty) || (v is List && v.isEmpty));
    if (card.isEmpty) {
      data.cards.remove(key);
    } else {
      data.cards[key] = card;
    }
    await _saveContactsData();
  }

  /// Complète les fiches avec les contacts du téléphone (sans jamais écraser ce que tu as saisi).
  Future<int> importCards(Map<String, Map<String, dynamic>> byKey) async {
    var changed = 0;
    for (final e in byKey.entries) {
      final before = data.cards[e.key];
      final merged = ContactsData.mergeCards(before, e.value);
      if (before == null || merged.toString() != before.toString()) {
        data.cards[e.key] = merged;
        changed++;
      }
    }
    if (changed > 0) await _saveContactsData();
    return changed;
  }

  // ---------- Pro / perso ----------

  // ---------- Étiquettes (Pro, Perso, Famille) ----------

  /// Couleur des bulles d'une personne dans les groupes (null = couleur automatique).
  Future<void> setSenderColor(String userId, int? color) async {
    if (color == null) {
      data.senderColors.remove(userId);
    } else {
      data.senderColors[userId] = color;
    }
    await _saveContactsData();
    notifyListeners();
  }

  /// Étiquette personnalisée : création / modification (id absent = nouvelle). Renvoie son id.
  Future<String> saveCustomTag({String? id, required String name, required int color, required String icon}) async {
    final tid = id ?? 'c${DateTime.now().millisecondsSinceEpoch}';
    final t = {'id': tid, 'name': name, 'color': color, 'icon': icon};
    final i = data.customTags.indexWhere((x) => x['id'] == tid);
    if (i >= 0) {
      data.customTags[i] = t;
    } else {
      data.customTags.add(t);
    }
    await _saveContactsData();
    notifyListeners();
    return tid;
  }

  static String _dayTag(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  /// Le rappel d'anniversaire de ce contact a-t-il été effacé aujourd'hui ?
  bool birthdayDismissed(String key) => data.birthdayDone.contains('$key|${_dayTag(DateTime.now())}');

  /// Efface le rappel d'anniversaire du jour (synchronisé entre appareils, revient l'an prochain).
  Future<void> dismissBirthday(String key) async {
    final today = _dayTag(DateTime.now());
    data.birthdayDone = [
      for (final e in data.birthdayDone)
        if (e.endsWith('|$today')) e, // on ne garde que ceux du jour : la liste reste minuscule
      '$key|$today',
    ];
    notifyListeners();
    await _saveContactsData();
  }

  /// Remet le rappel d'anniversaire du jour (bouton Annuler).
  Future<void> undoBirthday(String key) async {
    data.birthdayDone = [for (final e in data.birthdayDone) if (e != '$key|${_dayTag(DateTime.now())}') e];
    notifyListeners();
    await _saveContactsData();
  }

  /// Efface le rappel « Tu n'as pas répondu » d'une question (partout) ; une nouvelle question le fera revenir.
  Future<void> dismissReply(String roomId, int ts) async {
    final old = DateTime.now().subtract(const Duration(days: 14)).millisecondsSinceEpoch;
    data.replyDone.removeWhere((_, t) => t < old); // trop vieux pour être proposé : la liste reste petite
    data.replyDone[roomId] = ts;
    await _saveContactsData();
  }

  /// Bouton « Annuler » après avoir effacé un rappel.
  Future<void> undoReply(String roomId) async {
    data.replyDone.remove(roomId);
    await _saveContactsData();
  }

  /// Efface un colis du bandeau (partout) ; un nouveau message à son sujet le fera revenir.
  Future<void> dismissParcel(String key, int ts) async {
    final old = DateTime.now().subtract(const Duration(days: 30)).millisecondsSinceEpoch;
    data.parcelDone.removeWhere((_, t) => t < old);
    data.parcelDone[key] = ts;
    await _saveContactsData();
  }

  Future<void> undoParcel(String key) async {
    data.parcelDone.remove(key);
    await _saveContactsData();
  }

  /// Ordre et visibilité des puces de l'accueil.
  Future<void> setChipLayout({List<String>? order, List<String>? hidden}) async {
    if (order != null) data.tagOrder = order;
    if (hidden != null) data.hiddenChips = hidden;
    await _saveContactsData();
    notifyListeners();
  }

  /// Ajoute une étiquette à un contact (bouton +). Perso retire Pro.
  Future<void> addTagTo(String key, String tag) async {
    final c = contactByKey(key);
    final set = {...tagsOf(key, rooms: c?.rooms), tag};
    if (tag == 'perso') {
      set.remove('pro');
      _clearProFlags(key, c);
    }
    _setTagsLocal(key, set, c);
    await _saveContactsData();
    notifyListeners();
  }

  /// Retire une étiquette d'un contact (bouton −). Retirer Perso le passe en Pro.
  Future<void> removeTagFrom(String key, String tag) async {
    final c = contactByKey(key);
    final set = {...tagsOf(key, rooms: c?.rooms)}..remove(tag);
    // retiré de Perso sans autre étiquette : il passe en Pro (sinon il resterait Perso par défaut)
    if (tag == 'perso' && set.isEmpty) set.add('pro');
    if (tag == 'pro') _clearProFlags(key, c);
    _setTagsLocal(key, set, c);
    await _saveContactsData();
    notifyListeners();
  }

  void _clearProFlags(String key, Contact? c) {
    for (final r in c?.rooms ?? const <RoomInfo>[]) {
      data.proRooms.remove(r.id);
    }
    final phones = data.cards[key]?['phones'];
    if (phones is List) {
      for (final p in phones) {
        if (p is Map) p['pro'] = false;
      }
    }
  }

  /// Supprime une étiquette personnalisée (les contacts la perdent, rien d'autre ne change).
  Future<void> deleteCustomTag(String id) async {
    data.customTags.removeWhere((x) => x['id'] == id);
    for (final k in data.tags.keys.toList()) {
      final set = _tagSet(data.tags[k])..remove(id);
      data.tags[k] = set.join(',');
    }
    await _saveContactsData();
    notifyListeners();
  }

  // Les étiquettes sont cumulables : stockées « pro,famille,c123 ».
  static Set<String> _tagSet(String? v) => v == null ? <String>{} : v.split(',').where((x) => x.isNotEmpty).toSet();

  /// Étiquettes d'un numéro (contact du téléphone sans conversation) : elles suivent quand la conversation démarre.
  Set<String> tagsOfPhone(Object? phone) {
    final k = ContactsData.cardValueKey('phones', phone);
    return k.length < 9 ? <String>{} : _tagSet(data.tags['tel:$k']);
  }

  /// Étiquettes d'un contact : les siennes (si tu les as choisies), sinon celles de ses numéros.
  Set<String> tagsOf(String key, {Iterable<RoomInfo>? rooms}) {
    final own = data.tags[key];
    if (own != null) return _tagSet(own);
    final out = <String>{};
    for (final r in rooms ?? contactByKey(key)?.rooms ?? const <RoomInfo>[]) {
      out.addAll(tagsOfPhone(roomName(r)));
    }
    for (final p in cardList(key, 'phones')) {
      out.addAll(tagsOfPhone(p['v']));
    }
    return out;
  }

  // ---------- Options des étiquettes ----------

  bool tagFlag(String tag, String flag) => data.tagFlags[tag]?.contains(flag) ?? false;

  Future<void> setTagFlag(String tag, String flag, bool on) async {
    final l = {...?data.tagFlags[tag]};
    on ? l.add(flag) : l.remove(flag);
    if (l.isEmpty) {
      data.tagFlags.remove(tag);
    } else {
      data.tagFlags[tag] = l.toList()..sort();
    }
    await _saveContactsData();
    await _syncMutedRooms();
    notifyListeners();
  }

  bool _flagged(Contact c, String flag) {
    for (final e in data.tagFlags.entries) {
      if (e.value.contains(flag) && hasTag(c, e.key)) return true;
    }
    return false;
  }

  /// Pas dans « Tout » (étiquette « Masquer dans Tout », ex. Pub) : visible seulement dans sa puce.
  bool hiddenInAll(Contact c) => data.tagFlags.isNotEmpty && _flagged(c, 'hideAll');

  /// Pas de notification (étiquette « Pas de notifications »).
  bool tagMuted(Contact c) => data.tagFlags.isNotEmpty && _flagged(c, 'mute');

  bool hasTag(Contact c, String tag) {
    if (tag == 'pro') return c.rooms.any((r) => isProRoom(r, contactKey: c.key));
    // Perso : marqué Perso à la main, ou par défaut tout contact sans aucune autre étiquette.
    // Un contact rangé ailleurs (Pub, Famille, une étiquette perso…) n'apparaît plus dans Perso.
    if (tag == 'perso') {
      final t = tagsOf(c.key, rooms: c.rooms);
      if (t.contains('perso')) return true;
      if (t.isNotEmpty) return false;
      return !c.rooms.any((r) => isProRoom(r, contactKey: c.key));
    }
    return tagsOf(c.key, rooms: c.rooms).contains(tag);
  }

  /// Étiquettes d'un contact (ensemble vide = aucune). Ses numéros suivent, pour les garder partout.
  Future<void> setTags(String key, Set<String> tags) async {
    _setTagsLocal(key, tags, contactByKey(key));
    await _saveContactsData();
    notifyListeners();
  }

  /// Plusieurs conversations d'un coup : ajoute ces étiquettes (ensemble vide = tout retirer).
  Future<void> addTagsMany(Iterable<String> keys, Set<String> tags) async {
    for (final k in keys) {
      final c = contactByKey(k);
      _setTagsLocal(k, tags.isEmpty ? <String>{} : {...tagsOf(k, rooms: c?.rooms), ...tags}, c);
    }
    await _saveContactsData();
    notifyListeners();
  }

  void _setTagsLocal(String key, Set<String> tags, Contact? c) {
    final v = tags.join(',');
    data.tags[key] = v;
    final phones = <Object?>[
      for (final r in c?.rooms ?? const <RoomInfo>[]) roomName(r),
      for (final p in cardList(key, 'phones')) p['v'],
    ];
    for (final ph in phones) {
      final k = ContactsData.cardValueKey('phones', ph);
      if (k.length < 9) continue;
      if (tags.isEmpty) {
        data.tags.remove('tel:$k');
      } else {
        data.tags['tel:$k'] = v;
      }
    }
    if (!tags.contains('pro')) {
      for (final r in c?.rooms ?? const <RoomInfo>[]) {
        data.proRooms.remove(r.id);
      }
    }
  }

  /// Contact du téléphone sans conversation : les étiquettes sont posées sur ses numéros.
  Future<void> setPhoneTags(Iterable<Object?> phones, Set<String> tags) async {
    for (final ph in phones) {
      final k = ContactsData.cardValueKey('phones', ph);
      if (k.length < 9) continue;
      if (tags.isEmpty) {
        data.tags.remove('tel:$k');
      } else {
        data.tags['tel:$k'] = tags.join(',');
      }
    }
    await _saveContactsData();
    notifyListeners();
  }

  /// Une identité est « pro » si tu l'as marquée, si le contact a l'étiquette Pro,
  /// ou si son numéro est marqué pro dans la fiche (sauf si tu as choisi ses étiquettes sans Pro).
  /// Séparation pro / perso activée ? Pas encore choisi : oui si le compte utilise déjà le pro.
  bool get proSplit =>
      settings.proSplit ??
      (data.proRooms.isNotEmpty ||
          data.exceptions.isNotEmpty ||
          settings.focusMode != 'on' ||
          data.tags.values.any((v) => v.split(',').contains('pro')));

  /// Désactivée, plus rien n'est « pro » (les réglages restent gardés et reviennent si on la réactive).
  bool isProRoom(RoomInfo room, {String? contactKey}) {
    if (!proSplit) return false;
    if (data.proRooms.contains(room.id)) return true;
    final key = contactKey ?? contactKeyOf(room);
    final own = data.tags[key];
    final t = own != null ? _tagSet(own) : tagsOfPhone(roomName(room));
    if (t.contains('pro')) return true;
    if (t.contains('perso')) return false;
    final k = ContactsData.cardValueKey('phones', roomName(room));
    if (k.length < 9) return false;
    return cardList(key, 'phones').any((p) => p['pro'] == true && ContactsData.cardValueKey('phones', p['v']) == k);
  }

  bool isRoomMuted(RoomInfo room, {String? contactKey}) {
    if (convMuted(contactKey ?? contactKeyOf(room))) return true;
    if (!settings.proMuted(DateTime.now())) return false;
    return wouldMuteWhenProOff(room, contactKey: contactKey);
  }

  /// Ce salon est-il coupé quand le pro est coupé ? (sans regarder l'heure)
  bool wouldMuteWhenProOff(RoomInfo room, {String? contactKey}) {
    final key = contactKey ?? contactKeyOf(room);
    if (!isProRoom(room, contactKey: key)) return false;
    return settings.focusMode == 'all_off' || !data.exceptions.contains(key);
  }

  Future<void> setRoomPro(String roomId, bool pro) async {
    data.proRooms.remove(roomId);
    if (pro) data.proRooms.add(roomId);
    await _saveContactsData();
  }

  Future<void> setException(String key, bool on) async {
    data.exceptions.remove(key);
    if (on) data.exceptions.add(key);
    await _saveContactsData();
  }

  Future<void> setFocusMode(String mode) async {
    settings.focusMode = mode;
    await saveSettings();
  }

  // ---------- Messages programmés et en attente ----------

  Outbox outbox = Outbox();

  Future<void> _saveOutbox() async {
    notifyListeners();
    _scheduleSave();
    await _publishOutboxNext();
    await _putAccount(Outbox.type, () => outbox.toJson());
  }

  /// Heure du prochain message programmé, lue par le service d'arrière-plan : il l'envoie à l'heure
  /// même appli fermée (et le serveur le fait aussi, téléphone éteint).
  Future<void> _publishOutboxNext() async {
    try {
      final times = outbox.items.map((x) => x.at).whereType<int>().toList()..sort();
      final p = await SharedPreferences.getInstance();
      if (times.isEmpty) {
        await p.remove('outboxNext');
      } else {
        await p.setInt('outboxNext', times.first);
      }
      onOutboxNextChanged?.call();
    } catch (_) {}
  }

  // ---------- Groupes d'envoi (un message, chacun le reçoit séparément) ----------

  List<SendGroup> sendGroups = [];
  Map<String, int> mailingOpened = {};

  /// Conversation ouverte seulement pour un envoi groupé, où rien d'autre ne s'est dit depuis : pas sur l'accueil.
  bool onlyMailing(Contact c) =>
      c.rooms.isNotEmpty &&
      c.rooms.every((r) {
        final at = mailingOpened[r.id];
        return at != null && (r.homeMsg?.ts ?? 0) < at;
      });

  /// Ouvre une conversation avec un numéro du répertoire (WhatsApp, sinon SMS), sans rien lui envoyer.
  /// Celle qui existe déjà est reprise. null : ni l'un ni l'autre n'a marché.
  Future<RoomInfo?> openForMailing(String name, String phone, {Duration poll = const Duration(milliseconds: 500)}) async {
    final known = chatForPhone(phone);
    if (known != null) return sendRoomOf(known);
    final number = phone.replaceAll(RegExp(r'[^0-9+]'), '').replaceFirst(RegExp(r'^00'), '+').replaceFirst(RegExp(r'^0'), '+33');
    for (final net in const ['whatsapp', 'gmessages']) {
      try {
        final r = await api!.bridge(net, 'POST', '/v3/create_dm/${Uri.encodeComponent(number)}');
        final id = r['dm_room_mxid'] ?? r['dm_room_id'] ?? r['room_id'];
        if (id is! String) continue;
        if (!rooms.containsKey(id)) {
          mailingOpened = {...mailingOpened, id: DateTime.now().millisecondsSinceEpoch};
          await _saveSendGroups();
        }
        // la conversation arrive en invitation, l'appli la rejoint
        for (var i = 0; i < 30 && contacts(includeTrash: true).every((c) => c.rooms.every((r) => r.id != id)); i++) {
          if (i % 4 == 2) unawaited(acceptInvites());
          await Future.delayed(poll);
        }
        final room = rooms[id];
        if (room == null) continue;
        final key = contactKeyOf(room);
        final c = contactByKey(key);
        if (name.trim().isNotEmpty && c != null && data.names[key] == null && looksLikePhone(c.name)) {
          data.names[key] = name.trim();
          await _saveContactsData();
        }
        return room;
      } catch (_) {} // pas sur ce réseau, ou réseau déconnecté : on essaie l'autre
    }
    return null;
  }

  /// Enregistre un groupe (nouveau ou modifié). Faux : pas de réseau, rien n'est changé.
  Future<bool> saveSendGroup(SendGroup g) async {
    if (!await _listReady(SendGroup.type)) return false;
    final i = sendGroups.indexWhere((x) => x.id == g.id);
    sendGroups = [...sendGroups];
    i < 0 ? sendGroups.add(g) : sendGroups[i] = g;
    await _saveSendGroups();
    return true;
  }

  Future<bool> deleteSendGroup(String id) async {
    if (!await _listReady(SendGroup.type)) return false;
    sendGroups = sendGroups.where((g) => g.id != id).toList();
    await _saveSendGroups();
    return true;
  }

  Future<void> _saveSendGroups() async {
    notifyListeners();
    _scheduleSave();
    await _putAccount(SendGroup.type, () => SendGroup.listToJson(sendGroups, mailingOpened));
  }

  /// Note un envoi (ou un envoi programmé) dans l'historique du groupe : tous mes appareils reconnaissent
  /// ainsi ces messages et ne font pas remonter les conversations sur l'accueil.
  Future<bool> logMailing(String groupId, MailingLog log) async {
    final g = sendGroups.where((x) => x.id == groupId).firstOrNull;
    if (g == null) return true;
    final kept = g.log.length > 30 ? g.log.sublist(g.log.length - 30) : g.log;
    return saveSendGroup(g.withLog([...kept, log]));
  }

  void _markMailing(RoomInfo room) {
    if (sendGroups.isEmpty) return;
    for (final m in room.timeline.reversed) {
      if (m.mailing) continue;
      if (!m.mine || !sendGroups.any((g) => g.log.any((l) => l.matches(room.id, m.ts, m.body)))) return;
      m.mailing = true;
      _scheduleSave();
    }
  }

  /// Le réseau où écrire à quelqu'un : celui où il a écrit en dernier (comme dans sa conversation).
  /// Snapchat et TikTok, qui dépendent des notifications du téléphone, seulement s'il n'y a rien d'autre.
  RoomInfo? sendRoomOf(Contact c) {
    final ok = c.rooms.where((r) => !(networkOf(r)?.viaPhone ?? true)).toList();
    RoomInfo? best;
    var ts = -1;
    for (final r in ok.isEmpty ? c.rooms : ok) {
      final heard = r.timeline.where((m) => !m.mine).lastOrNull?.ts ?? 0;
      if (heard > ts) {
        ts = heard;
        best = r;
      }
    }
    return best;
  }

  /// Programme un message différent pour chaque conversation, en une seule écriture. Ils partent à quelques
  /// secondes d'écart. [tag] permet de les retrouver ensemble (voir [outboxTagged]).
  Future<bool> scheduleMany(List<(RoomInfo, String)> messages, DateTime at, {required String tag}) async {
    if (!await _listReady(Outbox.type)) return false;
    final now = DateTime.now().microsecondsSinceEpoch;
    for (final (i, (room, text)) in messages.indexed) {
      outbox.items.add(OutboxItem(
          id: '$tag.$now.$i', roomId: room.id, text: text, at: at.add(Duration(seconds: 2 * i)).millisecondsSinceEpoch));
    }
    await _saveOutbox();
    return true;
  }

  List<OutboxItem> outboxTagged(String tag) => outbox.items.where((x) => x.id.startsWith('$tag.')).toList();

  /// Modifie un envoi programmé : [text] donne le nouveau message de chaque conversation (null = retiré de la
  /// liste), [at] la nouvelle heure de départ. Part toujours de la liste du serveur : un message déjà parti n'y
  /// est plus, il ne peut donc pas repartir. Faux : trop tard, ou pas de connexion (rien n'est changé).
  Future<bool> changeTagged(String tag, String? Function(String roomId) text, {DateTime? at}) async {
    final a = api;
    if (a == null || _dirtyAccount.containsKey(Outbox.type) || _writingAccount.contains(Outbox.type)) return false;
    try {
      final fresh = Outbox.fromJson(await a.getAccountData(Outbox.type));
      final soon = DateTime.now().add(const Duration(seconds: 30)).millisecondsSinceEpoch;
      final mine = fresh.items.where((x) => x.id.startsWith('$tag.')).toList();
      if (mine.isEmpty || mine.any((x) => x.at != null && x.at! < soon)) return false;
      final out = <OutboxItem>[];
      var i = 0;
      for (final x in fresh.items) {
        if (!mine.contains(x)) {
          out.add(x);
          continue;
        }
        final t = text(x.roomId);
        if (t == null) continue;
        out.add(OutboxItem(
            id: x.id, // le même : si le serveur l'envoyait à cet instant, il ne partirait qu'une fois
            roomId: x.roomId,
            text: t,
            at: at == null ? x.at : at.add(Duration(seconds: 2 * i++)).millisecondsSinceEpoch));
      }
      final box = Outbox(out);
      await a.setAccountData(Outbox.type, box.toJson());
      if (!identical(a, api)) return false;
      outbox = box;
      _scheduleSave();
      notifyListeners();
      await _publishOutboxNext();
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> cancelTagged(String tag) => changeTagged(tag, (_) => null);

  Future<void> scheduleText(RoomInfo room, String text, {DateTime? at, String? replyTo}) async {
    await _listReady(Outbox.type);
    outbox.items.add(OutboxItem(
      id: 'o${DateTime.now().microsecondsSinceEpoch}',
      roomId: room.id,
      text: text,
      at: at?.millisecondsSinceEpoch,
      replyTo: replyTo,
    ));
    await _saveOutbox();
  }

  Future<void> updateOutbox(OutboxItem item, {required String text, DateTime? at}) async {
    final i = outbox.items.indexWhere((x) => x.id == item.id);
    if (i < 0) return; // déjà parti
    outbox.items[i] = OutboxItem(id: item.id, roomId: item.roomId, text: text, at: at?.millisecondsSinceEpoch, replyTo: item.replyTo);
    await _saveOutbox();
  }

  Future<void> cancelOutbox(OutboxItem item) async {
    outbox.items.removeWhere((x) => x.id == item.id);
    await _saveOutbox();
  }

  Future<void> sendOutboxNow(OutboxItem item) async {
    outbox.items.removeWhere((x) => x.id == item.id);
    await _saveOutbox();
    final room = rooms[item.roomId];
    if (room != null) await sendText(room, item.text, replyTo: item.replyTo);
  }

  List<OutboxItem> outboxFor(Contact c) {
    final ids = {for (final r in c.rooms) r.id};
    return outbox.items.where((x) => ids.contains(x.roomId)).toList();
  }

  bool _sendingDue = false;
  /// Tâches à lancer après chaque synchro (ex. recopier les notifications Snapchat).
  final List<Future<void> Function()> afterSyncHooks = [];

  /// Salon Snapchat / TikTok d'une conversation (créé au premier message), puis le message y est recopié.
  Future<void> ingestSnap(
      {required String conversation, required String sender, required String text, required int time, String protocol = 'snapchat'}) async {
    final label = protocol == 'tiktok' ? 'TikTok' : 'Snapchat';
    var room = rooms.values
        .where((r) => r.bridgeProtocol == protocol && r.explicitName == conversation)
        .firstOrNull;
    String roomId;
    if (room == null) {
      roomId = await api!.createRoom({
        'name': conversation,
        'preset': 'private_chat',
        'is_direct': false,
        'initial_state': [
          {
            'type': 'm.bridge',
            'state_key': 'fr.louis.$protocol/$conversation',
            'content': {
              'protocol': {'id': protocol, 'displayname': label},
              'channel': {'id': conversation},
            },
          },
        ],
      });
      room = rooms.putIfAbsent(roomId, () => RoomInfo(roomId))
        ..explicitName = conversation
        ..bridgeProtocol = protocol;
    } else {
      roomId = room.id;
    }
    await api!.sendEvent(roomId, 'm.room.message', {
      'msgtype': 'm.text',
      'body': text,
      'fr.louis.snap.from': sender,
      'fr.louis.snap.time': time,
    });
  }

  /// Ma réponse Snapchat / TikTok (partie par la notification du téléphone) : gardée dans l'historique.
  /// [viaPhone] : écrite sur le PC ou le web, le téléphone l'enverra à sa prochaine synchro.
  Future<void> recordSnapReply(RoomInfo room, String text, {bool viaPhone = false}) async {
    final txn = MatrixApi.txnId();
    final local = _localEcho(room, text, 'm.text', txn);
    await _sendWithEcho(room, local, () async => {
          'msgtype': 'm.text',
          'body': text,
          if (viaPhone) 'fr.louis.relay.pending': true,
        });
  }

  bool _placeholdersRepaired = false;

  /// Salons déjà vérifiés pendant ce lancement (une seule demande au serveur par salon).
  final Set<String> _createChecked = {};
  bool _checkingAppRooms = false;

  /// Salons entre comptes de l'appli (sans passerelle) dont on ne connaît pas encore la nature. Une liste
  /// partagée rejointe par une version d'avant la 2.10.7 est restée rangée comme « conversation » : son titre
  /// (« Sin ») devenait le nom de la personne qui l'a partagée. On demande au serveur la fiche de création
  /// de ces salons (une fois chacun) et on range chaque liste à sa place, dans l'onglet Listes.
  Future<void> _checkAppRooms() async {
    if (_checkingAppRooms || api == null) return;
    _checkingAppRooms = true;
    final found = <String>[];
    try {
      final todo = rooms.values
          .where((r) => r.createType == null && !_createChecked.contains(r.id) && networkOf(r) == Network.matrix)
          .toList();
      for (final room in todo) {
        try {
          final state = await api!.roomState(room.id);
          _createChecked.add(room.id);
          final create = state.where((e) => e['type'] == 'm.room.create').firstOrNull;
          final t = create?['content'] is Map ? (create!['content'] as Map)['type'] : null;
          room.createType = t is String ? t : '';
          if (t == sharedListRoomType) {
            rooms.remove(room.id);
            if (sharedListRooms.add(room.id)) found.add(room.id);
          } else if (t == cloudRoomType && (cloudRoomId == null || cloudRoomId == room.id)) {
            cloudRoomId = room.id;
            rooms.remove(room.id);
          }
        } on MatrixException catch (_) {
          _createChecked.add(room.id); // salon quitté, refusé… : pas redemandé à chaque synchro
        } catch (_) {
          // hors connexion : réessayé à la prochaine synchro
        }
      }
      if (todo.isNotEmpty) {
        _stamp++;
        notifyListeners();
        _scheduleSave();
      }
      if (found.isEmpty) return;
      // gardé dans le compte (retrouvé sur un autre appareil), sans perdre les listes déjà notées
      try {
        final saved = await api!.getAccountData(sharedListsType);
        final ids = <String>{
          ...(saved?['rooms'] is List ? (saved!['rooms'] as List).whereType<String>() : const <String>[]),
          ...sharedListRooms,
        };
        await api!.setAccountData(sharedListsType, {'rooms': ids.toList()});
      } catch (_) {}
      for (final id in found) {
        try {
          onSharedListSync?.call(id, const {}, true);
        } catch (e, st) {
          Diag.error('synchro_liste_partagee', e, st);
        }
      }
    } finally {
      _checkingAppRooms = false;
    }
  }

  /// Photos MMS reçues avant la 2.9.47 : restées « Waiting for attachment… » dans la copie locale.
  /// Une fois par lancement, on va chercher leur dernière version (la vraie photo) sur le serveur.
  Future<void> _repairPlaceholders() async {
    if (_placeholdersRepaired || api == null) return;
    _placeholdersRepaired = true;
    var changed = false;
    for (final room in rooms.values) {
      for (final m in [...room.timeline]) {
        // avis de passerelle (m.notice) « Waiting for attachment… », ou déjà renommé « photo.jpg · modifié »
        final placeholder = m.body.startsWith('Waiting for attachment') || (m.msgtype == 'm.notice' && m.edited);
        if (m.mxc != null || m.mine || !placeholder) continue;
        try {
          final r = await api!.edits(room.id, m.eventId);
          for (final ev in (r['chunk'] as List? ?? const [])) {
            final nc = ev is Map && ev['content'] is Map ? ev['content']['m.new_content'] : null;
            if (nc is! Map || ev['sender'] != m.sender) continue;
            final i = room.timeline.indexOf(m);
            if (i >= 0) room.timeline[i] = _withEdit(room, m, Map<String, dynamic>.from(nc));
            changed = true;
            break;
          }
        } catch (_) {}
      }
    }
    if (changed) {
      _stamp++;
      notifyListeners();
      _scheduleSave();
    }
  }

  /// Invitations reçues et pas encore acceptées. Une passerelle (Messenger, WhatsApp…) qui crée une
  /// nouvelle conversation invite le compte : si son acceptation automatique côté serveur échoue, la
  /// conversation n'apparaîtrait jamais. L'appli accepte donc elle-même (serveur privé : seules les
  /// passerelles et les proches du serveur peuvent inviter).
  final Set<String> _invites = {};
  final Map<String, int> _inviteTries = {};

  Future<void> acceptInvites({bool force = false}) async {
    if (_invites.isEmpty || api == null) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    for (final id in _invites.toList()) {
      // un échec (serveur occupé…) : nouvel essai plus tard, de plus en plus espacé
      final tries = _inviteTries[id] ?? 0;
      final last = _inviteTries['$id#at'] ?? 0;
      if (!force && tries > 0 && now - last < 30000 * (1 << tries.clamp(0, 6))) continue;
      try {
        await api!.joinRoom(id);
        _invites.remove(id);
        _inviteTries.remove(id);
        _inviteTries.remove('$id#at');
        Diag.count('invitation_acceptee');
      } on MatrixException catch (e) {
        // invitation retirée, salon disparu : rien à faire
        if (e.status == 403 || e.status == 404) {
          _invites.remove(id);
          Diag.count('invitation_perimee');
        } else {
          _inviteTries[id] = tries + 1;
          _inviteTries['$id#at'] = now;
        }
      } catch (_) {
        _inviteTries[id] = tries + 1;
        _inviteTries['$id#at'] = now;
      }
    }
  }

  bool _pushRulesDone = false;

  /// Tout message de tout réseau notifie, quel que soit son type (règles kPushRules, posées une fois par session).
  Future<void> _ensurePushRules() async {
    if (_pushRulesDone || api == null) return;
    _pushRulesDone = true;
    try {
      // de la moins prioritaire à la plus prioritaire : chacune est placée avant la précédente
      String? before;
      for (final (id, rule) in kPushRules.reversed) {
        await api!.setPushRule('override', id, rule, before: before);
        before = id;
      }
      // Messages ordinaires (groupes, et conversations passées par une passerelle, qui comptent 3 membres) :
      // par défaut le serveur les envoie SANS son, donc en priorité « basse » vers Firebase, qu'Android retient
      // pendant la veille profonde (notifications en retard ou jamais vues). Avec le son : priorité haute.
      for (final id in kHighPriorityDefaults) {
        try {
          await api!.setPushRuleActions('underride', id, _notifyAction);
        } catch (_) {}
      }
      if (settings.notifyReactions) {
        await api!.setPushRule('override', kReactionRule.$1, kReactionRule.$2);
      } else {
        try {
          await api!.deletePushRule('override', kReactionRule.$1);
        } catch (_) {}
      }
      // ancienne règle (2.9.64), remplacée par fr.louis.notices
      try {
        await api!.deletePushRule('override', 'fr.louis.mms');
      } catch (_) {}
    } catch (_) {
      _pushRulesDone = false; // réessayé à la prochaine synchro
    }
  }

  Future<void> _afterSync() async {
    unawaited(_repairPlaceholders());
    unawaited(_checkAppRooms());
    unawaited(_ensurePushRules());
    try {
      await acceptInvites();
    } catch (_) {}
    await _fetchLists();
    if (_dirtyAccount.isNotEmpty) {
      try {
        await _retryAccountWrites();
      } catch (_) {}
    }
    try {
      await _syncMutedRooms();
    } catch (_) {}
    if (pendingReceipts.isNotEmpty) {
      try {
        await _retryReceipts();
      } catch (_) {}
    }
    for (final h in afterSyncHooks) {
      try {
        await h();
      } catch (_) {}
    }
    if (_sendingDue) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    // le serveur envoie à l'heure (même téléphone éteint) ; l'appli ne prend le relais qu'après 1 minute
    final due = outbox.items.where((x) => x.at != null && x.at! <= now - 60000).toList();
    if (due.isEmpty) return;
    _sendingDue = true;
    try {
      // on retire d'abord de la liste partagée : un seul appareil (téléphone ou PC) envoie
      outbox.items.removeWhere((x) => due.any((d) => d.id == x.id));
      await _saveOutbox();
      for (final d in due) {
        // même numéro de transaction que le service de fond : jamais envoyé deux fois par ce téléphone
        final room = rooms[d.roomId] ?? RoomInfo(d.roomId);
        await sendText(room, d.text, replyTo: d.replyTo, txnId: 'sched-${d.id}');
      }
    } catch (_) {
    } finally {
      _sendingDue = false;
    }
  }
}

/// Message affiché mais pas encore parti : « Annuler » est possible jusqu'à [due].
class HeldMsg {
  final RoomInfo room;
  final Msg msg;
  final Map<String, String> mentions;
  final DateTime due;
  Timer? timer;
  HeldMsg({required this.room, required this.msg, required this.mentions, required this.due});
}
