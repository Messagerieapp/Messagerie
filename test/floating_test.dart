import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:messagerie/core/app.dart';
import 'package:messagerie/features/chat/floating_note.dart';
import 'package:messagerie/features/chat/floating_pip.dart';

Msg _m(String type, String body, {String? mxc, String? mime}) =>
    Msg(eventId: '\$e', roomId: '!r', sender: '@a:x', ts: 1, msgtype: type, body: body, mxc: mxc, mimetype: mime, mine: false);

void main() {
  test('Mini-fenêtre : texte, liste, photo, vidéo acceptés ; audio et fichiers non', () {
    expect(floatKindOf(_m('m.text', 'coucou')), FloatKind.text);
    expect(floatKindOf(_m('m.text', '📝 Courses\n☐ pain\n☑ lait')), FloatKind.list);
    expect(floatKindOf(_m('m.image', 'a.jpg', mxc: 'mxc://s/a')), FloatKind.image);
    expect(floatKindOf(_m('m.video', 'v.mp4', mxc: 'mxc://s/v')), FloatKind.video);
    expect(floatKindOf(_m('m.file', 'clip.mov', mxc: 'mxc://s/c')), FloatKind.video);
    expect(canFloat(_m('m.image', 'a.jpg', mxc: 'mxc://s/a')), isTrue);
    expect(canFloat(_m('m.audio', 'voix.ogg', mxc: 'mxc://s/o')), isFalse);
    expect(canFloat(_m('m.file', 'doc.pdf', mxc: 'mxc://s/p')), isFalse);
  });

  test('Image dans l\'image : forme de la fenêtre selon le contenu', () {
    expect(FloatingPip.shapeOf(_m('m.text', 'court')), (4, 3));
    expect(FloatingPip.shapeOf(_m('m.text', 'x' * 400)), (3, 4));
    expect(FloatingPip.shapeOf(_m('m.text', '📝 A\n☐ a\n☐ b\n☐ c\n☐ d\n☐ e')), (3, 4));
    expect(FloatingPip.shapeOf(_m('m.video', 'v.mp4', mxc: 'mxc://s/v')), (16, 9));
  });

  testWidgets('Mini-fenêtre au-dessus de l\'appli : texte affiché, boutons utilisables, sans plantage', (t) async {
    await pumpLayer(t, _m('m.text', 'Code portail 1234'));
    expect(find.text('Code portail 1234'), findsOneWidget);
    // appui long sur « Réduire » (bulle d'aide) puis réduire, rouvrir, fermer
    await t.longPress(find.byIcon(Icons.remove_rounded));
    await t.pumpAndSettle();
    await t.tap(find.byIcon(Icons.remove_rounded));
    await t.pumpAndSettle();
    expect(find.text('Code portail 1234'), findsNothing);
    await t.tap(find.byIcon(Icons.sticky_note_2_outlined));
    await t.pumpAndSettle();
    // coin : agrandir puis double-toucher (taille automatique)
    await t.drag(find.byIcon(Icons.open_in_full_rounded), const Offset(40, 60));
    await t.pumpAndSettle();
    expect(FloatingNote.size, isNotNull);
    await t.tap(find.byIcon(Icons.close_rounded));
    await t.pumpAndSettle();
    expect(FloatingNote.current.value, isNull);
    expect(t.takeException(), isNull);
  });

  testWidgets('Mini-fenêtre : une liste s\'affiche et se coche sans plantage', (t) async {
    await pumpLayer(t, _m('m.text', '📝 Courses\n☐ pain\n☑ lait'));
    expect(find.text('pain'), findsOneWidget);
    expect(find.text('lait'), findsOneWidget);
    expect(t.takeException(), isNull);
    FloatingNote.close();
    await t.pumpAndSettle();
  });

  testWidgets('Accueil du téléphone : en « image dans l\'image », seule la mini-fenêtre est dessinée', (t) async {
    await pumpLayer(t, _m('m.text', 'Code portail 1234'));
    FloatingNote.inPip.value = true;
    await t.pumpAndSettle();
    expect(find.text('Code portail 1234'), findsOneWidget);
    expect(find.text('accueil'), findsNothing, reason: 'l\'appli reste en mémoire mais cachée');
    expect(find.byIcon(Icons.close_rounded), findsNothing, reason: 'pas de barre : Android a ses propres boutons');
    FloatingNote.inPip.value = false;
    await t.pumpAndSettle();
    expect(find.text('accueil'), findsOneWidget);
    expect(find.byIcon(Icons.close_rounded), findsOneWidget);
    FloatingNote.close();
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  });
}

// La mini-fenêtre est posée au-dessus du Navigator (MaterialApp.builder), comme dans l'appli :
// elle ne doit jamais planter (bulles d'aide, boutons, coin) faute d'Overlay.
Future<void> pumpLayer(WidgetTester t, Msg m) async {
  await t.pumpWidget(MaterialApp(
    builder: (context, child) => FloatingNoteLayer(child: child ?? const SizedBox.shrink()),
    home: const Scaffold(body: Text('accueil')),
  ));
  FloatingNote.show(m);
  await t.pumpAndSettle();
}
