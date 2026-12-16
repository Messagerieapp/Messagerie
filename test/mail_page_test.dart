import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:messagerie/core/app.dart';
import 'package:messagerie/features/mail/mail_page.dart';
import 'package:messagerie/features/notifications/notifications.dart' show appNavigatorKey;
import 'package:messagerie/main.dart' show MouseBackButton;

void main() {
  testWidgets('onglet E-mails : pastilles des dossiers visibles, la page se dessine (2.10.4 : tout vide sur PC)', (t) async {
    store.mailConfig = {
      'accounts': [
        {'email': 'test@example.org', 'password': 'x', 'imapHost': '127.0.0.1', 'imapPort': 1, 'label': 'Test'},
      ],
    };
    await t.binding.setSurfaceSize(const Size(1400, 900));
    await t.pumpWidget(const MaterialApp(home: MailPage()));
    await t.runAsync(() => Future<void>.delayed(const Duration(seconds: 2)));
    await t.pump();
    expect(t.takeException(), isNull);
    for (final label in ['Réception', 'Envoyés', 'Brouillons', 'Spam', 'Corbeille', 'test']) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    // boîte injoignable : un message clair, pas une page vide
    expect(find.textContaining('Connexion impossible'), findsOneWidget);
  });
  testWidgets('bouton « page précédente » de la souris : écran précédent, puis Réception depuis un dossier', (t) async {
    store.mailConfig = {
      'accounts': [
        {'email': 'test@example.org', 'password': 'x', 'imapHost': '127.0.0.1', 'imapPort': 1, 'label': 'Test'},
      ],
    };
    await t.binding.setSurfaceSize(const Size(1400, 900));
    await t.pumpWidget(
      MaterialApp(
        navigatorKey: appNavigatorKey,
        builder: (context, child) => MouseBackButton(child: child!),
        home: const MailPage(),
      ),
    );
    await t.runAsync(() => Future<void>.delayed(const Duration(seconds: 1)));
    await t.pump();
    Future<void> back() async {
      final g = await t.createGesture(kind: PointerDeviceKind.mouse, buttons: kBackMouseButton);
      await g.down(const Offset(700, 600));
      await g.up();
      await t.pumpAndSettle();
    }

    // dossier « Envoyés » puis retour : Réception
    await t.tap(find.text('Envoyés'));
    await t.pump();
    expect(find.text('Envoyés'), findsNWidgets(2)); // titre + pastille
    await back();
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await t.pump();
    expect(find.text('Envoyés'), findsOneWidget);
    // page ouverte par-dessus : le bouton la referme
    appNavigatorKey.currentState!.push(MaterialPageRoute(builder: (_) => const Scaffold(body: Text('Lecture'))));
    await t.pumpAndSettle();
    expect(find.text('Lecture'), findsOneWidget);
    await back();
    expect(find.text('Lecture'), findsNothing);
  });
}
