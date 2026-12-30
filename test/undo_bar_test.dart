import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:messagerie/core/app.dart';
import 'package:messagerie/features/chat/undo_send.dart';

void main() {
  testWidgets('barre « Annuler »', (t) async {
    var undone = 0;
    final h = HeldMsg(
        room: RoomInfo('!x'),
        msg: Msg(eventId: 'local-1', roomId: '!x', sender: 'moi', ts: 0, body: 'a', msgtype: 'm.text', mine: true),
        mentions: const {},
        due: DateTime.now().add(const Duration(seconds: 5)));
    await t.pumpWidget(MaterialApp(home: Scaffold(body: UndoSendBar(held: h, color: Colors.blue, onUndo: () => undone++))));
    expect(find.text('Envoi dans 5 s'), findsOneWidget);
    await t.tap(find.text('Annuler'));
    expect(undone, 1);
    await t.pumpWidget(const SizedBox());
  });
}
