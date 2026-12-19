// Partage d'une publication / annonce / vidéo Facebook dans Messenger : la passerelle l'envoie en photo
// (ou vidéo) avec le lien en légende. L'appli doit en faire une carte comme Messenger, et garder le texte à part.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:messagerie/core/models.dart';
import 'package:messagerie/core/store.dart';
import 'package:messagerie/features/chat/link_preview.dart';
import 'package:messagerie/features/chat/message_bubble.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_matrix.dart';

void main() {
  const url = 'https://www.facebook.com/share/AbCdEf123/';

  test('partage Facebook reçu : lien et titre à part, légende = texte écrit', () async {
    HttpOverrides.global = null; // vrai faux serveur local
    SharedPreferences.setMockInitialValues({});
    final hs = await FakeMatrix().start();
    const ami = '@meta_1002:test.local';
    hs.addRoom('!fb:test.local', protocol: 'meta', people: {ami: 'Alex'}, messages: [(ami, 'Salut')]);
    final s = AppStore();
    await s.login(hs.url, 'moi', 'pw');
    for (var i = 0; i < 100 && !s.initialSyncDone; i++) {
      await Future.delayed(const Duration(milliseconds: 30));
    }
    hs.pushEvent('!fb:test.local', {
      'type': 'm.room.message',
      'event_id': r'$share1',
      'sender': FakeMatrix.me,
      'content': {
        'msgtype': 'm.image',
        'body': '$url\n\nÇa te dit, une petite maison de vacances ?',
        'filename': 'image.jpg',
        'url': 'mxc://test.local/maison',
        'info': {'mimetype': 'image/jpeg', 'w': 1080, 'h': 1080},
        'external_url': url,
        'com.beeper.meta.full_post_title': 'Maison 8 pièces avec jardin',
        'com.beeper.meta.caption_body_text': '320 000 € · Bord de mer',
      },
    });
    Msg? m;
    for (var i = 0; i < 100 && m == null; i++) {
      await Future.delayed(const Duration(milliseconds: 30));
      m = s.rooms['!fb:test.local']?.timeline.where((e) => e.eventId == r'$share1').firstOrNull;
    }
    expect(m, isNotNull);
    expect(m!.preview?['share'], url);
    expect(m.preview?['title'], 'Maison 8 pièces avec jardin');
    expect(m.caption, 'Ça te dit, une petite maison de vacances ?');
    expect(m.body, '🔗 Maison 8 pièces avec jardin');
    expect(sharedUrlOf(m), url);
    await s.logout();
    await hs.stop();
  });

  test('ancien message en mémoire : reconnu par la légende qui commence par le lien', () {
    final m = Msg(
        eventId: 'e', roomId: 'r', sender: 'x', ts: 0, body: '📷 Photo', msgtype: 'm.image', mine: true,
        mxc: 'mxc://a/b', caption: '$url\n\nCoucou');
    expect(sharedUrlOf(m), url);
    expect(sharedTextOf(m, url), 'Coucou');
    final photo = Msg(
        eventId: 'e', roomId: 'r', sender: 'x', ts: 0, body: '📷 Photo', msgtype: 'm.image', mine: true,
        mxc: 'mxc://a/b', caption: 'Belle vue ! https://x.fr');
    expect(sharedUrlOf(photo), isNull);
    expect(shareSourceLabel('https://www.facebook.com/marketplace/item/123'), 'Marketplace');
    expect(shareSourceLabel(url), 'facebook.com');
  });

  testWidgets('carte façon Messenger (capture)', (tester) async {
    final key = GlobalKey();
    final m = Msg(
        eventId: 'e', roomId: '!fb', sender: 'x', ts: DateTime(2026, 12, 19, 0, 30).millisecondsSinceEpoch,
        body: '🔗 Maison', msgtype: 'm.image', mine: true, mxc: 'mxc://a/b', width: 1080, height: 1080,
        caption: 'Ça te dit, une petite maison de vacances ?',
        preview: {'share': url, 'title': 'Maison 8 pièces avec jardin', 'desc': '320 000 € · Bord de mer'});
    tester.view.physicalSize = const Size(400, 700);
    tester.view.devicePixelRatio = 1;
    await tester.pumpWidget(RepaintBoundary(
      key: key,
      child: MaterialApp(
        theme: ThemeData(brightness: Brightness.dark),
        home: Scaffold(
          body: Align(
              alignment: Alignment.topRight,
              child: MessageBubble(msg: m, room: RoomInfo('!fb'), network: Network.messenger)),
        ),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Maison 8 pièces avec jardin'), findsOneWidget);
    expect(find.text('facebook.com'), findsOneWidget);
    expect(find.textContaining(url), findsNothing);
    if (Platform.environment['CAPTURES'] != null) {
      await tester.runAsync(() async {
        final b = key.currentContext!.findRenderObject() as RenderRepaintBoundary;
        final img = await b.toImage(pixelRatio: 1);
        final png = await img.toByteData(format: ui.ImageByteFormat.png);
        File('build/captures/partage_facebook.png')
          ..createSync(recursive: true)
          ..writeAsBytesSync(png!.buffer.asUint8List());
      });
    }
  });

  testWidgets('vidéo partagée : ▶ lue ici, bandeau du titre = Facebook', (tester) async {
    final m = Msg(
        eventId: 'v', roomId: '!fb', sender: 'x', ts: 0, body: '🎬 Vidéo', msgtype: 'm.video', mine: false,
        mxc: 'mxc://a/v', caption: 'Regarde ça',
        preview: {'share': 'https://www.facebook.com/share/v/AbC/', 'title': 'Recette du jour'});
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: MessageBubble(msg: m, room: RoomInfo('!fb'), network: Network.messenger))));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Recette du jour'), findsOneWidget);
    expect(find.byIcon(Icons.play_arrow_rounded), findsOneWidget);
    expect(find.text('facebook.com'), findsOneWidget);
    expect(find.text('Regarde ça'), findsOneWidget);
  });
}
