import 'package:flutter/rendering.dart';
import 'package:flutter/foundation.dart';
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
        ]),
      ),
    ));
  }

  Finder paragraph() => find.textContaining('cherchais', findRichText: true).first;

  /// Milieu d'un mot, à l'écran.
  Offset wordAt(WidgetTester t, String word) {
    final p = t.renderObject<RenderParagraph>(paragraph());
    final i = p.text.toPlainText().indexOf(word);
    return p.localToGlobal(p.getBoxesForSelection(TextSelection(baseOffset: i, extentOffset: i + word.length)).first.toRect().center);
  }

  String? selected(WidgetTester t) {
    final e = find.byType(EditableText);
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
    expect(selected(t), isNull);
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
}
