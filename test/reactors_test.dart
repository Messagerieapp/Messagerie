import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:messagerie/core/models.dart';
import 'package:messagerie/features/chat/message_bubble.dart';

void main() {
  testWidgets('Toucher une réaction montre qui a réagi, filtre par emoji', (t) async {
    final room = RoomInfo('!r:x')
      ..displayNames['@bob:x'] = 'Bob'
      ..displayNames['@alice:x'] = 'Alice'
      ..reactions['\$1'] = Reaction('\$m', '👍', '@bob:x')
      ..reactions['\$2'] = Reaction('\$m', '👍', '@alice:x')
      ..reactions['\$3'] = Reaction('\$m', '❤️', '@alice:x');
    final msg = Msg(eventId: '\$m', roomId: room.id, sender: '@bob:x', ts: 0, body: 'salut', msgtype: 'm.text', mine: false);
    await t.pumpWidget(MaterialApp(
      home: Builder(builder: (c) => TextButton(onPressed: () => showReactors(c, room, msg, '👍'), child: const Text('ouvrir'))),
    ));
    await t.tap(find.text('ouvrir'));
    await t.pumpAndSettle();
    expect(find.text('Bob'), findsOneWidget);
    expect(find.text('Alice'), findsOneWidget);
    expect(find.text('Réagis aussi avec :'), findsOneWidget);
    expect(find.text('🙏'), findsOneWidget); // choix habituels proposés en plus de ceux déjà là
    expect(find.byIcon(Icons.add_reaction_outlined), findsOneWidget); // et tous les autres emojis
    await t.tap(find.text('❤️ 1'));
    await t.pumpAndSettle();
    expect(find.text('Bob'), findsNothing);
    expect(find.text('Alice'), findsOneWidget);
    await t.tap(find.text('Tous 3'));
    await t.pumpAndSettle();
    expect(find.text('Alice'), findsNWidgets(2));
    expect(find.text('Réagis aussi avec :'), findsOneWidget);
  });
}
