import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:messagerie/core/app.dart';
import 'package:messagerie/features/chat/message_actions.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Appui long sur un message → copier tout, ou seulement une partie.
void main() {
  String? copied;
  setUp(() {
    copied = null;
    SharedPreferences.setMockInitialValues({});
  });

  Msg msg({String body = 'Rendez-vous demain 14h au 12 rue des Lilas', String type = 'm.text', String? caption}) =>
      Msg(eventId: '\$e1', roomId: '!r', sender: '@moi:x', ts: 1766142060000, body: body, msgtype: type, mine: true, caption: caption);

  Future<void> open(WidgetTester t, Msg m) async {
    t.view.physicalSize = const Size(1280, 2856);
    t.view.devicePixelRatio = 3.1;
    addTearDown(t.view.reset);
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (c) async {
      if (c.method == 'Clipboard.setData') copied = (c.arguments as Map)['text'] as String;
      return null;
    });
    await t.pumpWidget(MaterialApp(
      home: Builder(
        builder: (c) => Scaffold(
          body: TextButton(
            onPressed: () => showMessageActions(c, msg: m, network: Network.values.first, onReply: () {}),
            child: const Text('ouvrir'),
          ),
        ),
      ),
    ));
    await t.tap(find.text('ouvrir'));
    await t.pumpAndSettle();
  }

  testWidgets('Copier tout', (t) async {
    await open(t, msg());
    await t.tap(find.text('Copier tout'));
    await t.pumpAndSettle();
    expect(copied, 'Rendez-vous demain 14h au 12 rue des Lilas');
  });

  testWidgets('Copier une partie : appui long sur un mot, puis le bouton', (t) async {
    await open(t, msg());
    await t.tap(find.text('Copier une partie…'));
    await t.pumpAndSettle();
    expect(find.text('Tout copier'), findsOneWidget);
    final r = t.getRect(find.byType(EditableText));
    await t.longPressAt(r.topLeft + const Offset(30, 12));
    await t.pumpAndSettle();
    await t.tap(find.text('Copier la sélection'));
    await t.pumpAndSettle();
    expect(copied, 'Rendez');
    expect(find.text('Copier une partie'), findsNothing);
  });

  testWidgets('sans sélection, le bouton copie tout ; un très long message tient à l\'écran', (t) async {
    final long = List.generate(300, (i) => 'ligne $i').join('\n');
    await open(t, msg(body: long));
    await t.tap(find.text('Copier une partie…'));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    await t.tap(find.text('Tout copier'));
    await t.pumpAndSettle();
    expect(copied, long);
  });

  testWidgets('photo : la légende se copie ; sans légende, rien à copier', (t) async {
    await open(t, msg(body: 'IMG_1.jpg', type: 'm.image', caption: 'Belle vue'));
    await t.tap(find.text('Copier tout'));
    await t.pumpAndSettle();
    expect(copied, 'Belle vue');
    await open(t, msg(body: 'IMG_1.jpg', type: 'm.image'));
    expect(find.text('Copier tout'), findsNothing);
  });
}
