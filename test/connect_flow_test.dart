// Connexion Messenger avec récupération de l'historique chiffré (e2ee_backfill) :
// le choix « restore / skip » s'affiche en boutons, le code PIN à 6 chiffres au clavier numérique.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:messagerie/core/app.dart';
import 'package:messagerie/features/networks/networks_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_matrix.dart';

void main() {
  testWidgets('Messenger : choix de l\'historique en boutons, code PIN numérique', (tester) async {
    HttpOverrides.global = null;
    late FakeMatrix hs;
    await tester.runAsync(() async {
      SharedPreferences.setMockInitialValues({});
      hs = await FakeMatrix().start();
      hs.bridgeSteps.addAll([
        {
          'type': 'user_input',
          'login_id': 'L1',
          'step_id': 'fi.mau.meta.history_restore',
          'instructions': 'Restore history?',
          'user_input': {
            'fields': [
              {
                'type': 'select',
                'id': 'history',
                'name': 'History',
                'options': [
                  {'value': 'restore', 'label': 'Restore history'},
                  {'value': 'skip', 'label': 'Skip'},
                ],
              }
            ]
          },
        },
        {
          'type': 'user_input',
          'login_id': 'L1',
          'step_id': 'fi.mau.meta.history_pin',
          'user_input': {
            'fields': [
              {'type': 'password', 'id': 'password', 'name': 'PIN', 'pattern': r'^[0-9]{6}$'}
            ]
          },
        },
      ]);
      await store.login(hs.url, 'moi', 'pw');
    });
    final meta = bridges.firstWhere((b) => b.id == 'meta');
    await tester.pumpWidget(MaterialApp(home: ConnectFlowPage(bridge: meta)));
    Future<void> settle() async {
      for (var i = 0; i < 10; i++) {
        await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
        await tester.pump();
      }
    }

    await settle();
    // le choix est en boutons, « Récupérer » mis en avant, pas de champ texte
    expect(find.widgetWithText(FilledButton, 'Récupérer mon historique'), findsOneWidget);
    expect(find.widgetWithText(OutlinedButton, 'Passer'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    await tester.tap(find.text('Récupérer mon historique'));
    await settle();
    expect(hs.bridgeAnswers.last, {'history': 'restore'});

    // code PIN : clavier numérique, 6 chiffres
    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.keyboardType, TextInputType.number);
    expect(field.maxLength, 6);
    expect(find.textContaining('stockage sécurisé Messenger'), findsWidgets);
    await tester.enterText(find.byType(TextField), '12a');
    await tester.tap(find.text('Continuer'));
    await settle();
    expect(find.text('Il faut exactement 6 chiffres.'), findsOneWidget);
    expect(hs.bridgeAnswers.length, 1);
    await tester.enterText(find.byType(TextField), '123456');
    await tester.tap(find.text('Continuer'));
    await settle();
    expect(hs.bridgeAnswers.last, {'password': '123456'});
    await tester.runAsync(() async {
      await store.logout();
      await hs.stop();
    });
  });
}
