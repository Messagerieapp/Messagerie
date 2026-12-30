import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:messagerie/core/matrix_api.dart';
import 'package:messagerie/features/auth/recovery.dart';

// À lancer aussi dans un navigateur (flutter test --platform chrome) : en JavaScript, 1 << 32 vaut 0
// et Random.nextInt(0) lève une erreur, d'où l'écran gris de « Mot de passe oublié » sur le web (2.10.27).
void main() {
  test('clientSecret : accepté par le serveur, différent à chaque fois', () {
    final secrets = [for (var i = 0; i < 200; i++) MatrixApi.clientSecret()];
    expect(secrets.toSet().length, 200);
    for (final s in secrets) {
      expect(s, matches(RegExp(r'^[0-9a-zA-Z.=_-]{32,255}$')));
    }
  });

  testWidgets('« Mot de passe oublié » s\'affiche', (t) async {
    await t.pumpWidget(const MaterialApp(home: ForgotPasswordPage(homeserver: 'https://exemple.invalid')));
    expect(t.takeException(), isNull);
    expect(find.text('Recevoir le lien'), findsOneWidget);
  });
}

