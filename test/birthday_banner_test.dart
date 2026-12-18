import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:messagerie/core/app.dart';
import 'package:messagerie/features/contacts/birthday_banner.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('le rappel effacé est gardé dans les données synchronisées, pour la journée seulement', () {
    final d = ContactsData.fromJson({'birthdayDone': ['papa|2001-01-01']});
    expect(d.birthdayDone, ['papa|2001-01-01']);
    expect(ContactsData.fromJson(d.toJson()).birthdayDone, ['papa|2001-01-01']);
    expect(ContactsData.fromJson({}).birthdayDone, isEmpty); // anciennes données : rien ne casse
  });

  testWidgets('glisser vers la droite efface le bandeau, Annuler le remet', (t) async {
    final papa = Contact('papa', 'Papa');
    var opened = 0;
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ListenableBuilder(
          listenable: store,
          builder: (_, _) => ListView(children: [
            if (!store.birthdayDismissed('papa')) BirthdayBanner(contact: papa, onOpen: () => opened++),
          ]),
        ),
      ),
    ));
    expect(find.text('Anniversaire de Papa aujourd\'hui'), findsOneWidget);
    await t.tap(find.text('Anniversaire de Papa aujourd\'hui'));
    expect(opened, 1);

    await t.drag(find.text('Anniversaire de Papa aujourd\'hui'), const Offset(600, 0));
    await t.pumpAndSettle();
    expect(store.birthdayDismissed('papa'), isTrue);
    expect(find.text('Anniversaire de Papa aujourd\'hui'), findsNothing);

    await t.tap(find.text('Annuler'));
    await t.pumpAndSettle();
    expect(store.birthdayDismissed('papa'), isFalse);
    expect(find.text('Anniversaire de Papa aujourd\'hui'), findsOneWidget);

    // la croix (pratique sur PC) fait pareil
    await t.tap(find.byTooltip('Effacer le rappel'));
    await t.pumpAndSettle();
    expect(store.birthdayDismissed('papa'), isTrue);
    await t.pump(const Duration(seconds: 5)); // sauvegarde différée du store
  });
}
