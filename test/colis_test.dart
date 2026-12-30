import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:messagerie/core/app.dart';
import 'package:messagerie/features/chat/translate.dart';
import 'package:messagerie/features/contacts/unanswered.dart';
import 'package:messagerie/features/mail/unsubscribe.dart';
import 'package:messagerie/features/parcels/parcel_banner.dart';
import 'package:messagerie/features/parcels/parcels.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  final now = DateTime(2026, 12, 30, 9);

  Parcel? sms(String t, {String from = 'Livraison', DateTime? sent}) => parseParcel(t, sent: sent ?? now, from: from);
  Parcel? mail(String t, String email, {DateTime? sent}) => parseParcel(t, sent: sent ?? now, from: 'X', fromEmail: email);

  test('états reconnus', () {
    for (final (t, state) in const [
      ('Chronopost : votre colis sera livré aujourd\'hui entre 10h et 12h', ParcelState.today),
      ('DPD Predict: votre colis sera livré demain', ParcelState.tomorrow),
      ('Votre colis Colissimo 6A12345678901 est en cours de livraison', ParcelState.today),
      ('Mondial Relay : votre colis est disponible au point relais TABAC DU PORT', ParcelState.pickup),
      ('Mondial Relay : votre colis vous attend. Code de retrait 123456', ParcelState.pickup),
      ('Colissimo : votre colis n\'a pas pu être livré, il est à retirer au bureau de poste', ParcelState.pickup),
      ('Colissimo : votre colis a été livré', ParcelState.delivered),
      ('GLS : votre colis a bien été distribué en boîte aux lettres', ParcelState.delivered),
      ('UPS : livraison de votre colis prévue le 02/01', ParcelState.later),
      ('Chronopost : livraison de votre colis le vendredi 1er janvier', ParcelState.later),
    ]) {
      expect(sms(t)?.state, state, reason: t);
    }
    expect(sms('UPS : livraison de votre colis prévue le 02/01')!.day, DateTime(2027, 1, 2));
    expect(mail('Votre colis arrive aujourd\'hui', 'expedition@amazon.fr')?.carrier, 'Amazon');
    expect(mail('Livré : votre commande', 'no-reply@info.amazon.fr')?.state, ParcelState.delivered);
  });

  test('arnaques et faux positifs ignorés', () {
    for (final t in const [
      'Colissimo : votre colis est en attente, réglez les frais de 1,99 € sur http://colis-suivi.top',
      'Chronopost: votre colis n\'a pas pu être livré, adresse incorrecte. Mettre à jour: colissimo-fr.info/x',
      'Votre colis arrive aujourd\'hui', // aucun transporteur connu
      'Amazon : -20 % sur ta prochaine commande aujourd\'hui',
      'Votre facture La Poste est disponible',
    ]) {
      expect(sms(t), isNull, reason: t);
    }
    expect(mail('Votre colis Colissimo arrive aujourd\'hui', 'contact@colissimo-livraison.com'), isNull);
    expect(mail('Votre colis arrive aujourd\'hui', 'a@fauxamazon.fr'), isNull);
    expect(trustedSender('+33 6 12 34 56 78'), false);
    expect(trustedSender('0612345678'), false);
    expect(trustedSender('Chronopost'), true);
    expect(trustedSender('38015'), true);
  });

  test('ce qui s\'affiche : dernier état, ni livré, ni passé, ni effacé', () {
    final y = now.subtract(const Duration(days: 1));
    final tomorrow = sms('DPD : votre colis sera livré demain', sent: y)!;
    expect(parcelTitle(parcelsToShow([tomorrow], now, {}).single, now), 'Ton colis DPD arrive aujourd\'hui');
    expect(parcelsToShow([tomorrow], now.add(const Duration(days: 1)), {}), isEmpty, reason: 'passé');
    final done = sms('DPD : votre colis a été livré', sent: now.subtract(const Duration(hours: 1)))!;
    expect(parcelsToShow([done, tomorrow], now, {}), isEmpty);
    final relay = sms('Mondial Relay : votre colis est à retirer', sent: y)!;
    expect(parcelsToShow([relay, tomorrow], now, {}).map((p) => p.carrier), ['DPD', 'Mondial Relay']);
    expect(parcelTitle(relay, now), 'Colis Mondial Relay à retirer');
    expect(parcelsToShow([relay], now, {relay.key: y.millisecondsSinceEpoch}), isEmpty);
    expect(ContactsData.fromJson({'parcelDone': {'DPD': 5}}).toJson()['parcelDone'], {'DPD': 5});
    expect(sms('Colissimo : colis 6A12345678901 livré aujourd\'hui')!.trackUrl.toString(),
        'https://www.laposte.fr/outils/suivre-vos-envois?code=6A12345678901');
  });

  testWidgets('bandeau colis : effacer puis Annuler', (t) async {
    final p = sms('Chronopost : votre colis sera livré aujourd\'hui', sent: DateTime.now().subtract(const Duration(minutes: 1)))!;
    Parcels.instance.debugMails([p]);
    await t.pumpWidget(MaterialApp(home: Scaffold(body: ParcelBanner(onOpen: (_) {}))));
    expect(find.text('Ton colis Chronopost arrive aujourd\'hui'), findsOneWidget);
    await t.tap(find.byTooltip('Effacer ce colis'));
    await t.pumpAndSettle();
    expect(find.text('Ton colis Chronopost arrive aujourd\'hui'), findsNothing);
    await t.tap(find.text('Annuler'));
    await t.pumpAndSettle();
    expect(find.text('Ton colis Chronopost arrive aujourd\'hui'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
  });

  test('se désabonner : seulement des adresses sûres', () async {
    final u = Unsubscribe.parse('<https://news.exemple.fr/u?id=1>, <mailto:stop@exemple.fr?subject=stop>', 'List-Unsubscribe=One-Click')!;
    expect(u.oneClick, true);
    expect(u.mailto!.path, 'stop@exemple.fr');
    http.Request? seen;
    expect(await u.send(client: MockClient((r) async { seen = r; return http.Response('', 200); })), true);
    expect((seen!.method, seen!.body), ('POST', 'List-Unsubscribe=One-Click'));
    expect(await u.send(client: MockClient((_) async => http.Response('', 302))), false);
    expect(Unsubscribe.parse(null, null), isNull);
    for (final bad in ['<http://exemple.fr/u>', '<https://192.168.1.1/reboot>', '<https://bbox.lan/x>', '<https://localhost/x>', '<javascript:alert(1)>']) {
      expect(Unsubscribe.parse(bad, 'List-Unsubscribe=One-Click'), isNull, reason: bad);
    }
    expect(Unsubscribe.parse('<https://a.fr/u>', null)!.oneClick, false);
  });

  test('messages à traduire', () {
    Msg m(String b, {bool mine = false}) => Msg(eventId: b, roomId: 'r', sender: 's', ts: 0, body: b, msgtype: 'm.text', mine: mine);
    expect(translatable(m('See you tomorrow at the station')), isNotNull);
    expect(translatable(m('ok thanks')), isNull);
    expect(translatable(m('明日駅で会いましょう')), isNotNull);
    expect(translatable(m('https://exemple.com/a/very/long/link')), isNull);
    expect(translatable(m('See you tomorrow at the station', mine: true)), isNull);
  });

  test('questions avec accents', () {
    expect(isQuestion('t\'es où'), true);
    expect(isQuestion('tu as reçu mon colis'), true);
  });
}
