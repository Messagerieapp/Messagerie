import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/app.dart';
import '../../core/diag.dart';
import '../../core/matrix_api.dart';

/// Le message tel que [c] le recevra. Pas de prénom connu (numéro, groupe) : le mot disparaît proprement.
String personalize(String text, Contact c, {AppStore? via}) {
  if (!text.contains(kFirstName)) return text.trim();
  final s = via ?? store;
  final name = c.name.trim();
  final known = name.isNotEmpty && !AppStore.looksLikePhone(name) && !c.rooms.any(s.isGroup);
  return (known
          ? text.replaceAll(kFirstName, name.split(RegExp(r'\s+')).first)
          : text.replaceAll(RegExp('[ \u00a0]?${RegExp.escape(kFirstName)}'), ''))
      .trim();
}

/// Une personne d'un groupe, retrouvée parmi les contacts d'aujourd'hui.
class Recipient {
  final SendMember member;
  final Contact contact;
  final RoomInfo room; // là où partira le message
  const Recipient(this.member, this.contact, this.room);
}

/// Les membres à qui on peut écrire : une seule fois chacun, même si deux contacts ont été regroupés depuis.
/// Une conversation disparue, bloquée ou à la corbeille n'y est pas.
List<Recipient> recipientsOf(SendGroup g, {AppStore? via}) {
  final s = via ?? store;
  final byRoom = {
    for (final c in s.contacts(focus: false))
      for (final r in c.rooms) r.id: c
  };
  final seen = <String>{};
  final out = <Recipient>[];
  for (final m in g.members) {
    final c = byRoom[m.roomId];
    if (c == null || !seen.add(c.key)) continue;
    final room = (m.fixed ? c.rooms.where((r) => r.id == m.roomId).firstOrNull : null) ?? s.sendRoomOf(c);
    if (room != null) out.add(Recipient(m, c, room));
  }
  return out;
}

enum SendState { waiting, sent, failed }

class BroadcastItem {
  final String roomId;
  final String name;
  final String text;
  final String txn; // le même à chaque essai : le serveur ne l'envoie jamais deux fois
  SendState state;
  BroadcastItem(this.roomId, this.name, this.text, this.txn, [this.state = SendState.waiting]);

  Map<String, dynamic> toJson() => {'r': roomId, 'n': name, 't': text, 'x': txn, 's': state.name};
  static BroadcastItem fromJson(Map j) => BroadcastItem('${j['r']}', '${j['n']}', '${j['t']}', '${j['x']}',
      SendState.values.asNameMap()[j['s']] ?? SendState.failed);
}

/// Envoi en cours (ou dernier envoi) d'un groupe.
class BroadcastRun {
  final String groupId;
  final int at;
  final List<BroadcastItem> items;
  BroadcastRun(this.groupId, this.at, this.items);

  int count(SendState s) => items.where((i) => i.state == s).length;
  bool get busy => items.any((i) => i.state == SendState.waiting);

  Map<String, dynamic> toJson() => {'g': groupId, 'at': at, 'i': [for (final i in items) i.toJson()]};
  static BroadcastRun fromJson(Map j) => BroadcastRun('${j['g']}', (j['at'] as num).toInt(), [
        for (final i in j['i'] as List) BroadcastItem.fromJson(i as Map),
      ]);
}

/// Envoie un message à chacun, l'un après l'autre. Un échec n'arrête pas les suivants. La liste est gardée
/// sur l'appareil : appli fermée au milieu, l'envoi reprend à la réouverture là où il en était.
class Broadcaster extends ChangeNotifier {
  Broadcaster({AppStore? via, this.gap}) : _via = via;
  static final instance = Broadcaster();
  static const _key = 'envoiGroupe';

  /// Repris tout seul si l'appli a été fermée depuis moins longtemps que ça ; sinon « Réessayer » (un
  /// « Bonne année » ne part pas deux jours plus tard sans prévenir).
  static const resumeWithin = Duration(minutes: 30);

  final AppStore? _via;
  AppStore get _s => _via ?? store;

  /// Pause entre deux envois (tests) ; sinon 1 à 2 s, pour ne pas ressembler à un robot aux yeux des réseaux.
  final Duration? gap;
  final _runs = <String, BroadcastRun>{};
  bool _working = false;
  String? _user; // compte dont les envois ont été relus

  BroadcastRun? runOf(String groupId) => _runs[groupId];

  Future<void> start(String groupId, List<(RoomInfo, String, String)> messages) async {
    if (_runs[groupId]?.busy ?? false) return; // double appui
    _runs[groupId] = BroadcastRun(groupId, DateTime.now().millisecondsSinceEpoch,
        [for (final (room, name, text) in messages) BroadcastItem(room.id, name, text, MatrixApi.txnId())]);
    notifyListeners();
    await _save(); // avant le premier envoi : rien n'est oublié si l'appli est tuée
    await _work();
  }

  Future<void> retry(String groupId) async {
    final run = _runs[groupId];
    if (run == null) return;
    for (final i in run.items.where((i) => i.state == SendState.failed)) {
      i.state = SendState.waiting;
    }
    notifyListeners();
    await _work();
  }

  void clear(String groupId) {
    if (_runs[groupId]?.busy ?? true) return;
    _runs.remove(groupId);
    notifyListeners();
    unawaited(_save());
  }

  /// Au démarrage, une fois les conversations connues.
  Future<void> restore() async {
    final me = _s.myUserId;
    if (!_s.loggedIn || _s.rooms.isEmpty || me == null || me == _user) return;
    if (_user != null) _runs.clear(); // autre compte : les envois du précédent ne le concernent pas
    _user = me;
    try {
      final p = await SharedPreferences.getInstance();
      final j = jsonDecode(p.getString(_key) ?? 'null');
      if (j is! Map || j['user'] != me) return;
      final old = DateTime.now().subtract(resumeWithin).millisecondsSinceEpoch;
      for (final x in j['runs'] as List) {
        final run = BroadcastRun.fromJson(x as Map);
        if (_runs.containsKey(run.groupId)) continue;
        if (run.at < old) {
          for (final i in run.items.where((i) => i.state == SendState.waiting)) {
            i.state = SendState.failed;
          }
        }
        _runs[run.groupId] = run;
      }
      notifyListeners();
      unawaited(_work());
    } catch (e, st) {
      Diag.error('envoi_groupe_reprise', e, st);
    }
  }

  Future<void> _work() async {
    if (_working) return;
    _working = true;
    try {
      while (true) {
        final next = _runs.values.expand((r) => r.items).where((i) => i.state == SendState.waiting).firstOrNull;
        if (next == null || !_s.loggedIn) break;
        next.state = await _send(next) ? SendState.sent : SendState.failed;
        notifyListeners();
        await _save();
        if (_runs.values.any((r) => r.busy)) {
          await Future.delayed(gap ?? Duration(milliseconds: 1000 + Random().nextInt(1000)));
        }
      }
    } finally {
      _working = false;
    }
  }

  Future<bool> _send(BroadcastItem i) async {
    final room = _s.rooms[i.roomId];
    if (room == null) return false;
    try {
      // nouvel essai : la bulle « Non envoyé » du premier est remplacée, pas doublée
      room.timeline.removeWhere((m) => m.txnId == i.txn && m.failed);
      await _s.sendText(room, i.text, txnId: i.txn);
      return !room.timeline.any((m) => m.txnId == i.txn && m.failed);
    } catch (e, st) {
      Diag.error('envoi_groupe', e, st);
      return false;
    }
  }

  Future<void> _save() async {
    try {
      final p = await SharedPreferences.getInstance();
      if (!_s.loggedIn) return;
      await p.setString(_key, jsonEncode({'user': _s.myUserId, 'runs': [for (final r in _runs.values) r.toJson()]}));
    } catch (_) {}
  }
}
