import 'dart:convert';
import 'dart:typed_data';

import 'package:enough_mail/enough_mail.dart' hide MailAccount;
import 'package:flutter_test/flutter_test.dart';
import 'package:messagerie/features/mail/mail_io.dart';

MimeMessage _roundTrip(MimeMessage m) => MimeMessage.parseFromText(m.renderMessage());

void main() {
  test('pièces jointes classiques : nom, type et contenu', () {
    final pdf = Uint8List.fromList(List.generate(5000, (i) => i % 251));
    final b = MessageBuilder()
      ..from = [MailAddress('A', 'a@exemple.fr')]
      ..to = [MailAddress('B', 'b@exemple.fr')]
      ..subject = 'Facture'
      ..text = 'Bonjour, voici la facture.';
    b.addBinary(pdf, MediaType.fromText('application/pdf'), filename: 'facture été.pdf');
    b.addText('a;b\n1;2', mediaType: MediaType.fromText('text/csv'), disposition: ContentDispositionHeader.from(ContentDisposition.attachment, filename: 'tableau.csv'));
    final files = MailService.attachmentsOf(_roundTrip(b.buildMimeMessage()));
    expect(files.map((f) => f.name), ['facture été.pdf', 'tableau.csv']);
    expect(files.first.bytes, pdf);
    expect(files.first.mime, 'application/pdf');
    expect(utf8.decode(files.last.bytes), contains('1;2'));
  });

  test('le texte du message n\'est pas pris pour une pièce jointe', () {
    final b = MessageBuilder.prepareMultipartAlternativeMessage(plainText: 'coucou', htmlText: '<p>coucou</p>')
      ..from = [MailAddress('A', 'a@exemple.fr')]
      ..to = [MailAddress('B', 'b@exemple.fr')]
      ..subject = 'Salut';
    expect(MailService.attachmentsOf(_roundTrip(b.buildMimeMessage())), isEmpty);
    final simple = MessageBuilder.buildSimpleTextMessage(MailAddress('A', 'a@exemple.fr'), [MailAddress('B', 'b@exemple.fr')], 'juste du texte');
    expect(MailService.attachmentsOf(_roundTrip(simple)), isEmpty);
  });

  test('image nommée dans le corps (Apple Mail) : gardée ; petit logo sans nom : ignoré', () {
    final b = MessageBuilder()
      ..from = [MailAddress('A', 'a@exemple.fr')]
      ..to = [MailAddress('B', 'b@exemple.fr')]
      ..subject = 'Photo'
      ..text = 'regarde';
    b.addBinary(Uint8List(2000), MediaType.fromText('image/jpeg'),
        disposition: ContentDispositionHeader.from(ContentDisposition.inline, filename: 'IMG_1234.jpg'));
    final logo = b.addBinary(Uint8List(800), MediaType.fromText('image/png'),
        disposition: ContentDispositionHeader.from(ContentDisposition.inline));
    logo.setHeader('Content-ID', '<logo>');
    final names = MailService.attachmentsOf(_roundTrip(b.buildMimeMessage())).map((f) => f.name).toList();
    expect(names, ['IMG_1234.jpg']);
  });
}
