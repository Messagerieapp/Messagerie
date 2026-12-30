import 'package:flutter/rendering.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:messagerie/core/app.dart';
import 'package:messagerie/features/chat/message_bubble.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Appui long sur les lettres = sélection dans la bulle ; à côté = menu des actions.
void main() {
  String? copied;
  late int menu, heart, reply;
  late StateSetter refresh;
  setUp(() {
    copied = null;
    menu = heart = reply = 0;
    SharedPreferences.setMockInitialValues({});
  });

  const body = 'Niquel, je cherchais quelqu\'un pour ma voiture xD';

  Future<void> show(WidgetTester t, {String text = body, bool mine = false}) async {
    t.view.physicalSize = const Size(1280, 2856);
    t.view.devicePixelRatio = 3.1;
    addTearDown(t.view.reset);
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (c) async {
      if (c.method == 'Clipboard.setData') copied = (c.arguments as Map)['text'] as String;
      if (c.method == 'Clipboard.hasStrings') return {'value': false};
      return null;
    });
    final m = Msg(eventId: '\$e1', roomId: '!r', sender: '@d:x', ts: 1766142060000, body: text, msgtype: 'm.text', mine: mine);
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Column(children: [
          const SizedBox(height: 200),
          StatefulBuilder(builder: (_, set) {
            refresh = set;
            return MessageBubble(
              msg: m,
              room: RoomInfo('!r'),
              network: Network.messenger,
              onLongPress: () => menu++,
              onDoubleTap: () => heart++,
              onSwipeReply: () => reply++,
            );
          }),
          const SizedBox(height: 100),
          const Text('ailleurs'),
          const TextField(key: Key('saisie')),
        ]),
      ),
    ));
  }

  Finder paragraph() => find.textContaining('cherchais', findRichText: true).first;

  /// Milieu d'un mot, à l'écran.
  Offset wordAt(WidgetTester t, String word) {
    final e = find.descendant(of: find.byType(MessageBubble), matching: find.byType(EditableText));
    if (e.evaluate().isNotEmpty) {
      final r = t.state<EditableTextState>(e.first).renderEditable;
      final i = r.plainText.indexOf(word);
      final b = r.getBoxesForSelection(TextSelection(baseOffset: i, extentOffset: i + word.length)).first;
      return r.localToGlobal(b.toRect().center);
    }
    final p = t.renderObject<RenderParagraph>(paragraph());
    final i = p.text.toPlainText().indexOf(word);
    return p.localToGlobal(p.getBoxesForSelection(TextSelection(baseOffset: i, extentOffset: i + word.length)).first.toRect().center);
  }

  String? selected(WidgetTester t) {
    final e = find.descendant(of: find.byType(MessageBubble), matching: find.byType(EditableText));
    if (e.evaluate().isEmpty) return null;
    final v = t.state<EditableTextState>(e).textEditingValue;
    return v.selection.textInside(v.text);
  }

  testWidgets('appui long sur un mot : surligné, Copier, puis tout redevient normal', (t) async {
    await show(t);
    final size = t.getSize(find.byType(MessageBubble));
    await t.longPressAt(wordAt(t, 'cherchais'));
    await t.pumpAndSettle();
    expect(selected(t), 'cherchais');
    expect(menu, 0);
    expect(t.getSize(find.byType(MessageBubble)), size, reason: 'la bulle ne bouge pas');
    refresh(() {}); // un message arrive : la sélection reste
    await t.pumpAndSettle();
    expect(selected(t), 'cherchais');
    await t.tap(find.text('Copy'));
    await t.pumpAndSettle();
    expect(copied, 'cherchais');
    // sur PC, l'habitude est que le texte copié reste surligné jusqu'au clic suivant
    if (defaultTargetPlatform == TargetPlatform.windows) await t.tap(find.text('ailleurs'));
    await t.pumpAndSettle();
    expect(selected(t) ?? '', '');
  }, variant: const TargetPlatformVariant({TargetPlatform.android, TargetPlatform.windows}));

  testWidgets('glisser sans lever le doigt étire la sélection', (t) async {
    await show(t, mine: true);
    final g = await t.startGesture(wordAt(t, 'je'));
    await t.pump(const Duration(milliseconds: 600));
    await t.pump();
    await g.moveTo(wordAt(t, 'pour'));
    await t.pump();
    await g.up();
    await t.pumpAndSettle();
    expect(selected(t), 'je cherchais quelqu\'un pour');
    expect(reply, 0);
  });

  testWidgets('appui long sur le fond (à côté de l\'heure, ou au bout de la dernière ligne) : le menu', (t) async {
    await show(t);
    final r = t.getRect(paragraph());
    await t.longPressAt(Offset(r.right - 10, r.bottom + 10));
    await t.pumpAndSettle();
    expect(menu, 1);
    await t.longPressAt(Offset(r.right - 4, r.bottom - 8));
    await t.pumpAndSettle();
    expect(menu, 2);
    expect(selected(t), isNull);
  });

  testWidgets('toucher ailleurs efface ; double toucher et glisser marchent toujours sur le texte', (t) async {
    await show(t);
    await t.longPressAt(wordAt(t, 'cherchais'));
    await t.pumpAndSettle();
    await t.tap(find.text('ailleurs'));
    await t.pumpAndSettle();
    expect(selected(t), isNull);
    await t.tapAt(wordAt(t, 'cherchais'));
    await t.pump(const Duration(milliseconds: 80));
    await t.tapAt(wordAt(t, 'cherchais'));
    await t.pumpAndSettle();
    expect(heart, 1);
    await t.dragFrom(wordAt(t, 'cherchais'), const Offset(120, 0));
    await t.pumpAndSettle();
    expect(reply, 1);
    expect(selected(t), isNull);
  });

  testWidgets('emojis seuls : toujours le menu', (t) async {
    await show(t, text: '😂😂');
    await t.longPress(find.textContaining('😂', findRichText: true).first);
    await t.pumpAndSettle();
    expect(menu, 1);
  });

  group('PC, à la souris', () {
    const pc = TargetPlatformVariant({TargetPlatform.windows});
    const mouse = PointerDeviceKind.mouse;

    Future<void> ctrlC(WidgetTester t) async {
      await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await t.sendKeyEvent(LogicalKeyboardKey.keyC);
      await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await t.pumpAndSettle();
    }

    Future<void> drag(WidgetTester t, String from, String to, {Duration hold = Duration.zero}) async {
      final a = wordAt(t, from), b = wordAt(t, to);
      final g = await t.startGesture(a, kind: mouse);
      await t.pump(hold);
      for (var i = 1; i <= 10; i++) {
        await g.moveTo(Offset.lerp(a, b, i / 10)!);
        await t.pump(const Duration(milliseconds: 10));
      }
      await g.up();
      await t.pumpAndSettle();
    }

    testWidgets('glisser sur le texte sélectionne, Ctrl+C copie, sans répondre ni ouvrir le menu', (t) async {
      for (final hold in [Duration.zero, const Duration(milliseconds: 900)]) {
        copied = null;
        await show(t);
        await drag(t, 'cherchais', 'pour', hold: hold);
        expect(selected(t), contains('quelqu\'un'));
        refresh(() {}); // un message arrive : la sélection reste
        await t.pumpAndSettle();
        final part = selected(t);
        await ctrlC(t);
        expect(copied, part);
        expect(copied!.length, lessThan(body.length));
        expect((menu, reply, heart), (0, 0, 0));
        await t.tap(find.text('ailleurs'), kind: mouse);
        await t.pumpAndSettle();
        expect(selected(t), '');
      }
    }, variant: pc);

    testWidgets('double-clic = le mot ; clic droit dessus = Copier ; clic droit sans sélection = menu', (t) async {
      await show(t, mine: true);
      await t.tapAt(wordAt(t, 'je'), kind: mouse, buttons: kSecondaryButton);
      await t.pumpAndSettle();
      expect(menu, 1);
      expect(find.text('Copy'), findsNothing);
      await t.tapAt(wordAt(t, 'cherchais'), kind: mouse);
      await t.pump(const Duration(milliseconds: 80));
      await t.tapAt(wordAt(t, 'cherchais'), kind: mouse);
      await t.pumpAndSettle();
      expect(selected(t), 'cherchais');
      expect(heart, 0);
      await t.tapAt(wordAt(t, 'cherchais'), kind: mouse, buttons: kSecondaryButton);
      await t.pumpAndSettle();
      expect(menu, 1);
      await t.tap(find.text('Copy'), kind: mouse);
      await t.pumpAndSettle();
      expect(copied, 'cherchais');
    }, variant: pc);

    testWidgets('simple clic : la zone de saisie garde le clavier ; fond de la bulle : gestes d\'avant', (t) async {
      await show(t);
      await t.tap(find.byKey(const Key('saisie')), kind: mouse);
      await t.pumpAndSettle();
      final field = FocusManager.instance.primaryFocus;
      await t.tapAt(wordAt(t, 'cherchais'), kind: mouse);
      await t.pumpAndSettle();
      expect(FocusManager.instance.primaryFocus, field);
      final hour = t.getRect(find.textContaining(':').last);
      final bg = hour.centerRight + const Offset(40, 0);
      await t.tapAt(bg, kind: mouse);
      await t.pump(const Duration(milliseconds: 80));
      await t.tapAt(bg, kind: mouse);
      await t.pumpAndSettle();
      expect(heart, 1);
      await t.dragFrom(bg, const Offset(120, 0), kind: mouse);
      await t.pumpAndSettle();
      expect(reply, 1);
      await t.tapAt(bg, kind: mouse, buttons: kSecondaryButton);
      await t.pumpAndSettle();
      expect(menu, 1);
    }, variant: pc);
  });
}
