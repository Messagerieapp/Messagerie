import 'package:flutter_test/flutter_test.dart';
import 'package:messagerie/features/mail/mail_models.dart';

MailItem m(int uid, String subject, {int? thread, int day = 1, String from = 'x@y.z'}) => MailItem(
    uid: uid, fromName: 'x', fromEmail: from, subject: subject, date: DateTime(2026, 12, day), seen: true, thread: thread);

void main() {
  test('sujets Re/TR et numéros changeants : une seule conversation', () {
    final t = groupMailThreads([
      m(1, '[Messagerieapp/Messagerie] Run failed: Compile - main (3101ac7)', day: 1),
      m(2, '[Messagerieapp/Messagerie] Run failed: Compile - main (23913af)', day: 2),
      m(3, 'Re: Dîner samedi', day: 3),
      m(4, 'Dîner samedi', day: 2),
      m(5, 'Facture', day: 4),
    ]);
    expect(t.length, 3);
    expect(t.first.latest.uid, 5);
    expect(t.firstWhere((x) => x.latest.uid == 3).items.length, 2);
    expect(t.firstWhere((x) => x.latest.uid == 2).items.length, 2);
  });

  test('fil Gmail : même conversation malgré un sujet différent', () {
    final t = groupMailThreads([m(1, 'Bonjour', thread: 9), m(2, 'Autre sujet', thread: 9, day: 2)]);
    expect(t.length, 1);
    expect(t.first.items.length, 2);
  });

  test('même sujet, expéditeurs différents : pas mélangés', () {
    final t = groupMailThreads([
      m(1, 'Votre facture', from: 'factures@edf.fr', day: 1),
      m(2, 'Votre facture', from: 'client@orange.fr', day: 2),
      m(3, 'Votre facture', from: 'factures@edf.fr', day: 3),
    ]);
    expect(t.length, 2);
    expect(t.firstWhere((x) => x.latest.uid == 3).items.length, 2);
  });

  test('échange Re: entre deux personnes : une seule conversation', () {
    final t = groupMailThreads([
      m(1, 'Dîner samedi', from: 'moi@mail.fr', day: 1),
      m(2, 'Re: Dîner samedi', from: 'ami@autre.fr', day: 2),
      m(3, 'Re: Re: Dîner samedi', from: 'moi@mail.fr', day: 3),
    ]);
    expect(t.length, 1);
    expect(t.first.items.length, 3);
  });
}
