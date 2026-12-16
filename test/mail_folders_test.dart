import 'package:flutter_test/flutter_test.dart';
import 'package:messagerie/features/mail/mail_models.dart';

ServerBox b(String path, [Set<String> flags = const {}]) => (path: path, name: path.split('/').last, flags: flags);

void main() {
  test('Gmail en français : dossiers trouvés par leur drapeau', () {
    final boxes = [
      b('INBOX', {'inbox'}),
      b('[Gmail]/Messages envoyés', {'sent'}),
      b('[Gmail]/Brouillons', {'drafts'}),
      b('[Gmail]/Spam', {'junk'}),
      b('[Gmail]/Corbeille', {'trash'}),
      b('[Gmail]/Tous les messages', {'all'}),
      b('[Gmail]/Suivis', {'flagged'}),
    ];
    expect(pickMailFolder(boxes, 'inbox'), 'INBOX');
    expect(pickMailFolder(boxes, 'sent'), '[Gmail]/Messages envoyés');
    expect(pickMailFolder(boxes, 'drafts'), '[Gmail]/Brouillons');
    expect(pickMailFolder(boxes, 'spam'), '[Gmail]/Spam');
    expect(pickMailFolder(boxes, 'trash'), '[Gmail]/Corbeille');
    expect(pickMailFolder(boxes, 'all'), '[Gmail]/Tous les messages');
    expect(pickMailFolder(boxes, 'starred'), '[Gmail]/Suivis');
  });

  test('boîte sans drapeaux (Orange, Free…) : dossiers trouvés par leur nom', () {
    final boxes = [b('INBOX'), b('OUTBOX'), b('Envoyés'), b('Brouillons'), b('Corbeille'), b('Courrier indésirable')];
    expect(pickMailFolder(boxes, 'sent'), 'Envoyés');
    expect(pickMailFolder(boxes, 'drafts'), 'Brouillons');
    expect(pickMailFolder(boxes, 'trash'), 'Corbeille');
    expect(pickMailFolder(boxes, 'spam'), 'Courrier indésirable');
    expect(pickMailFolder(boxes, 'all'), isNull);
    expect(pickMailFolder(boxes, 'starred'), isNull);
    final en = [b('INBOX'), b('INBOX.Sent'), b('INBOX.Junk'), b('INBOX.Trash'), b('INBOX.Drafts')]
        .map((x) => (path: x.path, name: '', flags: x.flags))
        .toList();
    expect(pickMailFolder(en, 'sent'), 'INBOX.Sent');
    expect(pickMailFolder(en, 'spam'), 'INBOX.Junk');
  });

  test('dossiers dans l\'ordre de Gmail', () {
    expect(mailFolders.map((f) => f.id), ['inbox', 'starred', 'sent', 'drafts', 'all', 'spam', 'trash']);
  });
}
