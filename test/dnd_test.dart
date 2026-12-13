import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:messagerie/features/notifications/dnd.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  // 2026-12-14 est un lundi
  DateTime at(int day, int h, int m) => DateTime(2026, 12, 14 + day, h, m);

  test('plage qui passe minuit : la matinée compte pour la veille', () {
    final c = DndConfig(scheduled: true, start: 22 * 60, end: 7 * 60, days: [5]); // vendredi soir seulement
    expect(c.scheduleAt(at(4, 23, 0)), isTrue); // vendredi 23:00
    expect(c.scheduleAt(at(5, 6, 59)), isTrue); // samedi 06:59 (nuit de vendredi)
    expect(c.scheduleAt(at(5, 7, 0)), isFalse); // samedi 07:00
    expect(c.scheduleAt(at(5, 23, 0)), isFalse); // samedi soir non coché
    expect(c.scheduleAt(at(4, 6, 0)), isFalse); // vendredi matin = nuit de jeudi
    expect(c.scheduleAt(at(4, 12, 0)), isFalse);
  });

  test('plage dans la journée, jours de semaine', () {
    final c = DndConfig(scheduled: true, start: 9 * 60, end: 12 * 60, days: [1, 2, 3, 4, 5]);
    expect(c.scheduleAt(at(0, 10, 0)), isTrue);
    expect(c.scheduleAt(at(0, 12, 0)), isFalse);
    expect(c.scheduleAt(at(6, 10, 0)), isFalse); // dimanche
  });

  test('planification coupée, ou aucun jour : jamais actif', () {
    expect(DndConfig(scheduled: false).scheduleAt(at(0, 23, 0)), isFalse);
    expect(DndConfig(scheduled: true, days: []).scheduleAt(at(0, 23, 0)), isFalse);
  });

  test('activé maintenant : durée, ou jusqu\'à désactivation', () {
    final now = at(0, 15, 0);
    expect(DndConfig(manualUntil: -1).activeAt(now), isTrue);
    expect(DndConfig(manualUntil: now.add(const Duration(minutes: 5)).millisecondsSinceEpoch).activeAt(now), isTrue);
    expect(DndConfig(manualUntil: now.subtract(const Duration(minutes: 5)).millisecondsSinceEpoch).activeAt(now), isFalse);
  });

  test('ancien réglage repris (tous les jours) et favoris', () async {
    SharedPreferences.setMockInitialValues({'dnd': '1|1320|420'});
    final c = await Dnd.load();
    expect(c.scheduled, isTrue);
    expect(c.days.length, 7);
    expect(c.allowFavorites, isTrue);
    await Dnd.save(c..manualUntil = -1);
    expect(await Dnd.blocks(favorite: false), isTrue);
    expect(await Dnd.blocks(favorite: true), isFalse);
    await Dnd.save(c..allowFavorites = false);
    expect(await Dnd.blocks(favorite: true), isTrue);
    await Dnd.save(c
      ..manualUntil = 0
      ..scheduled = false);
    expect(await Dnd.blocks(favorite: false), isFalse);
  });

  test('libellés des jours', () {
    expect(dndDaysLabel([1, 2, 3, 4, 5, 6, 7]), 'Tous les jours');
    expect(dndDaysLabel([1, 2, 3, 4, 5]), 'En semaine');
    expect(dndDaysLabel([6, 7]), 'Le week-end');
  });

  testWidgets('page : planifier puis choisir les jours', (t) async {
    SharedPreferences.setMockInitialValues({});
    await t.pumpWidget(const MaterialApp(home: DndPage()));
    await t.pumpAndSettle();
    expect(find.text('De'), findsNothing);
    await t.tap(find.byKey(const ValueKey('dnd-schedule')));
    await t.pumpAndSettle();
    expect(find.text('De'), findsOneWidget);
    expect(find.text('22:00'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('dnd-day-7')));
    await t.pumpAndSettle();
    final c = await Dnd.load();
    expect(c.scheduled, isTrue);
    expect(c.days, [1, 2, 3, 4, 5, 6]);
  });
}
