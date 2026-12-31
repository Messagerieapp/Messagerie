import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:messagerie/core/app.dart';
import 'package:messagerie/features/chat/composer.dart';
import 'package:messagerie/features/desktop/safe_backspace.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// PC : la touche Effacer n'enlève jamais tout le message.
void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  const long = 'Bonjour, je voulais te dire que demain on part de bonne heure et que le train ne nous attendra pas du tout';
  final combos = <String, List<LogicalKeyboardKey>>{
    'seule': [],
    'maj': [LogicalKeyboardKey.shiftLeft],
    'ctrl': [LogicalKeyboardKey.controlLeft],
    'alt': [LogicalKeyboardKey.altLeft],
    'altgr': [LogicalKeyboardKey.altRight],
    'altgr+ctrl': [LogicalKeyboardKey.controlLeft, LogicalKeyboardKey.altRight],
    'maj+alt': [LogicalKeyboardKey.shiftLeft, LogicalKeyboardKey.altLeft],
  };
  for (final e in combos.entries) {
    for (final text in ['Bonjour toi', long]) {
      testWidgets('Effacer ${e.key} ${text.length}', (t) async {
        final room = RoomInfo('!r');
        final c = Contact('k', 'Moi')..rooms.add(room);
        await t.pumpWidget(MaterialApp(
            builder: (_, child) => SafeBackspace(child: child!),
            home: Scaffold(
                body: Composer(
                    contact: c,
                    sendRoom: room,
                    onSendRoomChanged: (_) {},
                    replyTo: null,
                    onCancelReply: () {},
                    roomLabel: (_) => 'x'))));
        await t.enterText(find.byType(TextField), text);
        await t.pump();
        for (final k in e.value) {
          await t.sendKeyDownEvent(k);
        }
        await t.sendKeyEvent(LogicalKeyboardKey.backspace);
        await t.pump();
        for (final k in e.value) {
          await t.sendKeyUpEvent(k);
        }
        final left = t.widget<TextField>(find.byType(TextField)).controller!.text;
        final words = text.substring(0, text.lastIndexOf(' ') + 1);
        expect(left, switch (e.key) {
          'ctrl' => words, // Ctrl + Effacer : le dernier mot, comme partout sur Windows
          'altgr+ctrl' => text,
          _ => text.substring(0, text.length - 1),
        });
        await t.pumpWidget(const SizedBox());
        await t.pump(const Duration(seconds: 6));
      }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
    }
  }
}
