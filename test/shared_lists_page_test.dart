import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:messagerie/features/cloud/cloud_store.dart';
import 'package:messagerie/features/cloud/lists_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Page d'une liste partagée (affichage seul, sans serveur). Noms inventés.
void main() {
  const marie = '@marie:test.local';
  const room = '!liste:test.local';
  Map<String, dynamic> ev(String type, String key, Map<String, dynamic> content, {String sender = marie}) =>
      {'type': type, 'state_key': key, 'sender': sender, 'origin_server_ts': 1000, 'content': content};

  testWidgets('page d\'une liste partagée : noms sous les articles, bouton Personnes, sans erreur d\'affichage', (t) async {
    SharedPreferences.setMockInitialValues({});
    final l = buildSharedList(room, [
      ev('fr.louis.messagerie.list.meta', '', {'title': 'Courses'}),
      ev('m.room.member', marie, {'membership': 'join', 'displayname': 'Marie'}, sender: marie),
      ev('fr.louis.messagerie.list.item', 'a', {'t': 'Lait', 'o': 1, 'by': marie}, sender: marie),
      ev('fr.louis.messagerie.list.item', 'b', {'t': 'Pain', 'o': 2, 'd': true, 'dby': marie, 'dat': 1000}, sender: marie),
    ]);
    await t.pumpWidget(MaterialApp(home: ListPage(list: l)));
    await t.pump();
    expect(find.text('Ajouté par Marie'), findsOneWidget);
    expect(find.textContaining('Coché par Marie'), findsOneWidget);
    expect(find.byTooltip('Personnes de la liste'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

}
