import 'package:flutter_test/flutter_test.dart';
import 'package:messagerie/core/app.dart';
import 'package:messagerie/features/cloud/cloud_store.dart';
import 'package:messagerie/features/cloud/shared_list_pages.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_matrix.dart';

/// Listes partagées entre personnes qui ont l'appli. Aucune donnée réelle : tout est inventé.
void main() {
  const me = FakeMatrix.me;
  const marie = '@marie:test.local';
  const room = '!liste:test.local';

  Map<String, dynamic> ev(String type, String key, Map<String, dynamic> content,
          {String sender = me, int ts = 1000, Map<String, dynamic>? prev}) =>
      {
        'type': type,
        'state_key': key,
        'sender': sender,
        'origin_server_ts': ts,
        'content': content,
        if (prev != null) 'unsigned': {'prev_content': prev},
      };

  group('liste partagée lue depuis le serveur', () {
    final state = [
      ev('m.room.create', '', {'type': AppStore.sharedListRoomType}),
      ev('fr.louis.messagerie.list.meta', '', {'title': 'Courses', 'emoji': '🛒'}),
      ev('m.room.member', me, {'membership': 'join', 'displayname': 'Moi'}),
      ev('m.room.member', marie, {'membership': 'join', 'displayname': 'Marie'}, sender: marie),
      ev('m.room.member', '@jean:test.local', {'membership': 'invite'}),
      ev('fr.louis.messagerie.list.item', 'b', {'t': 'Pain', 'o': 2, 'by': marie}, sender: marie, ts: 3000),
      ev('fr.louis.messagerie.list.item', 'a', {'t': 'Lait', 'o': 1, 'by': me, 'd': true, 'dby': marie, 'dat': 4000},
          sender: marie, ts: 4000),
      ev('fr.louis.messagerie.list.item', 'c', {}, sender: marie, ts: 5000), // supprimé
    ];

    test('articles dans l\'ordre, personnes, créateur, dernier changement d\'un autre', () {
      final l = buildSharedList(room, state, me: me);
      expect(l.isShared, true);
      expect(l.title, 'Courses');
      expect(l.emoji, '🛒');
      expect(l.items.map((e) => e.text), ['Lait', 'Pain']);
      expect(l.creator, me);
      expect(l.members, {me: 'Moi', marie: 'Marie'});
      expect(l.invited.keys, ['@jean:test.local']);
      expect(l.lastOther, 5000);
      expect(l.items.first.dby, marie);
    });

    test('qui a fait quoi, sous chaque article', () {
      final l = buildSharedList(room, state, me: me);
      expect(entryByline(l, l.items[0], me), startsWith('Coché par Marie'));
      expect(entryByline(l, l.items[1], me), 'Ajouté par Marie');
      final mine = ListEntry('Œufs')..by = me;
      expect(entryByline(l, mine, me), isNull);
      mine.eby = marie;
      expect(entryByline(l, mine, me), 'Modifié par Marie');
    });

    test('historique : ajouté, coché, décoché, modifié, supprimé, invité, quitté', () {
      final l = buildSharedList(room, state, me: me);
      String? d(Map<String, dynamic> e) => describeListChange(l, e, me: me, nameOf: (u) => l.members[u] ?? u ?? '')?.text;
      const item = 'fr.louis.messagerie.list.item';
      expect(d(ev(item, 'x', {'t': 'Lait'}, sender: marie)), 'Marie a ajouté « Lait »');
      expect(d(ev(item, 'x', {'t': 'Lait', 'd': true}, prev: {'t': 'Lait'})), 'Tu as coché « Lait »');
      expect(d(ev(item, 'x', {'t': 'Lait'}, sender: marie, prev: {'t': 'Lait', 'd': true})), 'Marie a décoché « Lait »');
      expect(d(ev(item, 'x', {'t': 'Lait demi-écrémé'}, sender: marie, prev: {'t': 'Lait'})),
          'Marie a modifié « Lait » en « Lait demi-écrémé »');
      expect(d(ev(item, 'x', {}, sender: marie, prev: {'t': 'Pain'})), 'Marie a supprimé « Pain »');
      expect(d(ev('m.room.member', marie, {'membership': 'invite'})), 'Tu as invité Marie');
      expect(d(ev('m.room.member', marie, {'membership': 'leave'}, sender: marie, prev: {'membership': 'join'})),
          'Marie a quitté la liste');
      expect(d(ev('m.room.message', '', {'body': 'x'})), isNull);
    });
  });

  test('avis aux autres : court, regroupé', () {
    expect(listNoticeText(['a coché « Lait »']), 'a coché « Lait »');
    expect(listNoticeText(['a coché « Lait »', 'a ajouté « Beurre »']), 'a coché « Lait » et ajouté « Beurre »');
    expect(listNoticeText(['a coché « A »', 'a coché « B »', 'a coché « C »']), 'a coché « A » et coché « B » (+1)');
  });

  group('partage sur le serveur', () {
    late FakeMatrix hs;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      hs = await FakeMatrix().start();
      hs.addRoom('!wa1:test.local',
          protocol: 'whatsapp', people: {'@whatsapp_33600000001:test.local': 'Camille Test'}, messages: [('@whatsapp_33600000001:test.local', 'Coucou')]);
      await store.login(hs.url, 'moi', 'pw');
      for (var i = 0; i < 100 && !store.initialSyncDone; i++) {
        await Future.delayed(const Duration(milliseconds: 30));
      }
    });

    tearDown(() async {
      await store.logout();
      await hs.stop();
    });

    test('partager une liste : salon à part, personne invitée, chacun coche en son nom, mises à jour en direct', () async {
      await cloud.refresh();
      final priv = await cloud.newList('Courses', emoji: '🛒', items: ['Lait', 'Pain']);
      final s = await cloud.shareList(priv, [marie]);

      // un salon de liste partagée, Marie invitée, les articles déjà dedans
      final body = hs.created[s.room]!;
      expect(body['creation_content'], {'type': AppStore.sharedListRoomType});
      expect(body['invite'], [marie]);
      final items = hs.state[s.room]!.entries.where((e) => e.key.startsWith('fr.louis.messagerie.list.item|')).toList();
      expect(items.map((e) => e.value['t']), containsAll(['Lait', 'Pain']));
      // la liste privée a quitté mon Cloud (pas de doublon), la partagée est dans l'onglet
      expect(cloud.lists.containsKey(priv.id), false);
      expect(cloud.activeLists.map((l) => l.title), ['Courses']);
      expect(cloud.activeLists.single.isShared, true);

      // je coche « Lait » : seul cet article part, avec mon nom
      final lait = s.items.firstWhere((e) => e.text == 'Lait');
      cloud.entryToggled(s, lait);
      await cloud.flushLists();
      final sent = hs.state[s.room]!['fr.louis.messagerie.list.item|${lait.id}']!;
      expect(sent['d'], true);
      expect(sent['dby'], me);
      // un seul avis aux autres (il réveille leur téléphone : notification)
      await Future.delayed(const Duration(milliseconds: 100));
      final notice = hs.sent.where((m) => '${m['_path']}'.contains(AppStore.listNoticeType)).toList();
      expect(notice.length, 1);
      expect(notice.single['says'], 'a coché « Lait »');
      expect(notice.single['title'], 'Courses');

      // un avis de Marie arrive : notification « Marie a … »
      final heard = <String>[];
      void listen(String r, String t, String x) => heard.add('$t|$x');
      cloud.noticeListeners.add(listen);

      // Marie ajoute « Beurre » depuis son téléphone : arrive par la synchro, jamais dans les conversations
      hs.pushRoom(s.room!, {
        'timeline': {
          'events': [
            {
              'type': 'fr.louis.messagerie.list.item',
              'state_key': 'm1',
              'sender': marie,
              'origin_server_ts': DateTime.now().millisecondsSinceEpoch + 1000,
              'content': {'t': 'Beurre', 'o': 9, 'by': marie},
            },
            {
              'type': AppStore.listNoticeType,
              'sender': marie,
              'event_id': '\$avis1',
              'origin_server_ts': DateTime.now().millisecondsSinceEpoch + 1000,
              'content': {'title': 'Courses', 'says': 'a ajouté « Beurre »'},
            },
          ]
        },
      });
      for (var i = 0; i < 40 && !cloud.listById(s.id)!.items.any((e) => e.text == 'Beurre'); i++) {
        await Future.delayed(const Duration(milliseconds: 30));
      }
      final live = cloud.listById(s.id)!;
      expect(live.items.map((e) => e.text), contains('Beurre'));
      expect(entryByline(live, live.items.firstWhere((e) => e.text == 'Beurre'), me), 'Ajouté par Marie');
      expect(cloud.hasNews(live), true);
      cloud.noticeListeners.remove(listen);
      expect(heard, ['Courses|${live.members[marie] ?? 'Marie'} a ajouté « Beurre »']);
      expect(store.rooms.containsKey(s.room), false);
      expect(store.contacts().any((c) => c.name == 'Courses'), false);

      // retenue dans le compte (retrouvée sur un autre appareil)
      await Future.delayed(const Duration(milliseconds: 2300));
      expect(hs.accountData[AppStore.sharedListsType]?['rooms'], contains(s.room));
    });

    test('un article supprimé part seul ; une liste privée reste privée', () async {
      await cloud.refresh();
      final priv = await cloud.newList('Valise', items: ['Chargeur']);
      expect(priv.isShared, false);
      final s = await cloud.shareList(priv, [marie]);
      final e = s.items.single;
      cloud.entriesRemoved(s, [e]);
      for (var i = 0; i < 40 && (hs.state[s.room]!['fr.louis.messagerie.list.item|${e.id}']?.isNotEmpty ?? false); i++) {
        await Future.delayed(const Duration(milliseconds: 30));
      }
      expect(hs.state[s.room]!['fr.louis.messagerie.list.item|${e.id}'], isEmpty);
    });
  });
}
