import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:messagerie/core/app.dart';
import 'package:messagerie/features/cloud/cloud_store.dart';
import 'package:messagerie/features/cloud/photo_list.dart';
import 'package:messagerie/features/home/home_tabs.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_matrix.dart';

/// Cloud (fichiers, listes) et onglets de l'accueil. Aucune donnée réelle : tout est inventé.
void main() {
  group('place du Cloud', () {
    test('plafond seul quand le disque de la maison est inconnu', () {
      const sp = CloudSpace(40 * kGo, 100 * kGo, null, null);
      expect(sp.canAdd, 60 * kGo);
      expect(sp.diskLow, false);
    });

    test('le disque garde toujours 15 % de marge, même sous le plafond', () {
      // disque de 1 To, 200 Go libres : marge 150 Go → 50 Go ajoutables, même si le plafond permet 460 Go
      const sp = CloudSpace(40 * kGo, 500 * kGo, 200 * kGo, 1000 * kGo);
      expect(sp.canAdd, 50 * kGo);
      expect(sp.diskLow, true); // sous 25 % : on prévient
      expect(sp.diskFull, false);
      const full = CloudSpace(40 * kGo, 500 * kGo, 140 * kGo, 1000 * kGo);
      expect(full.canAdd, 0);
      expect(full.diskFull, true);
    });

    test('plafonds : 500 Go administrateur, 100 Go les autres, rien de réservé', () {
      expect(CloudStore.adminQuota, 500 * kGo);
      expect(CloudStore.userQuota, 100 * kGo);
      expect(formatSize(1500 * 1000 * 1000), '1,5 Go');
    });
  });

  test('liste lue sur une photo : puces, numéros et bouts illisibles retirés, une ligne par article', () {
    expect(cleanOcrLines(['- lait', '2) pain', '• oeufs, beurre', '.', 'x', 'LAIT', '☐ tomates']),
        ['Lait', 'Pain', 'Oeufs', 'Beurre', 'Tomates']);
  });

  test('photo nettoyée avant lecture : réduite, en gris, toujours lisible', () async {
    final photo = img.Image(width: 3000, height: 2000);
    img.fill(photo, color: img.ColorRgb8(200, 190, 120));
    final out = await cleanPhoto(img.encodeJpg(photo), maxSide: 1024);
    final back = img.decodeJpg(out!)!;
    expect(back.width, 1024);
    final p = back.getPixel(10, 10);
    expect(p.r, p.g);
  });

  test('titre d\'une liste lue : « Courses » en haut devient le titre', () {
    expect(isListTitle('Courses'), true);
    expect(isListTitle('Liste de courses :'), true);
    expect(isListTitle('Lait'), false);
  });

  test('ordre des listes : choisi à la main, une nouvelle liste arrive en haut', () {
    cloud.applyForTest([
      for (final (id, pos, upd) in const [('a', 1, 10), ('b', 0, 5), ('c', null, 1)])
        {
          'type': 'fr.louis.messagerie.cloud.list',
          'state_key': id,
          'content': {'title': id, 'items': [], 'updated': upd, if (pos != null) 'pos': pos}
        }
    ]);
    expect(cloud.activeLists.map((l) => l.id), ['c', 'b', 'a']);
  });

  test('catégories du Cloud (raccourcis et jauge)', () {
    CloudItem f(String n, [String? m]) => CloudItem(id: n, kind: 'file', name: n, mime: m);
    expect(CloudStore.categoryOf(f('a.heic')), 'photo');
    expect(CloudStore.categoryOf(f('b.mkv', 'video/x-matroska')), 'video');
    expect(CloudStore.categoryOf(f('c.docx')), 'doc');
    expect(CloudStore.categoryOf(f('d.mp3', 'audio/mpeg')), 'audio');
    expect(CloudStore.categoryOf(f('e.zip')), 'other');
  });

  group('onglets de l\'accueil', () {
    test('par défaut : Messages, E-mails, Cloud, Listes ; l\'ancien réglage « Accueil » est respecté', () {
      expect(homeTabs(AppSettings()).map((t) => '${t.id}:${t.on}').toList(),
          ['messages:true', 'mail:true', 'cloud:true', 'lists:true']);
      final onlyMsg = homeTabs(AppSettings(homeMode: 'messages'));
      expect(onlyMsg.firstWhere((t) => t.id == 'mail').on, false);
      expect(homeTabs(AppSettings(homeMode: 'mails')).first.id, 'mail');
    });

    test('réglage enregistré relu tel quel ; un onglet de base disparu revient masqué', () {
      final s = AppSettings.fromJson({
        'homeTabs': [
          {'id': 'lists', 'kind': 'lists', 'name': 'Courses', 'on': true},
          {'id': 'tfam', 'kind': 'messages', 'name': 'Famille', 'tag': 'famille'},
          {'id': 'bad', 'kind': 'inconnu', 'name': 'x'},
        ]
      });
      final tabs = homeTabs(AppSettings.fromJson(s.toJson()));
      expect(tabs.take(2).map((t) => t.name), ['Courses', 'Famille']);
      expect(tabs[1].tag, 'famille');
      expect(tabs.where((t) => t.id == 'bad'), isEmpty);
      for (final id in ['messages', 'mail', 'cloud']) {
        expect(tabs.firstWhere((t) => t.id == id).on, false);
      }
    });
  });

  group('Cloud sur le serveur', () {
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

    test('première liste : salon privé créé, retenu dans le compte, jamais dans les conversations', () async {
      final l = await cloud.newList('Courses', emoji: '🛒');
      expect(hs.created.length, 1);
      final body = hs.created.values.first;
      expect(body['creation_content'], {'type': AppStore.cloudRoomType});
      final room = hs.created.keys.first;
      expect(hs.accountData[AppStore.cloudType], {'room': room});
      expect(hs.state[room]!.keys.single, 'fr.louis.messagerie.cloud.list|${l.id}');

      // le salon revient par la synchro (autre appareil) : toujours caché
      hs.pushRoom(room, {
        'state': {
          'events': [
            {'type': 'm.room.create', 'state_key': '', 'content': {'type': AppStore.cloudRoomType}},
            {'type': 'm.room.name', 'state_key': '', 'content': {'name': 'Cloud'}},
          ]
        },
        'timeline': {'events': []},
      });
      await Future.delayed(const Duration(milliseconds: 300));
      expect(store.rooms.containsKey(room), false);
      expect(store.contacts().any((c) => c.name == 'Cloud'), false);

      // cocher puis relire depuis le serveur
      l.items.addAll([ListEntry('Lait'), ListEntry('Pain')]);
      l.items.first.done = true;
      cloud.listChanged(l);
      await cloud.flushLists();
      await cloud.refresh();
      final again = cloud.lists[l.id]!;
      expect(again.title, 'Courses');
      expect(again.items.map((e) => '${e.text}:${e.done}'), ['Lait:true', 'Pain:false']);
      expect(cloud.error, isNull);
    });

    test('dossiers, corbeille, suppression ; place libre du disque lue au service de la maison', () async {
      hs.cloudSpace = {'free': 600 * kGo, 'total': 1000 * kGo, 'links': false};
      await cloud.newFolder('Papiers', '');
      final folder = cloud.items.values.single;
      await cloud.refresh();
      expect(cloud.diskFree, 600 * kGo);
      expect(cloud.linksAvailable, false);
      expect(cloud.childrenOf('').single.name, 'Papiers');
      await cloud.toTrash(folder);
      expect(cloud.childrenOf(''), isEmpty);
      expect(cloud.trash.single.id, folder.id);
      await cloud.restore(folder);
      expect(cloud.childrenOf('').single.id, folder.id);
      await cloud.deleteForever(folder);
      await cloud.refresh();
      expect(cloud.items, isEmpty);
    });

    test('Cloud injoignable : message discret, la messagerie continue', () async {
      store.cloudRoomId = '!disparu:test.local';
      await cloud.refresh();
      expect(cloud.error, isNotNull);
      expect(store.contacts().any((c) => c.name.contains('Camille')), true);
    });
  });
}
