part of 'cloud_store.dart';

/// Listes partagées avec les autres personnes qui ont l'appli (comptes du même serveur).
///
/// Comment c'est rangé : chaque liste partagée a son propre salon Matrix, jamais montré dans les
/// conversations. Le titre et l'icône y sont une fiche (fr.louis.messagerie.list.meta) et CHAQUE article
/// a sa propre fiche (fr.louis.messagerie.list.item, clé = identifiant de l'article). Deux personnes qui
/// cochent en même temps deux articles différents ne s'écrasent donc jamais. Le serveur garde chaque
/// changement avec son auteur et son heure : c'est l'historique « qui a ajouté, coché, modifié, supprimé ».
///
/// Module à part : une liste partagée injoignable ne gêne ni les listes privées, ni la messagerie ;
/// la dernière version connue reste lisible hors connexion.
const _metaType = 'fr.louis.messagerie.list.meta';
const _entryType = 'fr.louis.messagerie.list.item';
const _orderType = 'fr.louis.messagerie.listorder';
/// Écart entre deux articles (place) : on peut en glisser un entre deux sans tout renuméroter.
const _gap = 1000;

/// Une ligne de l'historique d'une liste partagée.
class ListChange {
  final String who; // compte
  final int ts;
  final String kind; // add, remove, check, uncheck, edit, move, title, emoji, create, invite, join, leave, kick
  final String text; // phrase prête à afficher (« Marie a coché « Lait » »)
  const ListChange(this.who, this.ts, this.kind, this.text);
}

/// Liste construite à partir des fiches de son salon.
CloudList buildSharedList(String id, List state, {String? me}) => _SharedLists.buildShared(id, state, me: me);

/// Phrase d'historique d'un évènement (null = rien à montrer).
ListChange? describeListChange(CloudList l, Map e, {String? me, required String Function(String?) nameOf}) =>
    _SharedLists.describeChange(l, e, me: me, nameOf: nameOf);

/// Phrase courte d'un avis : « a coché « Lait » et ajouté « Beurre » (+2) ».
String listNoticeText(List<String> phrases) => _SharedLists.noticeText(phrases);

mixin _SharedLists on ChangeNotifier {
  final Map<String, CloudList> shared = {};
  final Map<String, Timer> _entryTimers = {}; // 'salon|article' -> envoi prévu
  final Set<String> _entryInFlight = {};
  final Map<String, int> _sharedOrder = {}; // ordre des listes partagées (à moi, entre mes appareils)
  bool _hooked = false;
  /// Avis aux autres (« a coché « Lait » ») en attente, par liste : article -> (genre, phrase).
  final Map<String, Map<String, (String, String)>> _notes = {};
  final Map<String, Timer> _noteTimers = {};
  /// Avis reçus des autres (notification) : salon, titre, « Marie a coché « Lait » ».
  final List<void Function(String room, String title, String text)> noticeListeners = [];
  /// Liste ouverte à l'écran (pas de notification pour elle).
  String? openList;
  final Map<String, String> _lastNotice = {}; // salon -> dernier avis reçu (accusé de lecture)
  Timer? _cacheTimer, _roomsTimer;

  // fournis par CloudStore
  String? get error;
  set error(String? v);
  Map<String, CloudList> get lists;
  Future<String> _room();

  String? get _me => store.myUserId;

  /// Branche la synchro de la messagerie : une liste partagée se met à jour toute seule, en direct.
  void _hookShared() {
    if (_hooked) return;
    _hooked = true;
    store.onSharedListSync = _onSync;
    store.onSharedListLeft = (id) {
      shared.remove(id);
      _scheduleCache();
      _scheduleRoomsSave();
      notifyListeners();
    };
  }

  // ---------- Lecture ----------

  /// Recharge toutes les listes partagées (chacune à part : une qui échoue ne bloque pas les autres).
  Future<void> refreshShared() async {
    _hookShared();
    final api = store.api;
    if (api == null) return;
    try {
      final saved = await api.getAccountData(AppStore.sharedListsType);
      for (final id in (saved?['rooms'] is List ? saved!['rooms'] as List : const []).whereType<String>()) {
        store.sharedListRooms.add(id);
      }
    } catch (_) {}
    try {
      final o = await api.getAccountData(_orderType);
      if (o?['rooms'] is Map) {
        (o!['rooms'] as Map).forEach((k, v) {
          if (k is String && v is num) _sharedOrder[k] = v.toInt();
        });
      }
    } catch (_) {}
    final ids = {...store.sharedListRooms, ...shared.keys};
    await Future.wait(ids.map(_loadShared));
    notifyListeners();
  }

  Future<void> _loadShared(String id) async {
    try {
      final state = await store.api!.roomState(id);
      // je ne suis plus dans la liste (retiré, ou partie) : elle disparaît
      final mine = state.firstWhere((e) => e['type'] == 'm.room.member' && e['state_key'] == _me, orElse: () => const {});
      if (mine['content'] is Map && (mine['content'] as Map)['membership'] != 'join') {
        _forget(id);
        return;
      }
      final old = shared[id];
      final l = buildShared(id, state, me: _me);
      // un article modifié ici et pas encore parti n'est pas écrasé par l'ancienne version du serveur
      if (old != null) {
        for (final e in old.items) {
          if (_isPending(id, e.id)) {
            l.items.removeWhere((x) => x.id == e.id);
            l.items.add(e);
          }
        }
        _sortEntries(l);
      }
      l.pos = _sharedOrder[id];
      shared[id] = l;
      _sharedState[id] = [for (final e in state) if (_kept(e)) e];
      _scheduleCache();
    } on MatrixException catch (e) {
      if (e.status == 403 || e.status == 404) _forget(id);
    } catch (_) {
      // hors connexion : la dernière version connue reste affichée
    }
  }

  void _forget(String id) {
    shared.remove(id);
    _sharedState.remove(id);
    store.sharedListRooms.remove(id);
    _scheduleRoomsSave();
    _scheduleCache();
  }

  static bool _kept(Map e) => e['type'] == _metaType || e['type'] == _entryType || e['type'] == 'm.room.member' || e['type'] == 'm.room.create';

  /// Liste construite à partir des fiches du salon.
  static CloudList buildShared(String id, List state, {String? me}) {
    final l = CloudList(id: id, title: 'Liste');
    l.room = id;
    for (final e in state) {
      if (e is Map) _applyEvent(l, e, me: me);
    }
    _sortEntries(l);
    return l;
  }

  static void _sortEntries(CloudList l) => l.items.sort((a, b) => a.o.compareTo(b.o));

  static String _localName(String uid) {
    final local = uid.split(':').first.replaceFirst('@', '');
    return local.isEmpty ? uid : local[0].toUpperCase() + local.substring(1);
  }

  static void _applyEvent(CloudList l, Map e, {String? me, Set<String> skip = const {}}) {
    final type = e['type'];
    final c = e['content'] is Map ? e['content'] as Map : const {};
    final key = e['state_key'];
    final sender = e['sender'] is String ? e['sender'] as String : null;
    final ts = e['origin_server_ts'] is num ? (e['origin_server_ts'] as num).toInt() : 0;
    if (key is! String) return;
    if (type == 'm.room.create') {
      l.creator = sender ?? (c['creator'] is String ? c['creator'] as String : null);
      if (ts > 0) l.updated = ts;
    } else if (type == _metaType) {
      if (c['title'] is String) l.title = c['title'] as String;
      l.emoji = c['emoji'] is String ? c['emoji'] as String : '';
      l.photo = c['photo'] is String ? c['photo'] as String : null;
    } else if (type == 'm.room.member') {
      final m = c['membership'];
      final name = c['displayname'] is String && (c['displayname'] as String).trim().isNotEmpty
          ? (c['displayname'] as String).trim()
          : l.members[key] ?? l.invited[key] ?? _localName(key);
      l.members.remove(key);
      l.invited.remove(key);
      if (m == 'join') l.members[key] = name;
      if (m == 'invite') l.invited[key] = name;
    } else if (type == _entryType) {
      if (skip.contains(key)) return;
      if (sender != null && sender != me && ts > l.lastOther) l.lastOther = ts;
      l.items.removeWhere((x) => x.id == key);
      if (c.isEmpty || c['t'] is! String) return; // supprimé
      final x = ListEntry(c['t'] as String, c['d'] == true, key, c['o'] is num ? (c['o'] as num).toDouble() : 0);
      x.by = c['by'] is String ? c['by'] as String : null;
      x.dby = x.done && c['dby'] is String ? c['dby'] as String : null;
      x.dat = x.done && c['dat'] is num ? (c['dat'] as num).toInt() : null;
      x.eby = c['eby'] is String ? c['eby'] as String : null;
      x.eat = c['eat'] is num ? (c['eat'] as num).toInt() : null;
      l.items.add(x);
    }
  }

  /// Nouveautés reçues par la synchro de la messagerie.
  void _onSync(String id, Map d, bool isNew) {
    if (isNew) _scheduleRoomsSave();
    final l = shared[id];
    final limited = d['timeline']?['limited'] == true;
    if (l == null || limited) {
      unawaited(_loadShared(id).then((_) => notifyListeners()));
      return;
    }
    for (final e in (d['timeline']?['events'] is List ? d['timeline']['events'] as List : const [])) {
      if (e is! Map || e['type'] != AppStore.listNoticeType || e['content'] is! Map) continue;
      if (e['event_id'] is String) _lastNotice[id] = e['event_id'] as String;
      final sender = e['sender'];
      if (sender is! String || sender == _me) continue;
      final c = e['content'] as Map;
      final says = c['says'] is String ? (c['says'] as String).trim() : '';
      if (says.isEmpty) continue;
      if (openList == id) {
        unawaited(markNoticesRead(l));
        continue;
      }
      final text = '${nameIn(l, sender)} $says';
      for (final f in noticeListeners) {
        try {
          f(id, l.title, text);
        } catch (_) {}
      }
    }
    var changed = false;
    final pending = {for (final e in l.items) if (_isPending(id, e.id)) e.id};
    for (final part in [d['state']?['events'], d['timeline']?['events']]) {
      if (part is! List) continue;
      for (final e in part) {
        if (e is Map && e['state_key'] is String && _kept(e)) {
          _applyEvent(l, e, me: _me, skip: pending);
          final st = _sharedState.putIfAbsent(id, () => []);
          st.removeWhere((x) => x['type'] == e['type'] && x['state_key'] == e['state_key']);
          st.add(e);
          changed = true;
        }
      }
    }
    if (changed) {
      if (!l.members.containsKey(_me) && _me != null && l.members.isNotEmpty) {
        _forget(id);
      } else {
        _sortEntries(l);
        _scheduleCache();
      }
      notifyListeners();
    }
  }

  // ---------- Copie hors connexion ----------

  final Map<String, List> _sharedState = {};

  Future<void> _loadSharedCache() async {
    try {
      final p = await SharedPreferences.getInstance();
      final raw = p.getString('sharedListsCache');
      if (raw == null) return;
      final j = jsonDecode(raw);
      if (j is! Map || j['owner'] != store.myUserId || j['rooms'] is! Map) return;
      (j['rooms'] as Map).forEach((id, st) {
        if (id is String && st is List) {
          _sharedState[id] = st;
          shared[id] = buildShared(id, st, me: _me);
          store.sharedListRooms.add(id);
        }
      });
      final o = j['order'];
      if (o is Map) {
        o.forEach((k, v) {
          if (k is String && v is num) _sharedOrder[k] = v.toInt();
        });
        for (final l in shared.values) {
          l.pos = _sharedOrder[l.id];
        }
      }
    } catch (_) {}
  }

  void _scheduleCache() {
    _cacheTimer?.cancel();
    _cacheTimer = Timer(const Duration(seconds: 2), () async {
      try {
        final p = await SharedPreferences.getInstance();
        await p.setString('sharedListsCache', jsonEncode({'owner': store.myUserId, 'rooms': _sharedState, 'order': _sharedOrder}));
      } catch (_) {}
    });
  }

  /// La liste de mes listes partagées est aussi gardée dans le compte (retrouvée sur un nouvel appareil).
  void _scheduleRoomsSave() {
    _roomsTimer?.cancel();
    _roomsTimer = Timer(const Duration(seconds: 2), () async {
      try {
        await store.api?.setAccountData(AppStore.sharedListsType, {'rooms': store.sharedListRooms.toList()});
      } catch (_) {}
    });
  }

  Future<void> _saveSharedOrder() async {
    for (final l in shared.values) {
      if (l.pos != null) _sharedOrder[l.id] = l.pos!;
    }
    _scheduleCache();
    try {
      await store.api?.setAccountData(_orderType, {'rooms': _sharedOrder});
    } catch (_) {}
  }

  // ---------- Pastille « modifiée par quelqu'un d'autre » ----------

  final Map<String, int> _seen = {};
  bool _seenLoaded = false;

  Future<void> _loadSeen() async {
    if (_seenLoaded) return;
    _seenLoaded = true;
    try {
      final p = await SharedPreferences.getInstance();
      final j = jsonDecode(p.getString('listSeen') ?? '{}');
      if (j is Map) {
        j.forEach((k, v) {
          if (k is String && v is num) _seen[k] = v.toInt();
        });
      }
      notifyListeners();
    } catch (_) {}
  }

  /// Quelqu'un d'autre a changé la liste depuis que je l'ai ouverte.
  bool hasNews(CloudList l) {
    if (!l.isShared || l.lastOther == 0) return false;
    unawaited(_loadSeen());
    final seen = _seen[l.id];
    return seen == null ? l.lastOther > l.updated : l.lastOther > seen;
  }

  Future<void> markSeen(CloudList l) async {
    if (!l.isShared) return;
    _seen[l.id] = DateTime.now().millisecondsSinceEpoch;
    notifyListeners();
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString('listSeen', jsonEncode(_seen));
    } catch (_) {}
  }

  // ---------- Écriture, article par article ----------

  bool _isPending(String room, String id) => _entryTimers.containsKey('$room|$id') || _entryInFlight.contains('$room|$id');

  Map<String, dynamic> _entryJson(ListEntry e) => {
        't': e.text,
        if (e.done) 'd': true,
        'o': e.o.round(), // nombre entier : le serveur refuse les nombres à virgule dans un évènement
        if (e.by != null) 'by': e.by,
        if (e.done && e.dby != null) 'dby': e.dby,
        if (e.done && e.dat != null) 'dat': e.dat,
        if (e.eby != null) 'eby': e.eby,
        if (e.eat != null) 'eat': e.eat,
      };

  /// Un article change : affiché tout de suite, envoyé un instant après (frappe au clavier = un seul envoi).
  void _putEntrySoon(CloudList l, ListEntry e, {Duration delay = const Duration(milliseconds: 600), int tries = 0}) {
    final room = l.room!;
    final key = '$room|${e.id}';
    _entryTimers[key]?.cancel();
    _entryTimers[key] = Timer(delay, () => _sendEntry(l, e, tries: tries));
  }

  Future<void> _sendEntry(CloudList l, ListEntry e, {int tries = 0, bool deleted = false}) async {
    final room = l.room!;
    final key = '$room|${e.id}';
    _entryTimers.remove(key);
    _entryInFlight.add(key);
    try {
      await store.api!.putState(room, _entryType, e.id, deleted ? {} : _entryJson(e));
      error = null;
    } catch (_) {
      error = 'Liste partagée pas encore enregistrée (connexion ?). Nouvel essai tout seul dans un instant.';
      notifyListeners();
      if (tries < 30) {
        _entryInFlight.remove(key);
        if (deleted) {
          _entryTimers[key] = Timer(const Duration(seconds: 15), () => _sendEntry(l, e, tries: tries + 1, deleted: true));
        } else {
          _putEntrySoon(l, e, delay: const Duration(seconds: 15), tries: tries + 1);
        }
        return;
      }
    }
    _entryInFlight.remove(key);
  }

  Future<void> _flushEntries() async {
    unawaited(_flushNotes());
    final keys = _entryTimers.keys.toList();
    for (final k in keys) {
      final t = _entryTimers[k];
      if (t == null) continue;
      t.cancel();
      _entryTimers.remove(k);
      final parts = k.split('|');
      final l = shared[parts.first];
      final e = l?.items.where((x) => x.id == parts.last).firstOrNull;
      if (l != null && e != null) await _sendEntry(l, e);
    }
  }

  void listChanged(CloudList l);

  // ---------- Avis aux autres personnes de la liste ----------

  /// Retient un changement à annoncer ; envoyé quelques secondes après le dernier (un seul avis pour
  /// plusieurs coches d'affilée). Cocher puis décocher le même article tout de suite = rien à annoncer.
  void _note(CloudList l, String key, String kind, String phrase) {
    final room = l.room!;
    final notes = _notes.putIfAbsent(room, () => {});
    final old = notes[key];
    const opposite = {'check': 'uncheck', 'uncheck': 'check'};
    if (old != null && opposite[old.$1] == kind) {
      notes.remove(key);
    } else if (old != null && old.$1 == 'add' && kind == 'remove') {
      notes.remove(key);
    } else if (old != null && old.$1 == 'add' && kind == 'edit') {
      notes[key] = ('add', phrase.replaceFirst('a modifié', 'a ajouté'));
    } else {
      notes[key] = (kind, phrase);
    }
    _noteTimers[room]?.cancel();
    _noteTimers[room] = Timer(const Duration(seconds: 8), () => _sendNotes(room));
  }

  /// Phrase courte de l'avis : « a coché « Lait » et ajouté « Beurre » (+2) ».
  static String noticeText(List<String> phrases) {
    if (phrases.isEmpty) return '';
    final shown = phrases.take(2).toList();
    final rest = phrases.length - shown.length;
    final joined = shown.length == 2 ? '${shown[0]} et ${shown[1].replaceFirst(RegExp(r'^a '), '')}' : shown[0];
    return rest > 0 ? '$joined (+$rest)' : joined;
  }

  Future<void> _sendNotes(String room) async {
    _noteTimers.remove(room)?.cancel();
    final notes = _notes.remove(room);
    final l = shared[room];
    if (notes == null || notes.isEmpty || l == null) return;
    // personne d'autre dans la liste : rien à annoncer
    if ({...l.members.keys, ...l.invited.keys}.every((u) => u == _me)) return;
    try {
      await store.api!.sendEvent(room, AppStore.listNoticeType, {
        'title': l.title,
        'says': noticeText([for (final n in notes.values) n.$2]),
        'n': notes.length,
      });
    } catch (_) {
      // pas d'avis cette fois : la liste, elle, est bien enregistrée
    }
  }

  Future<void> _flushNotes() async {
    for (final room in _noteTimers.keys.toList()) {
      await _sendNotes(room);
    }
  }

  /// Liste ouverte : ses avis sont lus (la notification disparaît partout).
  Future<void> markNoticesRead(CloudList l) async {
    final id = l.room == null ? null : _lastNotice[l.room];
    if (id == null) return;
    try {
      await store.api!.sendReadReceipt(l.room!, id);
    } catch (_) {}
  }

  /// Coche ou décoche (et retient qui l'a fait).
  void entryToggled(CloudList l, ListEntry e) {
    e.done = !e.done;
    if (!l.isShared) return listChanged(l);
    e.dby = e.done ? _me : null;
    e.dat = e.done ? DateTime.now().millisecondsSinceEpoch : null;
    _note(l, e.id, e.done ? 'check' : 'uncheck', '${e.done ? 'a coché' : 'a décoché'} « ${e.text} »');
    notifyListeners();
    _putEntrySoon(l, e, delay: const Duration(milliseconds: 300));
  }

  void entryEdited(CloudList l, ListEntry e, String text) {
    e.text = text;
    if (!l.isShared) return listChanged(l);
    e.eby = _me;
    e.eat = DateTime.now().millisecondsSinceEpoch;
    if (text.trim().isNotEmpty) _note(l, e.id, 'edit', 'a modifié « ${text.trim()} »');
    _putEntrySoon(l, e, delay: const Duration(milliseconds: 900));
  }

  void entriesAdded(CloudList l, Iterable<String> texts) {
    var o = l.items.isEmpty ? 0.0 : l.items.map((e) => e.o).reduce(max);
    final added = <ListEntry>[];
    for (final t in texts) {
      o += _gap;
      final e = ListEntry(t, false, null, o)..by = l.isShared ? _me : null;
      l.items.add(e);
      added.add(e);
    }
    if (!l.isShared) return listChanged(l);
    notifyListeners();
    for (final e in added) {
      _note(l, e.id, 'add', 'a ajouté « ${e.text} »');
      _putEntrySoon(l, e, delay: Duration.zero);
    }
  }

  void entriesRemoved(CloudList l, Iterable<ListEntry> gone) {
    final list = gone.toList();
    l.items.removeWhere(list.contains);
    if (!l.isShared) return listChanged(l);
    notifyListeners();
    for (final e in list) {
      _note(l, e.id, 'remove', 'a supprimé « ${e.text} »');
      _entryTimers.remove('${l.room}|${e.id}')?.cancel();
      unawaited(_sendEntry(l, e, deleted: true));
    }
  }

  void uncheckAll(CloudList l) {
    final changed = l.items.where((e) => e.done).toList();
    for (final e in changed) {
      e.done = false;
      e.dby = null;
      e.dat = null;
    }
    if (!l.isShared) return listChanged(l);
    notifyListeners();
    if (changed.isNotEmpty) _note(l, '*uncheck', 'uncheck-all', 'a tout décoché');
    for (final e in changed) {
      _putEntrySoon(l, e, delay: Duration.zero);
    }
  }

  /// Article glissé à une autre place parmi les « à faire » (seul l'article déplacé change).
  void entryMoved(CloudList l, List<ListEntry> todo, int from, int to) {
    final moved = todo.removeAt(from);
    todo.insert(to, moved);
    final done = l.items.where((e) => e.done).toList();
    if (!l.isShared) {
      l.items
        ..clear()
        ..addAll([...todo, ...done]);
      return listChanged(l);
    }
    final i = todo.indexOf(moved);
    final before = i > 0 ? todo[i - 1].o : null;
    final after = i < todo.length - 1 ? todo[i + 1].o : null;
    final changed = <ListEntry>[moved];
    if (before != null && after != null && after - before < 2) {
      // plus de place entre les deux voisins : les articles à faire sont renumérotés
      for (var k = 0; k < todo.length; k++) {
        final want = ((k + 1) * _gap).toDouble();
        if (todo[k].o != want) {
          todo[k].o = want;
          if (!changed.contains(todo[k])) changed.add(todo[k]);
        }
      }
    } else {
      moved.o = before == null && after == null
          ? 0
          : before == null
              ? after! - _gap
              : after == null
                  ? before + _gap
                  : ((before + after) / 2).roundToDouble();
    }
    _sortEntries(l);
    notifyListeners();
    for (final e in changed) {
      _putEntrySoon(l, e, delay: Duration.zero);
    }
  }

  /// Titre ou icône d'une liste partagée.
  void metaChanged(CloudList l) {
    _note(l, '*meta', 'meta', 'a renommé la liste en « ${l.title} »');
    notifyListeners();
    final room = l.room!;
    unawaited(() async {
      try {
        await store.api!.putState(room, _metaType, '', {'title': l.title, if (l.emoji.isNotEmpty) 'emoji': l.emoji, if (l.photo != null) 'photo': l.photo});
        unawaited(store.api!.setRoomName(room, l.title).catchError((_) {}));
      } catch (_) {
        error = 'Nom pas encore enregistré (connexion ?). Réessaie.';
        notifyListeners();
      }
    }());
  }

  // ---------- Partage ----------

  /// Rend une liste partagée : son propre salon, les personnes choisies invitées (elles la voient arriver
  /// toute seule dans leur onglet Listes). Une liste privée quitte alors mon Cloud (pas de doublon).
  Future<CloudList> shareList(CloudList l, List<String> people) async {
    if (l.isShared) {
      await invitePeople(l, people);
      return l;
    }
    final api = store.api!;
    final me = _me!;
    final now = DateTime.now().millisecondsSinceEpoch;
    final entries = <ListEntry>[];
    for (var i = 0; i < l.items.length; i++) {
      final src = l.items[i];
      entries.add(ListEntry(src.text, src.done, CloudStore.newId(), ((i + 1) * _gap).toDouble())
        ..by = me
        ..dby = src.done ? me : null
        ..dat = src.done ? now : null);
    }
    final id = await api.createRoom({
      'name': l.title,
      'topic': 'Liste partagée de l\'appli Messagerie',
      'preset': 'private_chat',
      'visibility': 'private',
      'invite': people,
      'creation_content': {'type': AppStore.sharedListRoomType},
      'power_level_content_override': {
        'invite': 0,
        'events': {
          _metaType: 0,
          _entryType: 0,
          'm.room.name': 0,
          'm.room.power_levels': 100,
          'm.room.history_visibility': 100,
          'm.room.encryption': 100,
          'm.room.tombstone': 100,
          'm.room.server_acl': 100,
          'm.room.avatar': 50,
          'm.room.topic': 50,
        },
      },
      'initial_state': [
        {'type': 'm.room.history_visibility', 'state_key': '', 'content': {'history_visibility': 'shared'}},
        {'type': _metaType, 'state_key': '', 'content': {'title': l.title, if (l.emoji.isNotEmpty) 'emoji': l.emoji, if (l.photo != null) 'photo': l.photo}},
        for (final e in entries) {'type': _entryType, 'state_key': e.id, 'content': _entryJson(e)},
      ],
    });
    final s = CloudList(id: id, title: l.title, emoji: l.emoji, items: entries, photo: l.photo);
    s.room = id;
    s.creator = me;
    s.members[me] = 'Moi';
    for (final p in people) {
      s.invited[p] = _localName(p);
    }
    s.pos = l.pos;
    if (s.pos != null) _sharedOrder[id] = s.pos!;
    shared[id] = s;
    store.sharedListRooms.add(id);
    _scheduleRoomsSave();
    // l'ancienne liste privée quitte mon Cloud (sa photo d'origine reste, la liste partagée la garde)
    lists.remove(l.id);
    notifyListeners();
    try {
      await api.putState(await _room(), _listType, l.id, {});
    } catch (_) {}
    unawaited(_loadShared(id).then((_) => notifyListeners()));
    return s;
  }

  Future<void> invitePeople(CloudList l, List<String> people) async {
    String? failed;
    for (final p in people) {
      try {
        await store.api!.inviteUser(l.room!, p);
        l.invited[p] = _localName(p);
      } catch (_) {
        failed ??= p;
      }
    }
    notifyListeners();
    unawaited(_loadShared(l.room!).then((_) => notifyListeners()));
    if (failed != null) throw StateError('invitation impossible');
  }

  /// Retire quelqu'un de la liste (seulement celui ou celle qui l'a créée).
  Future<void> removePerson(CloudList l, String userId) async {
    await store.api!.kickUser(l.room!, userId);
    l.members.remove(userId);
    l.invited.remove(userId);
    notifyListeners();
  }

  /// Je quitte la liste : elle disparaît chez moi, les autres la gardent.
  Future<void> leaveShared(CloudList l) async {
    await store.api!.leaveAndForget(l.room!);
    _forget(l.room!);
    notifyListeners();
  }

  bool canRemovePeople(CloudList l) => l.creator != null && l.creator == _me;

  String nameIn(CloudList l, String? uid) {
    if (uid == null) return '';
    if (uid == _me) return 'toi';
    return l.members[uid] ?? l.invited[uid] ?? _localName(uid);
  }

  /// Les personnes qui ont l'appli sur ce serveur (pour partager) : comptes de la maison seulement,
  /// jamais les contacts WhatsApp, Messenger… (ils n'ont pas l'appli).
  Future<List<(String, String)>> appPeople({String search = ''}) async {
    final me = _me;
    if (me == null) return const [];
    final domain = me.split(':').skip(1).join(':');
    final found = <String, String>{};
    bool person(String uid) {
      if (uid == me || !uid.startsWith('@') || uid.split(':').skip(1).join(':') != domain) return false;
      final local = uid.split(':').first.substring(1);
      return !RegExp(r'^(whatsapp|gmessages|meta|facebook|instagram|signal|telegram|discord|slack|twitter|bluesky|linkedin|snapchat|tiktok)(_|bot$)')
              .hasMatch(local) &&
          !local.endsWith('bot') &&
          !local.startsWith('_') &&
          local != 'messagerie'; // compte qui annonce les nouvelles versions, pas une personne
    }

    void add(String uid, String? name) {
      if (!person(uid)) return;
      final n = (name ?? '').trim();
      if (n.isNotEmpty || !found.containsKey(uid)) found[uid] = n.isNotEmpty ? n : (found[uid] ?? _localName(uid));
    }

    // 1) conversations de l'appli avec d'autres comptes du serveur
    for (final r in store.rooms.values) {
      if (store.networkOf(r) != Network.matrix) continue;
      for (final u in {...r.heroes, ...r.knownMembers, ...r.displayNames.keys}) {
        add(u, r.displayNames[u]);
      }
    }
    // 2) personnes déjà dans mes listes partagées
    for (final l in shared.values) {
      l.members.forEach(add);
      l.invited.forEach(add);
    }
    // 3) tous les comptes (administrateur) ; 4) annuaire du serveur
    try {
      if (await store.api!.isAdmin()) {
        for (final u in await store.api!.listUsers()) {
          if (u['name'] is String) add(u['name'] as String, u['displayname'] as String?);
        }
      }
    } catch (_) {}
    try {
      for (final u in await store.api!.searchUsers(search.isEmpty ? domain.split('.').first : search)) {
        if (u['user_id'] is String) add(u['user_id'] as String, u['display_name'] as String?);
      }
    } catch (_) {}
    final out = found.entries.map((e) => (e.key, e.value)).toList()
      ..sort((a, b) => a.$2.toLowerCase().compareTo(b.$2.toLowerCase()));
    return out;
  }

  /// Identifiant tapé à la main (« marie » ou « @marie:serveur ») : vérifié sur le serveur.
  Future<(String, String)?> findPerson(String typed) async {
    final me = _me;
    if (me == null) return null;
    var t = typed.trim().toLowerCase();
    if (t.isEmpty) return null;
    if (!t.startsWith('@')) t = '@$t';
    if (!t.contains(':')) t = '$t:${me.split(':').skip(1).join(':')}';
    if (t == me) return null;
    try {
      final p = await store.api!.profile(t);
      final n = p['displayname'];
      return (t, n is String && n.trim().isNotEmpty ? n.trim() : _localName(t));
    } catch (_) {
      return null;
    }
  }

  // ---------- Historique ----------

  /// Historique d'une liste partagée, du plus récent au plus ancien, par pages.
  Future<(List<ListChange>, String?)> history(CloudList l, {String? from}) async {
    final r = await store.api!.messages(l.room!, from: from, limit: 60);
    final out = <ListChange>[];
    for (final e in (r['chunk'] is List ? r['chunk'] as List : const [])) {
      if (e is! Map) continue;
      final c = describeChange(l, e, me: _me, nameOf: (u) => nameIn(l, u));
      if (c != null) out.add(c);
    }
    final end = r['end'];
    final more = (r['chunk'] is List && (r['chunk'] as List).isNotEmpty && end is String) ? end : null;
    return (out, more);
  }

  /// Phrase d'historique d'un évènement (null = rien à montrer).
  static ListChange? describeChange(CloudList l, Map e, {String? me, required String Function(String?) nameOf}) {
    final type = e['type'];
    final sender = e['sender'] is String ? e['sender'] as String : null;
    if (sender == null) return null;
    final ts = e['origin_server_ts'] is num ? (e['origin_server_ts'] as num).toInt() : 0;
    final c = e['content'] is Map ? e['content'] as Map : const {};
    final unsigned = e['unsigned'] is Map ? e['unsigned'] as Map : const {};
    final prevRaw = unsigned['prev_content'] ?? e['prev_content'];
    final prev = prevRaw is Map ? prevRaw : const {};
    final mine = sender == me;
    final who = mine ? 'Tu' : nameOf(sender);
    final a = mine ? 'as' : 'a';
    String q(Object? t) => '« ${t ?? ''} »';
    ListChange ch(String kind, String text) => ListChange(sender, ts, kind, text);
    if (type == _entryType) {
      if (c.isEmpty) return prev.isEmpty ? null : ch('remove', '$who $a supprimé ${q(prev['t'])}');
      if (prev.isEmpty) return ch('add', '$who $a ajouté ${q(c['t'])}');
      if ((c['d'] == true) != (prev['d'] == true)) {
        return ch(c['d'] == true ? 'check' : 'uncheck', '$who $a ${c['d'] == true ? 'coché' : 'décoché'} ${q(c['t'])}');
      }
      if (c['t'] != prev['t']) return ch('edit', '$who $a modifié ${q(prev['t'])} en ${q(c['t'])}');
      if (c['o'] != prev['o']) return ch('move', '$who $a déplacé ${q(c['t'])}');
      return null;
    }
    if (type == _metaType) {
      if (prev.isEmpty) return ch('create', '$who $a créé la liste ${q(c['title'])}');
      if (c['title'] != prev['title']) return ch('title', '$who $a renommé la liste en ${q(c['title'])}');
      if (c['emoji'] != prev['emoji']) return ch('emoji', '$who $a changé l\'icône de la liste');
      return null;
    }
    if (type == 'm.room.member') {
      final target = e['state_key'] is String ? e['state_key'] as String : null;
      final m = c['membership'];
      final pm = prev['membership'];
      final tn = target == me ? 'toi' : (c['displayname'] is String ? c['displayname'] as String : nameOf(target));
      if (m == 'invite') return ch('invite', '$who $a invité $tn');
      if (m == 'join' && pm != 'join') return ch('join', '$who ${mine ? 'as' : 'a'} rejoint la liste');
      if (m == 'leave' && pm == 'join' && target == sender) return ch('leave', '$who $a quitté la liste');
      if (m == 'leave' && target != sender) return ch('kick', '$who $a retiré $tn de la liste');
      return null;
    }
    return null;
  }
}
