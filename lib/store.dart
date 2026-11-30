import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'matrix_api.dart';

const String kDefaultHomeserver = 'https://mon-serveur.exemple';
const String kContactsDataType = 'fr.louis.messagerie.contacts';

enum Network { whatsapp, messenger, instagram, sms, matrix }

extension NetworkInfo on Network {
  String get label => switch (this) {
        Network.whatsapp => 'WhatsApp',
        Network.messenger => 'Messenger',
        Network.instagram => 'Instagram',
        Network.sms => 'SMS',
        Network.matrix => 'Matrix',
      };
  Color get color => switch (this) {
        Network.whatsapp => const Color(0xFF25D366),
        Network.messenger => const Color(0xFF0A7CFF),
        Network.instagram => const Color(0xFFC13584),
        Network.sms => const Color(0xFF8E8E93),
        Network.matrix => const Color(0xFF6B4FBB),
      };
  IconData get icon => switch (this) {
        Network.whatsapp => Icons.phone_in_talk_rounded,
        Network.messenger => Icons.bolt_rounded,
        Network.instagram => Icons.camera_alt_rounded,
        Network.sms => Icons.sms_rounded,
        Network.matrix => Icons.forum_rounded,
      };
}

class Msg {
  String eventId;
  final String roomId;
  final String sender;
  final int ts;
  String body;
  final String msgtype;
  final String? mxc;
  final bool mine;
  bool pending;
  bool failed;
  bool deleted = false;
  bool edited = false;
  final String? txnId;
  Msg({
    required this.eventId,
    required this.roomId,
    required this.sender,
    required this.ts,
    required this.body,
    required this.msgtype,
    this.mxc,
    required this.mine,
    this.pending = false,
    this.failed = false,
    this.txnId,
  });
}

class RoomInfo {
  final String id;
  String? explicitName;
  String? canonicalAlias;
  String? avatarMxc;
  List<String> heroes = [];
  int joinedCount = 0;
  final Map<String, String> displayNames = {};
  final Set<String> knownMembers = {};
  String? bridgeProtocol;
  int unread = 0;
  List<Msg> timeline = [];
  String? prevBatch;
  bool hasMoreHistory = true;
  bool loadingHistory = false;
  RoomInfo(this.id);

  int get lastTs => timeline.isEmpty ? 0 : timeline.last.ts;
}

/// Une personne (ou un groupe) qui peut regrouper plusieurs salons (un par réseau).
class Contact {
  final String key;
  String name;
  final List<RoomInfo> rooms = [];
  Contact(this.key, this.name);

  int get lastTs => rooms.fold(0, (m, r) => r.lastTs > m ? r.lastTs : m);
  int get unread => rooms.fold(0, (s, r) => s + r.unread);
  Msg? get lastMsg {
    Msg? best;
    for (final r in rooms) {
      if (r.timeline.isNotEmpty && (best == null || r.timeline.last.ts > best.ts)) best = r.timeline.last;
    }
    return best;
  }
}

class AppStore extends ChangeNotifier {
  MatrixApi? api;
  bool restoring = true;
  bool initialSyncDone = false;
  String? syncError;
  String? _since;
  bool _running = false;
  final Map<String, RoomInfo> rooms = {};
  Map<String, String> links = {}; // roomId -> clé de contact
  Map<String, String> customNames = {}; // clé de contact -> nom choisi
  int _generation = 0;

  bool get loggedIn => api?.accessToken != null;
  String? get myUserId => api?.userId;

  // ---------- Session ----------

  Future<void> restore() async {
    final p = await SharedPreferences.getInstance();
    final token = p.getString('token');
    if (token != null) {
      api = MatrixApi(p.getString('hs') ?? kDefaultHomeserver,
          accessToken: token, userId: p.getString('userId'), deviceId: p.getString('deviceId'));
      _startSync();
    }
    restoring = false;
    notifyListeners();
  }

  Future<void> login(String homeserver, String user, String password) async {
    final a = MatrixApi(MatrixApi.normalizeHomeserver(homeserver));
    await a.login(user, password);
    api = a;
    final p = await SharedPreferences.getInstance();
    await p.setString('hs', a.homeserver);
    await p.setString('token', a.accessToken!);
    await p.setString('userId', a.userId!);
    if (a.deviceId != null) await p.setString('deviceId', a.deviceId!);
    _startSync();
    notifyListeners();
  }

  Future<void> logout() async {
    _running = false;
    _generation++;
    await api?.logout();
    final p = await SharedPreferences.getInstance();
    await p.remove('token');
    api = null;
    rooms.clear();
    links = {};
    customNames = {};
    _since = null;
    initialSyncDone = false;
    notifyListeners();
  }

  // ---------- Synchronisation ----------

  void _startSync() {
    _running = true;
    final gen = ++_generation;
    () async {
      var backoff = 2;
      while (_running && gen == _generation) {
        try {
          final res = await api!.sync(since: _since);
          if (gen != _generation) return;
          _processSync(res);
          _since = res['next_batch'] as String?;
          initialSyncDone = true;
          syncError = null;
          backoff = 2;
          notifyListeners();
        } on MatrixException catch (e) {
          if (e.errcode == 'M_UNKNOWN_TOKEN') {
            await logout();
            return;
          }
          syncError = e.toString();
          notifyListeners();
          await Future.delayed(Duration(seconds: backoff));
          backoff = (backoff * 2).clamp(2, 30);
        } catch (e) {
          syncError = 'Connexion au serveur impossible';
          notifyListeners();
          await Future.delayed(Duration(seconds: backoff));
          backoff = (backoff * 2).clamp(2, 30);
        }
      }
    }();
  }

  void _processSync(Map<String, dynamic> res) {
    for (final ev in _list(res['account_data']?['events'])) {
      if (ev['type'] == kContactsDataType) _applyContactsData(ev['content']);
    }
    final join = res['rooms']?['join'];
    if (join is Map) {
      join.forEach((id, data) {
        final room = rooms.putIfAbsent(id as String, () => RoomInfo(id));
        final summary = data['summary'];
        if (summary is Map) {
          if (summary['m.heroes'] is List) room.heroes = List<String>.from(summary['m.heroes']);
          if (summary['m.joined_member_count'] is int) room.joinedCount = summary['m.joined_member_count'];
        }
        for (final ev in _list(data['state']?['events'])) {
          _applyState(room, ev);
        }
        final timeline = data['timeline'];
        if (timeline is Map) {
          if (timeline['limited'] == true) {
            room.timeline = room.timeline.where((m) => m.pending).toList();
            room.prevBatch = timeline['prev_batch'];
            room.hasMoreHistory = true;
          } else if (room.prevBatch == null && room.timeline.isEmpty) {
            room.prevBatch = timeline['prev_batch'];
          }
          for (final ev in _list(timeline['events'])) {
            if (ev['state_key'] != null) _applyState(room, ev);
            _addTimelineEvent(room, ev, append: true);
          }
        }
        final un = data['unread_notifications'];
        if (un is Map && un['notification_count'] is int) room.unread = un['notification_count'];
      });
    }
    final leave = res['rooms']?['leave'];
    if (leave is Map) {
      for (final id in leave.keys) {
        rooms.remove(id);
      }
    }
  }

  List<Map<String, dynamic>> _list(dynamic v) =>
      v is List ? v.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList() : const [];

  void _applyContactsData(dynamic content) {
    if (content is! Map) return;
    links = Map<String, String>.from((content['links'] as Map?) ?? {});
    customNames = Map<String, String>.from((content['names'] as Map?) ?? {});
  }

  void _applyState(RoomInfo room, Map<String, dynamic> ev) {
    final type = ev['type'];
    final content = ev['content'];
    if (content is! Map) return;
    switch (type) {
      case 'm.room.name':
        final n = content['name'];
        room.explicitName = (n is String && n.trim().isNotEmpty) ? n : null;
      case 'm.room.canonical_alias':
        room.canonicalAlias = content['alias'] as String?;
      case 'm.room.avatar':
        room.avatarMxc = content['url'] as String?;
      case 'm.room.member':
        final uid = ev['state_key'] as String?;
        if (uid == null) return;
        room.knownMembers.add(uid);
        final dn = content['displayname'];
        if (dn is String && dn.isNotEmpty) room.displayNames[uid] = dn;
      case 'm.bridge':
      case 'uk.half-shot.bridge':
        final p = content['protocol'];
        if (p is Map && p['id'] is String) room.bridgeProtocol = p['id'];
    }
  }

  Msg? _parseMessage(RoomInfo room, Map<String, dynamic> ev) {
    final type = ev['type'];
    final content = ev['content'];
    if (content is! Map) return null;
    final sender = ev['sender'] as String? ?? '';
    final ts = ev['origin_server_ts'] as int? ?? 0;
    final mine = sender == myUserId;
    final txn = ev['unsigned'] is Map ? ev['unsigned']['transaction_id'] as String? : null;
    if (type == 'm.room.encrypted') {
      return Msg(
          eventId: ev['event_id'],
          roomId: room.id,
          sender: sender,
          ts: ts,
          body: '🔒 Message chiffré (pas encore lisible dans cette appli)',
          msgtype: 'm.notice',
          mine: mine,
          txnId: txn);
    }
    if (type == 'm.sticker') {
      return Msg(
          eventId: ev['event_id'],
          roomId: room.id,
          sender: sender,
          ts: ts,
          body: content['body']?.toString() ?? 'Autocollant',
          msgtype: 'm.image',
          mxc: content['url'] as String?,
          mine: mine,
          txnId: txn);
    }
    if (type != 'm.room.message') return null;
    final rel = content['m.relates_to'];
    if (rel is Map && rel['rel_type'] == 'm.replace') return null; // modification gérée à part
    final msgtype = content['msgtype']?.toString() ?? 'm.text';
    var body = content['body']?.toString() ?? '';
    if (rel is Map && rel['m.in_reply_to'] != null) body = _stripReplyFallback(body);
    switch (msgtype) {
      case 'm.image':
        if (body.isEmpty || body.contains('.')) body = '📷 Photo';
      case 'm.video':
        body = '🎬 Vidéo';
      case 'm.audio':
        body = '🎤 Message vocal';
      case 'm.file':
        body = '📎 ${body.isEmpty ? 'Fichier' : body}';
      case 'm.location':
        body = '📍 Position';
    }
    return Msg(
        eventId: ev['event_id'],
        roomId: room.id,
        sender: sender,
        ts: ts,
        body: body,
        msgtype: msgtype,
        mxc: msgtype == 'm.image' ? content['url'] as String? : null,
        mine: mine,
        txnId: txn);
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

  void _addTimelineEvent(RoomInfo room, Map<String, dynamic> ev, {required bool append}) {
    final type = ev['type'];
    final content = ev['content'];
    if (type == 'm.room.redaction') {
      final target = ev['redacts'] ?? (content is Map ? content['redacts'] : null);
      for (final m in room.timeline) {
        if (m.eventId == target) {
          m.deleted = true;
          m.body = 'Message supprimé';
        }
      }
      return;
    }
    if (type == 'm.room.message' && content is Map) {
      final rel = content['m.relates_to'];
      if (rel is Map && rel['rel_type'] == 'm.replace') {
        final nc = content['m.new_content'];
        for (final m in room.timeline) {
          if (m.eventId == rel['event_id'] && nc is Map && nc['body'] is String) {
            m.body = nc['body'];
            m.edited = true;
          }
        }
        return;
      }
    }
    if (ev['unsigned'] is Map && ev['unsigned']['redacted_because'] != null) return;
    final msg = _parseMessage(room, ev);
    if (msg == null) return;
    if (room.timeline.any((m) => m.eventId == msg.eventId)) return;
    if (append) {
      if (msg.txnId != null) {
        final i = room.timeline.indexWhere((m) => m.pending && m.txnId == msg.txnId);
        if (i >= 0) {
          room.timeline[i] = msg;
          return;
        }
      }
      room.timeline.add(msg);
    } else {
      room.timeline.insert(0, msg);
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
    }
    final ids = {...room.heroes, ...room.knownMembers};
    final local = ids.map((u) => u.split(':').first).toList();
    if (local.any((l) => l.startsWith('@whatsapp_'))) return Network.whatsapp;
    if (local.any((l) => l.startsWith('@gmessages_'))) return Network.sms;
    if (local.any((l) => l.startsWith('@instagram_'))) return Network.instagram;
    if (local.any((l) => l.startsWith('@meta_') || l.startsWith('@facebook_'))) return Network.messenger;
    // Salon de gestion d'une passerelle (seulement le bot) : on le cache.
    if (local.any(_isBot)) return null;
    return Network.matrix;
  }

  bool _isBot(String localpart) =>
      const ['@whatsappbot', '@gmessagesbot', '@metabot', '@instagrambot', '@facebookbot'].contains(localpart);

  List<String> _otherPeople(RoomInfo room) => room.heroes
      .where((u) => u != myUserId && !_isBot(u.split(':').first))
      .toList();

  bool isGroup(RoomInfo room) => _otherPeople(room).length > 1 || room.joinedCount > 3;

  String roomName(RoomInfo room) {
    var n = room.explicitName;
    if (n == null) {
      final others = _otherPeople(room);
      if (others.isNotEmpty) {
        n = others.map((u) => room.displayNames[u] ?? u.split(':').first.substring(1)).join(', ');
      }
    }
    n ??= room.canonicalAlias ?? 'Conversation';
    return cleanName(n);
  }

  static String cleanName(String n) =>
      n.replaceAll(RegExp(r'\s*\((WA|WhatsApp|SMS|Messenger|Facebook|Instagram)\)\s*$', caseSensitive: false), '').trim();

  String senderName(RoomInfo room, String userId) => cleanName(room.displayNames[userId] ?? userId.split(':').first.substring(1));

  static String _normalize(String s) {
    const from = 'àáâãäåçèéêëìíîïñòóôõöùúûüýÿœæ';
    const to = 'aaaaaaceeeeiiiinooooouuuuyyoa';
    final b = StringBuffer();
    for (final ch in s.toLowerCase().split('')) {
      final i = from.indexOf(ch);
      b.write(i >= 0 ? to[i] : ch);
    }
    return b.toString().replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();
  }

  static String? _phoneKey(String s) {
    final digits = s.replaceAll(RegExp(r'[\s.\-()]'), '');
    if (!RegExp(r'^\+?\d{8,15}$').hasMatch(digits)) return null;
    final d = digits.replaceAll('+', '');
    return 'tel:${d.substring(d.length - 9)}';
  }

  String autoKey(RoomInfo room) {
    if (isGroup(room)) return 'room:${room.id}';
    final name = roomName(room);
    final phone = _phoneKey(name);
    if (phone != null) return phone;
    final n = _normalize(name);
    return n.isEmpty ? 'room:${room.id}' : 'name:$n';
  }

  String contactKeyOf(RoomInfo room) => links[room.id] ?? autoKey(room);

  List<Contact> get contacts {
    final map = <String, Contact>{};
    for (final room in rooms.values) {
      if (networkOf(room) == null) continue;
      final key = contactKeyOf(room);
      final c = map.putIfAbsent(key, () => Contact(key, ''));
      c.rooms.add(room);
    }
    for (final c in map.values) {
      c.rooms.sort((a, b) => b.lastTs.compareTo(a.lastTs));
      c.name = customNames[c.key] ?? _bestName(c);
    }
    final list = map.values.toList()..sort((a, b) => b.lastTs.compareTo(a.lastTs));
    return list;
  }

  String _bestName(Contact c) {
    final names = c.rooms.map(roomName).toList();
    final nonPhone = names.where((n) => _phoneKey(n) == null).toList();
    if (nonPhone.isEmpty) return names.first;
    // Préférer l'orthographe avec accents (« Loïc » plutôt que « Loic »).
    return nonPhone.firstWhere((n) => n.runes.any((r) => r > 127), orElse: () => nonPhone.first);
  }

  Contact? contactByKey(String key) {
    for (final c in contacts) {
      if (c.key == key) return c;
    }
    return null;
  }

  Future<void> _saveContactsData() async {
    notifyListeners();
    await api!.setAccountData(kContactsDataType, {'links': links, 'names': customNames});
  }

  /// Ajoute le salon [roomId] à la conversation [contactKey].
  Future<void> linkRoom(String contactKey, String roomId) async {
    final c = contactByKey(contactKey);
    for (final r in c?.rooms ?? <RoomInfo>[]) {
      links[r.id] = contactKey;
    }
    links[roomId] = contactKey;
    await _saveContactsData();
  }

  /// Sépare un salon de sa conversation.
  Future<void> unlinkRoom(String roomId) async {
    links[roomId] = 'room:$roomId';
    await _saveContactsData();
  }

  /// Regroupe plusieurs contacts (et toutes leurs identités) en un seul contact nommé.
  /// Retourne la clé du contact obtenu.
  Future<String> mergeContacts(List<String> keys, String name) async {
    final selected = keys.map(contactByKey).whereType<Contact>().toList();
    if (selected.isEmpty) return keys.first;
    // On garde la clé d'un contact déjà créé à la main s'il y en a un, sinon on en crée une.
    final key = selected.map((c) => c.key).firstWhere((k) => k.startsWith('contact:'),
        orElse: () => 'contact:${DateTime.now().millisecondsSinceEpoch}');
    for (final c in selected) {
      for (final r in c.rooms) {
        links[r.id] = key;
      }
      if (c.key != key) customNames.remove(c.key);
    }
    if (name.trim().isNotEmpty) {
      customNames[key] = name.trim();
    } else {
      customNames.remove(key);
    }
    await _saveContactsData();
    return key;
  }

  Future<void> renameContact(String contactKey, String name) async {
    if (name.trim().isEmpty) {
      customNames.remove(contactKey);
    } else {
      customNames[contactKey] = name.trim();
    }
    await _saveContactsData();
  }

  // ---------- Messages ----------

  List<Msg> mergedTimeline(Contact c) {
    final all = <Msg>[for (final r in c.rooms) ...r.timeline];
    all.sort((a, b) => a.ts.compareTo(b.ts));
    return all;
  }

  Future<void> loadHistory(Contact c) async {
    final futures = <Future>[];
    for (final room in c.rooms) {
      if (!room.hasMoreHistory || room.loadingHistory) continue;
      futures.add(_loadRoomHistory(room));
    }
    await Future.wait(futures);
    notifyListeners();
  }

  Future<void> _loadRoomHistory(RoomInfo room) async {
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
      room.prevBatch = res['end'] as String?;
      if (chunk.isEmpty || room.prevBatch == null) room.hasMoreHistory = false;
    } catch (_) {
    } finally {
      room.loadingHistory = false;
    }
  }

  Future<void> send(RoomInfo room, String text) async {
    final txn = MatrixApi.txnId();
    final local = Msg(
        eventId: 'local-$txn',
        roomId: room.id,
        sender: myUserId ?? '',
        ts: DateTime.now().millisecondsSinceEpoch,
        body: text,
        msgtype: 'm.text',
        mine: true,
        pending: true,
        txnId: txn);
    room.timeline.add(local);
    notifyListeners();
    try {
      final id = await api!.sendText(room.id, text, txnId: txn);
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

  Future<void> retry(Msg m) async {
    final room = rooms[m.roomId];
    if (room == null) return;
    room.timeline.remove(m);
    await send(room, m.body);
  }

  void markRead(Contact c) {
    for (final r in c.rooms) {
      final last = r.timeline.where((m) => !m.pending && !m.eventId.startsWith('local-')).lastOrNull;
      if (r.unread > 0 && last != null) {
        r.unread = 0;
        api?.sendReadReceipt(r.id, last.eventId);
      }
    }
  }
}
