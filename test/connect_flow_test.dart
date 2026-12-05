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
  test('erreurs Messenger traduites (code refusé, essais restants)', () {
    const pin = 'fi.mau.meta.history_pin';
    const restore = 'fi.mau.meta.history_restore';
    expect(ConnectFlowPage.bridgeErrorText(pin, "Couldn't verify your PIN. Messenger reports 4 attempts remaining."),
        'Code refusé par Messenger : il reste 4 essais.');
    expect(ConnectFlowPage.bridgeErrorText(pin, "Couldn't verify your PIN. Messenger reports 1 attempt remaining."),
        startsWith('Code refusé par Messenger : il reste 1 essai. Si tu'));
    expect(ConnectFlowPage.bridgeErrorText(restore, "Couldn't restore encrypted history: timeout"),
        "Impossible de récupérer l'historique, tu peux passer.");
    expect(ConnectFlowPage.bridgeErrorText(restore, "Couldn't do something new\ndetails"), "Couldn't do something new");
    // texte normal de l'étape : pas d'erreur
    expect(ConnectFlowPage.bridgeErrorText(pin, 'Enter your 6-digit PIN to restore encrypted history'), isNull);
    expect(ConnectFlowPage.bridgeErrorText('autre', "Couldn't verify your PIN."), isNull);
  });

  testWidgets('Messenger : choix de l\'historique en boutons, code PIN numérique', (tester) async {
    HttpOverrides.global = null;
    tester.view.physicalSize = const Size(800, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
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
      for (var i = 0; i < 25; i++) {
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
    // pas de code : bouton visible, envoie un code vide (champ facultatif)
    expect(find.text('Je n\'ai pas de code, passer'), findsOneWidget);
    // Messenger refuse le code : même étape, texte d'erreur → affiché en français, en rouge
    hs.bridgeSteps.insert(0, {
      'type': 'user_input',
      'login_id': 'L1',
      'step_id': 'fi.mau.meta.history_pin',
      'instructions': "Couldn't verify your PIN. Messenger reports 2 attempts remaining.",
      'user_input': {
        'fields': [
          {'type': 'password', 'id': 'password', 'name': 'PIN', 'pattern': r'^[0-9]{6}$'}
        ]
      },
    });
    await tester.enterText(find.byType(TextField), '111111');
    await tester.tap(find.text('Continuer'));
    await settle();
    expect(hs.bridgeAnswers.last, {'password': '111111'});
    expect(find.textContaining('Code refusé par Messenger : il reste 2 essais.'), findsOneWidget);
    expect(find.textContaining('Passer (ne pas risquer'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '123456');
    await tester.tap(find.text('Continuer'));
    await settle();
    expect(hs.bridgeAnswers.last, {'password': '123456'});
    await tester.runAsync(() async {
      await store.logout();
      await hs.stop();
    });
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 5)); // minuteries restantes (toasts, relances)
  });

  testWidgets('Champ obligatoire vide : message visible, jamais un tap muet', (tester) async {
    HttpOverrides.global = null;
    tester.view.physicalSize = const Size(800, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    late FakeMatrix hs;
    await tester.runAsync(() async {
      SharedPreferences.setMockInitialValues({});
      hs = await FakeMatrix().start();
      hs.bridgeSteps.add({
        'type': 'user_input',
        'login_id': 'L2',
        'step_id': 'fi.mau.meta.history_pin',
        'user_input': {
          'fields': [
            {'type': 'password', 'id': 'password', 'name': 'PIN', 'pattern': r'^[0-9]{6}$'}
          ]
        },
      });
      hs.bridgeSteps.add({
        'type': 'user_input',
        'login_id': 'L2',
        'step_id': 'autre',
        'user_input': {
          'fields': [
            {'type': 'username', 'id': 'user', 'name': 'Identifiant'}
          ]
        },
      });
      await store.login(hs.url, 'moi', 'pw');
    });
    await tester.pumpWidget(MaterialApp(home: ConnectFlowPage(bridge: bridges.firstWhere((b) => b.id == 'meta'))));
    Future<void> settle() async {
      for (var i = 0; i < 25; i++) {
        await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
        await tester.pump();
      }
    }

    await settle();
    await tester.tap(find.text('Je n\'ai pas de code, passer'));
    await settle();
    expect(hs.bridgeAnswers.last, {'password': ''});
    // étape suivante : champ obligatoire vide → message sous le champ, rien envoyé
    await tester.tap(find.text('Continuer'));
    await settle();
    expect(find.text('À remplir.'), findsOneWidget);
    expect(hs.bridgeAnswers.length, 1);
    await tester.runAsync(() async {
      await store.logout();
      await hs.stop();
    });
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 5)); // minuteries restantes (toasts, relances)
  });
}
