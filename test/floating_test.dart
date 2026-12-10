import 'package:flutter_test/flutter_test.dart';
import 'package:messagerie/core/app.dart';
import 'package:messagerie/features/chat/floating_note.dart';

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
}
