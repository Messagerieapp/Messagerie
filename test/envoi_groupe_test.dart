// « Message à plusieurs » : un groupe (« Nouvel an »), un message, chacun le reçoit dans sa conversation.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:messagerie/core/app.dart';
import 'package:messagerie/core/matrix_api.dart';
import 'package:messagerie/features/broadcast/broadcast.dart';
import 'package:messagerie/features/broadcast/broadcast_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_matrix.dart';

const alex = '!alex:test.local', alexSms = '!alexsms:test.local', lea = '!lea:test.local', num = '!num:test.local';

FakeMatrix fill(FakeMatrix hs) => hs
  ..addRoom(alex, protocol: 'whatsapp', people: {'@whatsapp_1:test.local': 'Alex Martin'}, messages: [('@whatsapp_1:test.local', 'a')])
  ..addRoom(alexSms, protocol: 'gmessages', people: {'@gmessages_1:test.local': 'Alex Martin'}, messages: [('@gmessages_1:test.local', 'b')])
  ..addRoom(lea, protocol: 'meta', people: {'@meta_2:test.local': 'Léa'}, messages: [('@meta_2:test.local', 'c')])
  ..addRoom(num, protocol: 'whatsapp', people: {'@whatsapp_3:test.local': '+33 6 12 34 56 78'}, messages: [('@whatsapp_3:test.local', 'd')]);

Future<void> until(bool Function() ok) async {
  for (var i = 0; i < 200 && !ok(); i++) {
    await Future.delayed(const Duration(milliseconds: 20));
  }
  expect(ok(), true);
}

SendGroup group(List<String> rooms) => SendGroup(id: 'g1', name: 'Nouvel an', members: [for (final r in rooms) SendMember(r)]);

void main() {
  late FakeMatrix hs;
  late AppStore s;

  Future<void> begin() async {
    HttpOverrides.global = null;
    SharedPreferences.setMockInitialValues({});
    hs = fill(await FakeMatrix().start());
    s = AppStore();
    await s.login(hs.url, 'moi', 'pw');
    await until(() => s.initialSyncDone);
  }

  Future<void> end() async {
    await s.logout();
    await hs.stop();
  }

  List<(RoomInfo, String, String)> messages(SendGroup g, String text) =>
      [for (final r in recipientsOf(g, via: s)) (r.room, r.contact.name, personalize(text, r.contact, via: s))];
  String roomOf(Map m) => Uri.decodeComponent('${m['_path']}'.split('/rooms/')[1].split('/').first);
  String txnOf(Map m) => '${m['_path']}'.split('/').last;

  test('chacun reçoit son message, une fois, avec son prénom ; enregistré sur le serveur', () async {
    await begin();
    // Alex est dans le groupe par ses deux réseaux : un seul message, là où il a écrit en dernier
    final g = group([alex, alexSms, lea, num, '!disparu:test.local']);
    expect(await s.saveSendGroup(g), true);
    expect(SendGroup.listFromJson(hs.accountData[SendGroup.type]).single.members.length, 5);
    final b = Broadcaster(via: s, gap: Duration.zero);
    await b.start('g1', messages(g, 'Bonne année {prénom} !!!!'));
    expect({for (final m in hs.sent) roomOf(m): m['body']},
        {alexSms: 'Bonne année Alex !!!!', lea: 'Bonne année Léa !!!!', num: 'Bonne année !!!!'});
    expect(hs.sent.length, 3);
    expect(b.runOf('g1')!.count(SendState.sent), 3);
    // réseau choisi à la main
    final fixed = SendGroup(id: 'g1', name: 'x', members: const [SendMember(alex, fixed: true)]);
    expect(recipientsOf(fixed, via: s).single.room.id, alex);
    await end();
  });

  test('contacts regroupés ou renommés après coup : toujours dans le groupe', () async {
    await begin();
    final g = group([lea, num]);
    await s.mergeContacts([for (final id in [lea, num]) s.contacts().firstWhere((c) => c.rooms.any((r) => r.id == id)).key], 'Léa Durand');
    expect(recipientsOf(g, via: s).single.contact.name, 'Léa Durand');
    await end();
  });

  test('serveur en panne : tout est marqué, Réessayer renvoie sans doublon', () async {
    await begin();
    final b = Broadcaster(via: s, gap: Duration.zero);
    hs.failSends = true;
    await b.start('g1', messages(group([lea, num]), 'Coucou'));
    expect(b.runOf('g1')!.count(SendState.failed), 2);
    final txns = {for (final i in b.runOf('g1')!.items) i.txn};
    hs.failSends = false;
    await b.retry('g1');
    expect(b.runOf('g1')!.count(SendState.sent), 2);
    expect({for (final m in hs.sent) txnOf(m)}, txns, reason: 'même identifiant à chaque essai');
    expect(s.rooms[lea]!.timeline.where((m) => m.body == 'Coucou').length, 1);
    await end();
  });

  test('appli fermée au milieu : reprise des restants seulement ; trop vieux = rien ne part tout seul', () async {
    await begin();
    Future<Broadcaster> reopen(DateTime at) async {
      final run = BroadcastRun('g1', at.millisecondsSinceEpoch, [
        BroadcastItem(lea, 'Léa', 'Coucou', MatrixApi.txnId(), SendState.sent),
        BroadcastItem(num, 'N', 'Coucou', MatrixApi.txnId()),
      ]);
      final p = await SharedPreferences.getInstance();
      await p.setString('envoiGroupe', jsonEncode({'user': s.myUserId, 'runs': [run.toJson()]}));
      final b = Broadcaster(via: s, gap: Duration.zero);
      await b.restore();
      await until(() => !b.runOf('g1')!.busy);
      return b;
    }

    var b = await reopen(DateTime.now().subtract(const Duration(days: 1)));
    expect(hs.sent, isEmpty);
    expect(b.runOf('g1')!.count(SendState.failed), 1);
    b = await reopen(DateTime.now());
    expect(hs.sent.map(roomOf), [num]);
    expect(b.runOf('g1')!.count(SendState.sent), 2);
    await end();
  });

  test('programmer pour tout le groupe, puis annuler, sans toucher aux autres messages programmés', () async {
    await begin();
    final at = DateTime.now().add(const Duration(hours: 2));
    await s.scheduleText(s.rooms[lea]!, 'Autre', at: at);
    await s.scheduleMany([(s.rooms[lea]!, 'A'), (s.rooms[num]!, 'B')], at, tag: 'envoi-g1');
    final items = hs.accountData[Outbox.type]!['items'] as List;
    expect(items.map((x) => x['text']), ['Autre', 'A', 'B']);
    expect({for (final x in items) x['id']}.length, 3);
    expect(s.outboxTagged('envoi-g1').length, 2);
    await s.cancelTagged('envoi-g1');
    expect((hs.accountData[Outbox.type]!['items'] as List).map((x) => x['text']), ['Autre']);
    await end();
  });

  test('accueil : un envoi groupé ne fait remonter personne, une réponse si', () async {
    await begin();
    List<String> home(AppStore x) => [for (final c in x.contacts()) c.name];
    final before = home(s);
    final previews = [for (final c in s.contacts()) c.lastMsg?.body];
    final g = group([alex, lea, num]);
    await s.saveSendGroup(g);
    await s.logMailing('g1', MailingLog.of(DateTime.now(), 'Bonne année {prénom} !', [alexSms, lea, num]));
    await Broadcaster(via: s, gap: Duration.zero).start('g1', messages(g, 'Bonne année {prénom} !'));
    expect(hs.sent.length, 3);
    expect(home(s), before);
    expect([for (final c in s.contacts()) c.lastMsg?.body], previews);
    // l'autre appareil (ou un envoi programmé parti du serveur) : reconnu grâce à l'historique du groupe
    hs.pushEvent(lea, {
      'type': 'm.room.message',
      'event_id': r'$serveur',
      'sender': FakeMatrix.me,
      'origin_server_ts': DateTime.now().millisecondsSinceEpoch,
      'content': {'msgtype': 'm.text', 'body': 'Bonne année Léa !'},
    });
    await until(() => s.rooms[lea]!.timeline.any((m) => m.eventId == r'$serveur'));
    expect(home(s), before);
    expect(Msg.fromJson(s.rooms[lea]!.timeline.last.toJson()).mailing, true, reason: 'retenu après un redémarrage');
    // un vrai message de ma part, lui, fait remonter la conversation
    await s.sendText(s.rooms[num]!, 'On se voit demain ?');
    expect(s.contacts().first.rooms.first.id, num);
    hs.push(lea, '@meta_2:test.local', 'Merci, toi aussi !');
    await until(() => s.contacts().first.name == 'Léa');
    await end();
  });

  test('contact du répertoire : conversation ouverte sans rien envoyer, cachée de l\'accueil jusqu\'à la réponse', () async {
    await begin();
    hs.dmNetworks.addAll({'+33611111111': {'whatsapp', 'gmessages'}, '+33622222222': {'gmessages'}});
    Future<RoomInfo?> open(String n, String p) => s.openForMailing(n, p, poll: const Duration(milliseconds: 20));
    final zoe = await open('Zoé Petit', '06 11 11 11 11');
    final tom = await open('Tom', '0622222222');
    expect(zoe!.id, contains('whatsapp'));
    expect(tom!.id, contains('gmessages'), reason: 'pas sur WhatsApp : par SMS');
    expect(await open('Personne', '0633333333'), isNull);
    expect((await open('Déjà là', '+33612345678'))!.id, num, reason: 'conversation existante reprise');
    expect(hs.sent, isEmpty);
    Contact c() => s.contacts().firstWhere((c) => c.rooms.any((r) => r.id == zoe.id));
    expect(c().name, 'Zoé Petit');
    expect(personalize('Bonne année {prénom} !', c(), via: s), 'Bonne année Zoé !');
    expect(s.onlyMailing(c()), true);
    await s.saveSendGroup(group([zoe.id]));
    await s.logMailing('g1', MailingLog.of(DateTime.now(), 'Coucou', [zoe.id]));
    await s.sendText(zoe, 'Coucou');
    expect(s.onlyMailing(c()), true);
    expect(SendGroup.openedFromJson(hs.accountData[SendGroup.type]).keys, {zoe.id, tom.id});
    hs.push(zoe.id, '@whatsapp_33611111111:test.local', 'Merci !');
    await until(() => !s.onlyMailing(c()));
    expect(s.contacts().any((c) => s.onlyMailing(c) && c.rooms.any((r) => r.id == lea)), false);
    await end();
  });

  test('envoi programmé : texte et heure modifiables ; déjà parti ou imminent = rien ne change', () async {
    await begin();
    final at = DateTime.now().add(const Duration(hours: 1));
    await s.scheduleText(s.rooms[num]!, 'Autre', at: at);
    await s.scheduleMany([(s.rooms[lea]!, 'Bonne année Léa'), (s.rooms[num]!, 'Bonne année')], at, tag: 'envoi-g1');
    List items() => hs.accountData[Outbox.type]!['items'] as List;
    final ids = [for (final x in items()) x['id']];
    expect(await s.changeTagged('envoi-g1', (id) => id == lea ? 'Bisous Léa' : 'Bisous'), true);
    expect(items().map((x) => x['text']), ['Autre', 'Bisous Léa', 'Bisous']);
    expect(items().map((x) => x['id']), ids, reason: 'même identifiant : jamais envoyé deux fois');
    expect(items()[1]['at'], at.millisecondsSinceEpoch);
    expect(s.outboxTagged('envoi-g1').first.text, 'Bisous Léa');
    // le serveur en a déjà envoyé un : il ne revient pas dans la liste
    hs.accountData[Outbox.type] = {'items': items().where((x) => x['text'] != 'Bisous Léa').toList()};
    final later = at.add(const Duration(hours: 1));
    expect(await s.changeTagged('envoi-g1', (_) => 'Fin', at: later), true);
    expect(items().map((x) => x['text']), ['Autre', 'Fin']);
    expect(items().last['at'], later.millisecondsSinceEpoch);
    // hors ligne : rien ne change, et rien ne repart plus tard en douce
    hs.failAccountWrites = true;
    expect(await s.changeTagged('envoi-g1', (_) => 'Non'), false);
    hs.failAccountWrites = false;
    expect(s.outboxTagged('envoi-g1').single.text, 'Fin');
    // à quelques secondes du départ : trop tard
    expect(await s.changeTagged('envoi-g1', (_) => 'x', at: DateTime.now().add(const Duration(seconds: 5))), true);
    expect(await s.changeTagged('envoi-g1', (_) => 'Trop tard'), false);
    expect(items().last['text'], 'x');
    await end();
  });

  testWidgets('créer un groupe, écrire, confirmer', (t) async {
    t.view.physicalSize = const Size(400, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    HttpOverrides.global = null;
    SharedPreferences.setMockInitialValues({});
    late FakeMatrix web;
    await t.runAsync(() async {
      web = fill(await FakeMatrix().start());
      await store.login(web.url, 'moi', 'pw');
      await until(() => store.initialSyncDone);
    });
    await t.pumpWidget(const MaterialApp(home: BroadcastPage()));
    await t.tap(find.text('Nouveau groupe'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField).first, 'Nouvel an');
    await t.tap(find.text('Alex Martin'));
    await t.tap(find.text('Léa'));
    await t.pump();
    await t.runAsync(() async {
      await t.tap(find.text('Enregistrer (2 personnes)'));
      await until(() => web.accountData.containsKey(SendGroup.type));
      await Future.delayed(const Duration(milliseconds: 50));
    });
    await t.pumpAndSettle();
    expect(find.text('2 personnes, chacune dans sa conversation'), findsOneWidget);
    await t.enterText(find.byType(TextField), 'Bonne année');
    await t.pump();
    await t.tap(find.text('Prénom'));
    await t.pump();
    expect(find.textContaining('Bonne année Alex').evaluate().length + find.textContaining('Bonne année Léa').evaluate().length, 1);
    await t.tap(find.text('Envoyer'));
    await t.pumpAndSettle();
    expect(find.text('Envoyer à 2 personnes ?'), findsOneWidget);
    expect(web.sent, isEmpty, reason: 'rien ne part avant la confirmation');
    await t.runAsync(() async {
      await t.tap(find.text('Envoyer').last);
      for (var i = 0; i < 200 && web.sent.length < 2; i++) {
        await t.pump(const Duration(milliseconds: 100));
        await Future.delayed(const Duration(milliseconds: 20));
      }
      await Future.delayed(const Duration(milliseconds: 200));
    });
    await t.pump();
    expect(web.sent.length, 2);
    expect(find.text('Envoyé à 2 sur 2'), findsOneWidget);
    // un envoi programmé se modifie depuis le groupe, avec {prénom}
    await t.runAsync(() async {
      final g = store.sendGroups.single;
      final to = recipientsOf(g);
      final at = DateTime.now().add(const Duration(hours: 2));
      await store.logMailing(g.id, MailingLog.of(at, 'Bisous {prénom}', to.map((r) => r.room.id)));
      await store.scheduleMany([for (final r in to) (r.room, personalize('Bisous {prénom}', r.contact))], at, tag: 'envoi-${g.id}');
    });
    await t.pumpAndSettle();
    expect(find.text('Bisous {prénom}'), findsOneWidget);
    await t.tap(find.text('Modifier'));
    await t.pumpAndSettle();
    await t.enterText(find.widgetWithText(TextField, 'Bisous {prénom}'), 'Gros bisous {prénom}');
    await t.runAsync(() async {
      await t.tap(find.text('Enregistrer'));
      for (var i = 0; i < 40; i++) {
        await t.pump(const Duration(milliseconds: 50));
        await Future.delayed(const Duration(milliseconds: 20));
      }
    });
    expect({for (final x in web.accountData[Outbox.type]!['items'] as List) x['text']}, {'Gros bisous Alex', 'Gros bisous Léa'});
    expect(find.text('Gros bisous {prénom}'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await t.runAsync(() async {
      await store.logout();
      await web.stop();
    });
    await t.pump(const Duration(seconds: 20)); // connexions gardées ouvertes par le client
  });
}
