import 'dart:typed_data';

import 'package:enough_mail/enough_mail.dart' hide MailAccount;
import 'package:flutter_test/flutter_test.dart';
import 'package:messagerie/features/mail/mail_html.dart';
import 'package:messagerie/features/mail/mail_io.dart';
import 'package:messagerie/features/mail/mail_models.dart';

void main() {
  test('nettoyage : plus de scripts ni de javascript:, le reste intact', () {
    final s = sanitizeMailHtml('<p onclick="x()">Bonjour</p><script>alert(1)</script>'
        '<a href="javascript:evil()">a</a><img src="https://x.fr/logo.png" onerror=\'y()\'><iframe src="https://x"></iframe>');
    expect(s, isNot(contains('script')));
    expect(s, isNot(contains('onclick')));
    expect(s, isNot(contains('onerror')));
    expect(s, isNot(contains('javascript:')));
    expect(s, isNot(contains('iframe')));
    expect(s, contains('<p>Bonjour</p>'));
    expect(s, contains('src="https://x.fr/logo.png"'));
  });

  test('document : style ajouté dans le head existant, ou page complète', () {
    expect(mailHtmlDocument('<html><head><title>t</title></head><body>x</body></html>'), contains('<head><meta name="viewport"'));
    final d = mailHtmlDocument('<div>salut</div>');
    expect(d, startsWith('<!DOCTYPE html>'));
    expect(d, contains('<body><div>salut</div></body>'));
  });

  test('e-mail Outlook avec logos : images dans le texte, pas en pièce jointe ; vraie pièce jointe gardée', () {
    final b = MessageBuilder()
      ..from = [MailAddress('JB', 'jb@exemple.fr')]
      ..to = [MailAddress('L', 'l@exemple.fr')]
      ..subject = 'Documents';
    final alt = b.addPart(mediaSubtype: MediaSubtype.multipartRelated);
    alt.addText('Bonjour [cid:logo1]', mediaType: MediaType.fromText('text/plain'));
    alt.addText('<p>Bonjour</p><img src="cid:logo1@01"><img src="cid:photo">', mediaType: MediaType.fromText('text/html'));
    final logo = alt.addBinary(Uint8List.fromList([1, 2, 3]), MediaType.fromText('image/png'),
        disposition: ContentDispositionHeader.from(ContentDisposition.inline));
    logo.setHeader('Content-ID', '<logo1@01>');
    final photo = alt.addBinary(Uint8List(40000), MediaType.fromText('image/jpeg'),
        disposition: ContentDispositionHeader.from(ContentDisposition.inline, filename: 'image001.jpg'));
    photo.setHeader('Content-ID', '<photo>');
    b.addBinary(Uint8List(5000), MediaType.fromText('application/pdf'), filename: 'contrat.pdf');
    final mm = MimeMessage.parseFromText(b.buildMimeMessage().renderMessage());
    final m = MailService.applyContent(
        MailItem(uid: 1, fromName: 'JB', fromEmail: 'jb@exemple.fr', subject: 'Documents', date: DateTime(2026), seen: true), mm);
    expect(m.html, isNotNull);
    expect(m.html, contains('data:image/png;base64,AQID'));
    expect(m.html, contains('data:image/jpeg;base64,'));
    expect(m.html, isNot(contains('cid:')));
    expect(m.attachments.map((f) => f.name), ['contrat.pdf']);
  });

  test('e-mail texte seul : pas de mise en page', () {
    final mm = MimeMessage.parseFromText(
        MessageBuilder.buildSimpleTextMessage(MailAddress('A', 'a@x.fr'), [MailAddress('B', 'b@x.fr')], 'coucou').renderMessage());
    final m = MailService.applyContent(MailItem(uid: 1, fromName: 'A', fromEmail: 'a@x.fr', subject: 's', date: DateTime(2026), seen: true), mm);
    expect(m.html, isNull);
    expect(m.body, 'coucou');
  });
}
