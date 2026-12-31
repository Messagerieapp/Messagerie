import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:messagerie/core/local_cache.dart';
import 'package:messagerie/core/app.dart' as global;
import 'package:messagerie/core/startup.dart';
import 'package:messagerie/core/store.dart';
import 'package:messagerie/features/contacts/home_page.dart';
import 'package:messagerie/main.dart' as app;
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_matrix.dart';

/// Démarrage rapide : l'accueil s'affiche d'abord depuis un petit instantané, l'historique complet suit.
const _loic = '@whatsapp_33611111111:test.local';
const _jason = '@whatsapp_33633333333:test.local';

Map<String, dynamic> _msg(String room, int i, {String sender = _loic}) =>
    {'e': '\$$room$i', 'r': room, 's': sender, 't': 1700000000000 + i * 1000, 'b': 'message $i', 'm': 'm.text', 'me': 0};

Map<String, dynamic> _copie({String since = 's1', int messages = 30, String user = FakeMatrix.me}) => {
      'user': user,
      'since': since,
      'contacts': <String, dynamic>{},
      'settings': <String, dynamic>{},
      'rooms': [
        for (final (id, who, name) in [('!a:test.local', _loic, 'Loïc Martin'), ('!b:test.local', _jason, 'Jason')])
          {
            'id': id,
            'h': [who],
            'j': 2,
            'bp': 'whatsapp',
            'ct': '',
            'u': id == '!a:test.local' ? 2 : 0,
            'le': '\$$id${messages - 1}',
            'dn': {who: name},
            'ma': <String, String>{},
            'km': [who, FakeMatrix.me],
            'pb': 'avant',
            'tl': [for (var i = 0; i < messages; i++) _msg(id, i, sender: who)],
            're': {
              '\$r1': ['\$${id}3', '👍', who]
            },
          },
      ],
    };

List<String> _accueil(AppStore s) => [for (final c in s.contacts()) '${c.name}|${c.lastMsg?.body}|${c.unread}|${c.lastTs}'];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeMatrix hs;
  late Directory dir;
  late AppStore store;
  File complet() => File('${dir.path}/messagerie-cache.json');
  File instantane() => File('${dir.path}/messagerie-accueil.json');

  setUp(() async {
    HttpOverrides.global = null;
    dir = Directory.systemTemp.createTempSync('demarrage');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (_) async => dir.path);
    hs = await FakeMatrix().start();
    SharedPreferences.setMockInitialValues({'token': 'jeton', 'userId': FakeMatrix.me, 'hs': hs.url});
    store = AppStore();
  });
  tearDown(() async {
    await store.logout();
    await hs.stop();
    dir.deleteSync(recursive: true);
  });

  test('l\'accueil de l\'instantané est identique à l\'accueil complet', () async {
    await LocalCache.save(_copie());
    await store.restoreHome();
    expect(store.restoring, false);
    expect(store.complete, false);
    expect(store.rooms['!a:test.local']!.timeline.length, 1);
    final avant = _accueil(store);
    expect(avant.length, 2);
    await store.completeRestore();
    expect(store.complete, true);
    expect(_accueil(store), avant);
  });

  test('messages programmés : ceux du serveur restent quand on en ajoute un après un redémarrage', () async {
    hs.accountData[Outbox.type] = {
      'items': [
        {'id': 'ancien', 'roomId': '!a:test.local', 'text': 'Déjà programmé', 'at': 4000000000000}
      ]
    };
    List textes() => [for (final x in hs.accountData[Outbox.type]!['items'] as List) x['text']];
    await LocalCache.save(_copie()); // copie d'une ancienne version : elle ne les contient pas
    await store.restoreHome();
    await store.completeRestore();
    await store.scheduleText(store.rooms['!b:test.local']!, 'Nouveau', at: DateTime(2090));
    expect(textes().toSet(), {'Déjà programmé', 'Nouveau'});
    // copie de cette version : relus sans rien demander
    final boite = hs.accountData[Outbox.type];
    await store.logout();
    SharedPreferences.setMockInitialValues({'token': 'jeton', 'userId': FakeMatrix.me, 'hs': hs.url});
    await LocalCache.save({..._copie(), 'outbox': boite});
    store = AppStore();
    await store.restoreHome();
    expect(store.outbox.items.length, 2);
  });

  test('envoi groupé sans réponse : l\'instantané montre le même accueil que la copie complète', () async {
    final c = _copie();
    ((c['rooms'] as List).first['tl'] as List).add({..._msg('!a:test.local', 40, sender: FakeMatrix.me), 'me': 1, 'gm': 1});
    await LocalCache.save(c);
    await store.restoreHome();
    final avant = _accueil(store);
    expect(avant.any((x) => x.contains('message 40')), false);
    await store.completeRestore();
    expect(_accueil(store), avant);
  });

  test('tout l\'historique et les réactions sont là ensuite', () async {
    await LocalCache.save(_copie());
    await store.restoreHome();
    await store.completeRestore();
    final r = store.rooms['!a:test.local']!;
    expect(r.timeline.map((m) => m.body), [for (var i = 0; i < 30; i++) 'message $i']);
    expect(r.reactions.length, 1);
    expect(r.prevBatch, 'avant');
  });

  test('conversation active : les derniers messages, le mien et leurs réactions sont dans l\'instantané', () async {
    final c = _copie();
    final now = DateTime.now().millisecondsSinceEpoch;
    final a = (c['rooms'] as List).first as Map<String, dynamic>;
    for (final (i, m) in (a['tl'] as List).indexed) {
      (m as Map)['t'] = now - (30 - i) * 60000;
      if (i == 5) m['me'] = 1;
    }
    a['re'] = {
      '\$r1': ['\$!a:test.local3', '👍', _loic],
      '\$r2': ['\$!a:test.local28', '👍', FakeMatrix.me],
    };
    await LocalCache.save(c);
    await store.restoreHome();
    final r = store.rooms['!a:test.local']!;
    expect(r.timeline.map((m) => m.body), ['message 5', for (var i = 22; i < 30; i++) 'message $i']);
    expect(r.reactions.keys, ['\$r2']);
    await store.completeRestore();
    expect(r.timeline.length, 30);
    expect(r.reactions.length, 2);
  });

  test('un message envoyé et une lecture pendant le chargement sont gardés', () async {
    await LocalCache.save(_copie());
    await store.restoreHome();
    final r = store.rooms['!a:test.local']!;
    store.markRead(store.contacts().firstWhere((c) => c.rooms.contains(r)));
    unawaited(store.sendText(r, 'coucou'));
    await store.completeRestore();
    final apres = store.rooms['!a:test.local']!;
    expect(identical(apres, r), true);
    expect(apres.unread, 0);
    expect(apres.timeline.where((m) => m.body == 'coucou').length, 1);
    expect(apres.timeline.last.body, 'coucou');
    expect(apres.timeline.length, 31);
  });

  test('instantané décalé : la copie complète fait foi, l\'envoi en cours est gardé', () async {
    await LocalCache.save(_copie(since: 's1'));
    final vieux = instantane().readAsStringSync();
    await LocalCache.save(_copie(since: 's2', messages: 40));
    instantane().writeAsStringSync(vieux);
    await store.restoreHome();
    unawaited(store.sendText(store.rooms['!a:test.local']!, 'coucou'));
    await store.completeRestore();
    final r = store.rooms['!a:test.local']!;
    expect(r.timeline.where((m) => m.body.startsWith('message')).last.body, 'message 39');
    expect(r.timeline.last.body, 'coucou');
  });

  for (final (nom, casse) in <(String, void Function())>[
    ('absent', () => instantane().deleteSync()),
    ('abîmé', () => instantane().writeAsStringSync('{"user":')),
    ('d\'un autre compte', () => instantane().writeAsStringSync(jsonEncode({..._copie(), 'user': '@autre:test.local'}))),
    ('bien plus ancien que la copie', () => instantane().setLastModifiedSync(DateTime.now().subtract(const Duration(hours: 1)))),
  ]) {
    test('instantané $nom : on relit la copie complète, comme avant', () async {
      await LocalCache.save(_copie());
      casse();
      await store.restoreHome();
      expect(store.complete, true);
      expect(store.rooms['!a:test.local']!.timeline.length, 30);
    });
  }

  test('copie complète abîmée : l\'instantané s\'affiche puis le serveur renvoie tout', () async {
    hs.addRoom('!a:test.local', protocol: 'whatsapp', people: {_loic: 'Loïc Martin'}, messages: [(_loic, 'du serveur')]);
    await LocalCache.save(_copie());
    final vieux = instantane().readAsStringSync();
    complet().writeAsStringSync('{"user":');
    instantane().writeAsStringSync(vieux);
    await store.restoreHome();
    expect(store.contacts().length, 2);
    await store.completeRestore();
    for (var i = 0; i < 100 && store.syncCount == 0; i++) {
      await Future.delayed(const Duration(milliseconds: 20));
    }

    expect(store.rooms['!a:test.local']!.timeline.any((m) => m.body == 'du serveur'), true);
  });

  test('actualiser ou remonter l\'historique attend la copie complète', () async {
    await LocalCache.save(_copie());
    await store.restoreHome();
    unawaited(store.refresh());
    final h = store.loadHistory(store.contacts().first);
    await Future.delayed(const Duration(milliseconds: 100));
    expect(hs.requests.where((r) => r.contains('/sync') || r.contains('/messages')), isEmpty);
    await store.completeRestore();
    await h;
  });

  test('un module bloqué (notifications) n\'empêche pas la synchro', () async {
    await LocalCache.save(_copie());
    await store.restoreHome();
    await store.completeRestore(before: Completer<void>().future, maxWait: const Duration(milliseconds: 50));
    for (var i = 0; i < 100 && store.syncCount == 0; i++) {
      await Future.delayed(const Duration(milliseconds: 20));
    }
    expect(store.syncCount, greaterThan(0));
  });

  test('l\'instantané reste petit et s\'efface avec la copie', () async {
    await LocalCache.save(_copie(messages: 60));
    expect(instantane().lengthSync() * 8, lessThan(complet().lengthSync()));
    await LocalCache.save({'user': FakeMatrix.me, 'settings': <String, dynamic>{}, 'rooms': const []});
    expect(instantane().existsSync(), false);
    await LocalCache.save(_copie());
    await LocalCache.clear();
    expect(instantane().existsSync(), false);
    expect(complet().existsSync(), false);
  });

  test('aller-retour complet : ce que la synchro a reçu est relu à l\'ouverture suivante, et la synchro reprend', () async {
    SharedPreferences.setMockInitialValues({});
    hs.addRoom('!a:test.local', protocol: 'whatsapp', people: {_loic: 'Loïc Martin'}, messages: [(_loic, 'salut'), (FakeMatrix.me, 'coucou')]);
    await store.restore();
    await store.login(hs.url, 'moi', 'pw');
    for (var i = 0; i < 100 && !complet().existsSync(); i++) {
      await Future.delayed(const Duration(milliseconds: 100));
    }
    expect(instantane().existsSync(), true);
    hs.syncSince.clear();
    final suite = AppStore();
    await suite.restoreHome();
    expect(suite.contacts().map((c) => c.name), ['Loïc Martin']);
    expect(suite.initialSyncDone, true);
    await suite.completeRestore();
    await Future.delayed(const Duration(milliseconds: 200));
    expect(hs.syncSince, isNotEmpty);
    expect(hs.syncSince, everyElement(isNotNull));
    await suite.logout();
  });

  test('copie coupée sur le compte (depuis un autre appareil) : l\'activer ici ne change que cet appareil, et la suite s\'ouvre vite', () async {
    hs.accountData['fr.louis.messagerie.settings'] = {'localCopy': false};
    SharedPreferences.setMockInitialValues({});
    hs.addRoom('!a:test.local', protocol: 'whatsapp', people: {_loic: 'Loïc Martin'}, messages: [(_loic, 'salut')]);
    await store.restore();
    await store.login(hs.url, 'moi', 'pw');
    for (var i = 0; i < 100 && store.syncCount == 0; i++) {
      await Future.delayed(const Duration(milliseconds: 20));
    }
    store.settings.localCopy = false;
    expect(store.localCopy, false);
    hs.requests.clear();
    await store.setLocalCopy(true);
    expect(store.localCopy, true);
    expect(store.settings.localCopy, false);
    expect(hs.requests.where((r) => r.contains('account_data')), isEmpty);
    expect(complet().existsSync(), true, reason: 'copie écrite tout de suite');
    final suite = AppStore();
    await suite.restoreHome();
    expect(suite.localCopy, true);
    expect(suite.contacts().map((c) => c.name), ['Loïc Martin']);
    await suite.logout();
  });

  test('couper la copie ici efface tout de suite les conversations de cet appareil, sans toucher aux autres', () async {
    await LocalCache.save(_copie());
    await store.restore();
    hs.requests.clear();
    await store.setLocalCopy(false);
    expect(store.settings.localCopy, true);
    expect(hs.requests.where((r) => r.contains('account_data')), isEmpty);
    expect(instantane().existsSync(), false);
    expect(jsonDecode(complet().readAsStringSync())['rooms'], isEmpty);
    expect(store.contacts().length, 2);
  });

  test('un enregistrement déjà parti ne remet pas les conversations après la coupure', () async {
    final avant = LocalCache.save(_copie(messages: 2000));
    await LocalCache.save({'user': FakeMatrix.me, 'settings': <String, dynamic>{}, 'rooms': const []});
    await avant;
    expect(jsonDecode(complet().readAsStringSync())['rooms'], isEmpty);
    expect(instantane().existsSync(), false);
    final encore = LocalCache.save(_copie(messages: 2000));
    await LocalCache.clear();
    await encore;
    expect(complet().existsSync(), false);
    expect(instantane().existsSync(), false);
  });

  testWidgets('chargement : la copie coupée est expliquée et s\'active d\'une touche', (tester) async {
    global.store.settings.localCopy = false;
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: LoadingConversations())));
    expect(find.text('Chargement de tes conversations…'), findsOneWidget);
    await tester.tap(find.text('Garder une copie ici'));
    await tester.pump();
    await tester.pump();
    expect(global.store.localCopy, true);
    expect(find.text('Garder une copie ici'), findsNothing);
    global.store.settings.localCopy = true;
  });

  testWidgets('chargement : rien de plus quand la copie est active', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: LoadingConversations())));
    expect(find.text('Garder une copie ici'), findsNothing);
  });

  test('pas connecté : écran de connexion tout de suite', () async {
    SharedPreferences.setMockInitialValues({});
    await store.restoreHome();
    expect(store.restoring, false);
    expect(store.loggedIn, false);
    await store.completeRestore();
    expect(store.complete, true);
  });

  test('durées d\'ouverture : comptées depuis l\'appui sur l\'icône, même très longues', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('fr.louis.messagerie/snap'), (c) async => c.method == 'sinceOpen' ? 18000 : null);
    expect(await Startup.lastText(), null);
    Startup.begin();
    Startup.mark('accueil');
    await Startup.saveHome();
    expect(await Startup.lastText(), 'Dernière ouverture : conversations en 18,0 s');
    Startup.mark('synchro');
    await Startup.finish();
    debugDefaultTargetPlatformOverride = null;
    expect(await Startup.lastText(), 'Dernière ouverture : conversations en 18,0 s, messages à jour en 18,0 s');
  });

  testWidgets('la vraie ouverture : accueil affiché même si les notifications ne répondent jamais', (tester) async {
    final m = tester.binding.defaultBinaryMessenger;
    // module des notifications bloqué : il ne répond jamais
    m.setMockMethodCallHandler(const MethodChannel('dexterous.com/flutter/local_notifications'), (_) => Completer<Object?>().future);
    for (final ch in const ['com.llfbandit.record/messages', 'flutter_foreground_task/methods', 'fr.louis.messagerie/snap']) {
      m.setMockMethodCallHandler(MethodChannel(ch), (c) async => null);
    }
    HttpOverrides.global = null;
    await tester.runAsync(() async {
      await LocalCache.save(_copie());
      await app.main();
    });
    await tester.pump();
    expect(find.text('Loïc Martin'), findsOneWidget);
    expect(find.text('Jason'), findsOneWidget);
    // main() tourne en temps réel : 1 s d'attente au plus (aucune image dessinée ici), puis la copie complète
    for (var i = 0; i < 40 && !global.store.complete; i++) {
      await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 100)));
      await tester.pump();
    }
    expect(global.store.complete, true);
    expect(global.store.rooms['!a:test.local']!.timeline.length, 30);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 1));
    await tester.runAsync(global.store.logout);
    await tester.pump(const Duration(minutes: 1));
  });
}
