import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:messagerie/core/app.dart';
import 'package:messagerie/core/matrix_api.dart';
import 'package:messagerie/features/onboarding/members_page.dart';

class _Api extends MatrixApi {
  _Api() : super('http://exemple.invalid', accessToken: 'x', userId: '@alice:test.local');
  final done = <String>[];
  bool locked = false;

  @override
  Future<List<Map<String, dynamic>>> listUsers() async => [
        {'name': '@messagerie:test.local', 'displayname': 'Messagerie'},
        {'name': '@marie:test.local', 'displayname': 'Marie', 'locked': locked, 'creation_ts': 1796000000000},
        {'name': '@alice:test.local', 'displayname': 'Alice', 'admin': true},
      ];
  @override
  Future<void> lockUser(String user, bool l) async {
    locked = l;
    done.add('lock $user $l');
  }

  @override
  Future<void> deleteUser(String user) async => done.add('delete $user');
}

/// Page « Personnes » : liste, blocage et suppression protégée. Noms inventés.
void main() {
  testWidgets('voir, bloquer, supprimer (en retapant l\'identifiant)', (t) async {
    final api = _Api();
    store.api = api;
    await t.pumpWidget(const MaterialApp(home: MembersPage()));
    await t.pumpAndSettle();
    expect(find.textContaining('2 comptes'), findsOneWidget);
    expect(find.text('alice · Administrateur'), findsOneWidget);
    expect(find.text('marie · Jamais connecté'), findsOneWidget);

    // ni moi ni le compte technique ne peuvent être supprimés par erreur
    await t.tap(find.text('Alice'));
    await t.tap(find.text('Messagerie'));
    await t.pumpAndSettle();
    expect(find.text('Supprimer le compte'), findsNothing);

    await t.tap(find.text('Marie'));
    await t.pumpAndSettle();
    await t.tap(find.text('Bloquer le compte'));
    await t.pumpAndSettle();
    await t.tap(find.text('Bloquer'));
    await t.pumpAndSettle();
    expect(api.done, ['lock @marie:test.local true']);
    expect(find.text('marie · Bloqué'), findsOneWidget);

    await t.tap(find.text('Marie'));
    await t.pumpAndSettle();
    expect(find.text('Débloquer le compte'), findsOneWidget);
    await t.tap(find.text('Supprimer le compte'));
    await t.pumpAndSettle();
    await t.tap(find.text('Supprimer'));
    await t.pumpAndSettle();
    expect(api.done.length, 1, reason: 'bouton inactif tant que l\'identifiant n\'est pas retapé');
    await t.enterText(find.byType(TextField), 'marie');
    await t.pump();
    await t.tap(find.text('Supprimer'));
    await t.pumpAndSettle();
    expect(api.done.last, 'delete @marie:test.local');
  });
}
