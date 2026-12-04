// Captures d'écran des écrans principaux (clair/sombre, téléphone/PC), avec de fausses données.
// Lancées par le contrôle de la nuit : CAPTURES=1 flutter test test/captures_test.dart
// Les images arrivent dans build/captures/ ; Claude les regarde pour repérer les bugs visuels
// (texte coupé, chevauchements, couleurs illisibles, éléments mal alignés). Ignoré dans un « flutter test » normal.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:messagerie/core/app.dart';
import 'package:messagerie/features/chat/conversation.dart';
import 'package:messagerie/features/notifications/notifications.dart';
import 'package:messagerie/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_matrix.dart';

final _on = Platform.environment['CAPTURES'] != null;

Future<void> _fonts() async {
  // polices fournies avec Flutter (le banc de test affiche sinon des carrés à la place du texte)
  final exe = Platform.resolvedExecutable;
  final root = Platform.environment['FLUTTER_ROOT'] ??
      (exe.contains('/bin/cache/') ? exe.substring(0, exe.indexOf('/bin/cache/')) : '../flutter');
  final dir = '$root/bin/cache/artifacts/material_fonts';
  Future<void> load(String family, List<String> files) async {
    final l = FontLoader(family);
    for (final f in files) {
      final file = File('$dir/$f');
      if (file.existsSync()) l.addFont(Future.value(ByteData.sublistView(file.readAsBytesSync())));
    }
    await l.load();
  }

  await load('Roboto', ['Roboto-Regular.ttf', 'Roboto-Medium.ttf', 'Roboto-Bold.ttf']);
  await load('MaterialIcons', ['MaterialIcons-Regular.otf']);
}

void main() {
  const loic = '@whatsapp_33611111111:test.local';
  const jason = '@whatsapp_33633333333:test.local';
  const donovan = '@meta_1002:test.local';
  late FakeMatrix hs;
  final key = GlobalKey();

  Future<void> shot(WidgetTester tester, String name) async {
    await tester.pump(const Duration(milliseconds: 300));
    await tester.runAsync(() async {
      final b = key.currentContext!.findRenderObject() as RenderRepaintBoundary;
      final img = await b.toImage(pixelRatio: 1);
      final png = await img.toByteData(format: ui.ImageByteFormat.png);
      final f = File('build/captures/$name.png')..createSync(recursive: true);
      f.writeAsBytesSync(png!.buffer.asUint8List());
    });
  }

  for (final dark in [false, true]) {
    for (final size in [const Size(400, 860), const Size(1280, 800)]) {
      final label = '${size.width < 600 ? 'telephone' : 'pc'}_${dark ? 'sombre' : 'clair'}';
      testWidgets('captures $label', (tester) async {
        HttpOverrides.global = null; // vrai faux serveur local (le banc de test bloque le réseau par défaut)
        await _fonts();
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.platformBrightnessTestValue = dark ? Brightness.dark : Brightness.light;
        await tester.runAsync(() async {
          SharedPreferences.setMockInitialValues({});
          hs = await FakeMatrix().start();
          hs.addRoom('!wa:test.local',
              protocol: 'whatsapp',
              people: {loic: 'Loïc Martin'},
              messages: [
                (loic, 'Salut ! Tu viens ce soir ? On se retrouve vers 20 h devant le cinéma, avec Julie et les enfants'),
                (FakeMatrix.me, 'Oui avec plaisir 😊'),
                (loic, 'Super, à tout à l\'heure'),
              ],
              unread: 1);
          hs.addRoom('!grp:test.local',
              protocol: 'whatsapp',
              name: 'Foot du jeudi',
              people: {jason: 'Jason', donovan: 'Donovan Slaski'},
              messages: [(jason, 'Qui vient jeudi ?'), (donovan, 'Moi, et je ramène le ballon')]);
          await store.restore();
          await store.login(hs.url, 'moi', 'pw');
          for (var i = 0; i < 100 && !store.initialSyncDone; i++) {
            await Future.delayed(const Duration(milliseconds: 30));
          }
          for (var i = 0; i < 100 && store.contacts().length < 2; i++) {
            await Future.delayed(const Duration(milliseconds: 30));
          }
          // ignore: avoid_print
          print('contacts: ${store.contacts().map((c) => c.name).toList()} sync=${store.initialSyncDone}');
        });
        await tester.pumpWidget(RepaintBoundary(key: key, child: const MessagerieApp()));
        await tester.pump(const Duration(seconds: 1));
        await shot(tester, '${label}_accueil');

        final loicKey = store.contacts().firstWhere((c) => c.name.startsWith('Loïc')).key;
        appNavigatorKey.currentState!.push(MaterialPageRoute(
            builder: (_) => ConversationView(contactKey: loicKey, onKeyChanged: (_) {}, standalone: true)));
        await tester.pump(const Duration(seconds: 1));
        await shot(tester, '${label}_conversation');

        await tester.runAsync(() async {
          await store.logout();
          await hs.stop();
        });
        await tester.pumpWidget(const SizedBox());
        tester.view.reset();
      }, skip: !_on);
    }
  }
}
