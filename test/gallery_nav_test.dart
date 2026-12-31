import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:messagerie/core/app.dart';
import 'package:messagerie/features/chat/message_bubble.dart';
import 'package:messagerie/features/media/clipboard_paste.dart';
import 'package:messagerie/features/media/conversation_photos.dart';
import 'package:messagerie/features/media/images.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_matrix.dart';

void main() {
  testWidgets('PC : flèches à l\'écran et au clavier pour passer d\'une photo à l\'autre', (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    await t.pumpWidget(const MaterialApp(home: GalleryPage(mxcs: ['mxc://a/1', 'mxc://a/2', 'mxc://a/3'])));
    await t.pumpAndSettle();
    expect(find.text('1 / 3'), findsOneWidget);
    await t.tap(find.byIcon(Icons.chevron_right_rounded));
    await t.pumpAndSettle();
    expect(find.text('2 / 3'), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await t.pumpAndSettle();
    expect(find.text('3 / 3'), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await t.pumpAndSettle();
    expect(find.text('2 / 3'), findsOneWidget);
    // glisser à la souris
    await t.dragFrom(t.getCenter(find.byType(PageView)), const Offset(-600, 0), kind: PointerDeviceKind.mouse);
    await t.pumpAndSettle();
    expect(find.text('3 / 3'), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });

  group('conversation', () {
    late FakeMatrix hs;
    const wa = '!wa1:test.local', fb = '!fb1:test.local';
    const leo = '@whatsapp_1:test.local', leoFb = '@meta_1:test.local';
    var n = 0;
    Map<String, dynamic> ev(String who, int ts, {String? photo}) => {
      'type': 'm.room.message',
      'event_id': '\$h${n++}',
      'sender': who,
      'origin_server_ts': ts,
      'content': photo == null
          ? {'msgtype': 'm.text', 'body': 'texte'}
          : {'msgtype': 'm.image', 'body': '$photo.jpg', 'url': 'mxc://a/$photo'},
    };
    const t0 = 1700000000000, h = 3600000;

    Future<void> connect() async {
      TestWidgetsFlutterBinding.ensureInitialized();
      HttpOverrides.global = null;
      SharedPreferences.setMockInitialValues({});
      hs = await FakeMatrix().start();
      hs.addRoom(wa, protocol: 'whatsapp', people: {leo: 'Léo Martin'});
      hs.addRoom(fb, protocol: 'facebookgo', people: {leoFb: 'Léo Martin'});
      // un lot de 4 photos à la même seconde, déjà à l'écran
      (hs.rooms[wa]!['timeline'] as Map)['events'] = [for (var i = 1; i <= 4; i++) ev(leo, t0 + 100 * h, photo: 'lot$i')];
      // avant : beaucoup de texte, avec quelques photos perdues au milieu
      hs.history[wa] = [
        for (var i = 1; i <= 60; i++) ev(leo, t0 + (100 - i) * h, photo: i % 5 == 0 ? 'wa$i' : null),
      ];
      hs.history[fb] = [ev(leoFb, t0 + 93 * h, photo: 'fb7'), ev(leoFb, t0 + 42 * h, photo: 'fb58')];
      await store.login(hs.url, 'moi', 'pw');
      for (var i = 0; i < 200 && !(store.rooms.containsKey(fb) && store.rooms[wa]!.timeline.length == 4); i++) {
        await Future.delayed(const Duration(milliseconds: 20));
      }
    }

    testWidgets('pile : ouvre la 1re photo, puis remonte à toutes les photos plus anciennes', (t) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      await t.runAsync(connect);
      final lot = store.rooms[wa]!.timeline;
      expect(lot.map((m) => m.mxc), ['mxc://a/lot1', 'mxc://a/lot2', 'mxc://a/lot3', 'mxc://a/lot4']);
      final c = store.contacts(includeTrash: true).firstWhere((c) => c.rooms.any((r) => r.id == wa));
      expect(c.rooms.length, 2, reason: 'WhatsApp et Messenger réunis');

      // les deux réseaux dans l'ordre, sans trou ni doublon, jusqu'au bout
      await t.runAsync(() async {
        final p = ConversationPhotos.around(lot.first)!;
        while (await p.more()) {}
        expect(p.hasMore, false);
        expect(p.items.map((m) => m.mxc!.substring(8)), [
          'lot4', 'lot3', 'lot2', 'lot1', 'wa5', 'fb7', //
          for (var i = 10; i <= 55; i += 5) 'wa$i',
          'fb58', 'wa60',
        ]);
        expect(p.placeInBatch(3), (1, 4));
        p.dispose();
        // serveur injoignable : rien de perdu, on peut réessayer
        hs.failMessages = true;
        final q = ConversationPhotos.around(lot.first)!;
        expect(await q.more(), false);
        expect((q.items.length, q.hasMore, q.loading), (4, true, false));
        hs.failMessages = false;
        expect(await q.more(), true);
        q.dispose();
      });

      await t.pumpWidget(MaterialApp(home: Scaffold(body: Builder(
        builder: (_) => PhotoPile(photos: lot, maxWidth: 300, fallbackColor: Colors.grey),
      ))));
      await t.tap(find.byType(PhotoPile), warnIfMissed: false);
      Future<void> settle() async {
        for (var i = 0; i < 8; i++) {
          await t.runAsync(() => Future.delayed(const Duration(milliseconds: 15)));
          await t.pump(const Duration(milliseconds: 100));
        }
      }

      await settle();
      expect(find.text('Léo Martin · 1 / 4'), findsOneWidget);
      await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await settle();
      expect(find.text('Léo Martin · 2 / 4'), findsOneWidget);
      await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await settle();
      // glisser vers le passé : les plus anciennes arrivent toutes seules, jusqu'à la toute première
      for (var i = 0; i < 14; i++) {
        await t.dragFrom(t.getCenter(find.byType(PageView)), const Offset(600, 0), kind: PointerDeviceKind.mouse);
        await settle();
      }
      final first = DateTime.fromMillisecondsSinceEpoch(t0 + 40 * h);
      expect(find.text('Léo Martin'), findsOneWidget);
      expect(find.textContaining('${first.day} nov. 2023'), findsOneWidget);
      expect(find.byIcon(Icons.history_rounded), findsNothing);
      debugDefaultTargetPlatformOverride = null;
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 16)); // connexions HTTP gardées ouvertes
      await t.runAsync(() async {
        await store.logout();
        await hs.stop();
      });
    });
  });

  testWidgets('Ctrl+V d\'une capture : Entrée envoie, Échap annule', (t) async {
    final png = Uint8List.fromList(img.encodePng(img.Image(width: 4, height: 4)));
    for (final (key, want) in [
      (LogicalKeyboardKey.enter, true),
      (LogicalKeyboardKey.numpadEnter, true),
      (LogicalKeyboardKey.escape, null),
    ]) {
      bool? got = false;
      await t.pumpWidget(MaterialApp(home: Scaffold(body: Builder(
        builder: (ctx) => Column(children: [
          const TextField(autofocus: true), // la zone d'écriture a le curseur, comme en vrai
          TextButton(onPressed: () async => got = await confirmPaste(ctx, [('image.png', png)], to: 'Léo'), child: const Text('coller')),
        ]),
      ))));
      await t.pump();
      await t.tap(find.text('coller'));
      await t.pumpAndSettle();
      expect(find.text('Envoyer cette image ?'), findsOneWidget);
      await t.sendKeyEvent(key);
      await t.pumpAndSettle();
      expect(find.text('Envoyer cette image ?'), findsNothing);
      expect(got, want);
    }
  });
}
