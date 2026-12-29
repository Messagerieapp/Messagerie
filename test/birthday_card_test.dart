import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:messagerie/core/app.dart';
import 'package:messagerie/features/contacts/contact_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_matrix.dart';

/// Fiche contact → anniversaire tapé à la française → évènement annuel demandé à l'agenda du téléphone.
void main() {
  testWidgets('saisir un anniversaire sur la fiche l\'enregistre et le met dans l\'agenda', (t) async {
    HttpOverrides.global = null; // vrai HTTP vers le faux serveur local
    SharedPreferences.setMockInitialValues({});
    final sent = <Map>[];
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('fr.louis.messagerie/snap'), (c) async {
      if (c.method == 'agendaCanWrite') return true;
      if (c.method == 'agendaBirthday') {
        sent.add(c.arguments as Map);
        return 9;
      }
      return null;
    });
    late FakeMatrix hs;
    await t.runAsync(() async {
      hs = await FakeMatrix().start();
      const p = '@meta_1001:test.local';
      hs.addRoom('!fb1:test.local', protocol: 'meta', people: {p: 'Hélène Test'}, messages: [(p, 'Coucou')]);
      await store.login(hs.url, 'moi', 'pw');
      for (var i = 0; i < 100 && !store.initialSyncDone; i++) {
        await Future.delayed(const Duration(milliseconds: 30));
      }
    });
    final key = store.contacts().firstWhere((c) => c.name == 'Hélène Test').key;
    t.view.physicalSize = const Size(1000, 3000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(home: ContactPage(contactKey: key, onKeyChanged: (_) {})));
    await t.tap(find.text('Modifier'));
    await t.pump();
    final field = find.widgetWithText(TextField, 'Anniversaire (jour/mois/année)');

    await t.enterText(field, '31/02/1990');
    await t.tap(find.text('OK'));
    await t.pump();
    expect(find.textContaining('Date à vérifier'), findsOneWidget);
    expect(sent, isEmpty);

    await t.enterText(field, '12/05/1990');
    await t.runAsync(() async {
      await t.tap(find.text('OK'));
      for (var i = 0; i < 60 && sent.isEmpty; i++) {
        await Future.delayed(const Duration(milliseconds: 50));
      }
    });
    await t.pump();
    expect(store.cardOf(key)['birthday'], '1990-05-12');
    expect(sent.single['title'], 'Anniversaire de Hélène Test');
    expect(find.textContaining('12 mai 1990'), findsOneWidget);

    await t.pump(const Duration(seconds: 6));
    await t.runAsync(() async {
      await store.logout();
      await hs.stop();
    });
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
  });
}
