import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:messagerie/core/app.dart';
import 'package:messagerie/features/chat/message_actions.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Appui long sur un message, sur un téléphone avec grande police :
/// tout tient à l'écran, et les réactions sont tout en bas, sous « Supprimer », à portée du pouce.
void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('réactions en bas, Supprimer visible en entier', (t) async {
    t.view.physicalSize = const Size(1280, 2856);
    t.view.devicePixelRatio = 3.1;
    addTearDown(t.view.reset);
    final msg = Msg(eventId: '\$e1', roomId: '!r', sender: '@moi:x', ts: DateTime(2026, 12, 19, 11, 41).millisecondsSinceEpoch, body: 'Salut', msgtype: 'm.text', mine: true);
    await t.pumpWidget(MaterialApp(
      builder: (c, child) => MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: const TextScaler.linear(1.3)), child: child!),
      home: Builder(
        builder: (c) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () => showMessageActions(c, msg: msg, network: Network.values.first, onReply: () {}),
              child: const Text('ouvrir'),
            ),
          ),
        ),
      ),
    ));
    await t.tap(find.text('ouvrir'));
    await t.pumpAndSettle();
    final screen = t.view.physicalSize / t.view.devicePixelRatio;
    final del = t.getRect(find.text('Supprimer'));
    final heart = t.getRect(find.text('❤️'));
    expect(t.takeException(), isNull);
    expect(del.bottom, lessThan(screen.height - 20), reason: 'Supprimer pas coupé par le bas');
    expect(heart.top, greaterThan(del.bottom), reason: 'réactions sous les actions');
    expect(heart.center.dy, greaterThan(screen.height * 0.75), reason: 'réactions dans le bas de l\'écran');
    // le bouton + ouvre les emojis à la place des actions, la croix ramène les actions
    await t.tap(find.byTooltip('Plus d\'emojis'));
    await t.pumpAndSettle();
    expect(find.text('Supprimer'), findsNothing);
    await t.tap(find.byTooltip('Revenir aux actions'));
    await t.pumpAndSettle();
    expect(find.text('Supprimer'), findsOneWidget);
  });
}
