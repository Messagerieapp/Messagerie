import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:messagerie/core/app.dart';
import 'package:messagerie/features/mail/mail_page.dart';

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
}
