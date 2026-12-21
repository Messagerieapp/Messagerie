import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:messagerie/features/agenda/agenda_banner.dart';
import 'package:messagerie/features/agenda/agenda.dart';

AgendaEvent ev(int id, DateTime b, DateTime e, {bool allDay = false}) =>
    AgendaEvent(id: id, begin: b, end: e, title: 'E$id', allDay: allDay);

void main() {
  final now = DateTime(2026, 12, 21, 10, 0);

  test('garde ce qui n\'est pas fini aujourd\'hui, journées entières en tête', () {
    final list = agendaToShow([
      ev(1, DateTime(2026, 12, 21, 8), DateTime(2026, 12, 21, 9)), // fini
      ev(2, DateTime(2026, 12, 21, 14, 30), DateTime(2026, 12, 21, 15)),
      ev(3, DateTime(2026, 12, 21, 9, 30), DateTime(2026, 12, 21, 11)), // en cours
      ev(4, DateTime(2026, 12, 21), DateTime(2026, 12, 22), allDay: true),
      ev(5, DateTime(2026, 12, 22, 9), DateTime(2026, 12, 22, 10)), // demain, il est 10 h
      ev(6, DateTime(2026, 12, 20), DateTime(2026, 12, 21), allDay: true), // hier
    ], now);
    expect(list.map((e) => e.id), [4, 3, 2]);
  });

  test('après 20 h, demain matin apparaît', () {
    final soir = DateTime(2026, 12, 21, 21);
    final list = agendaToShow([
      ev(5, DateTime(2026, 12, 22, 9), DateTime(2026, 12, 22, 10)),
      ev(7, DateTime(2026, 12, 22, 15), DateTime(2026, 12, 22, 16)),
    ], soir);
    expect(list.map((e) => e.id), [5]);
    expect(agendaWhen(list.first, soir), 'Demain 9:00');
  });

  test('libellés', () {
    expect(agendaWhen(ev(2, DateTime(2026, 12, 21, 10, 25), DateTime(2026, 12, 21, 11)), now), '10:25 – 11:00 · dans 25 min');
    expect(agendaWhen(ev(3, DateTime(2026, 12, 21, 9, 30), DateTime(2026, 12, 21, 11)), now), 'En cours · jusqu\'à 11:00');
    expect(agendaWhen(ev(4, DateTime(2026, 12, 21), DateTime(2026, 12, 22), allDay: true), now), 'Toute la journée');
    expect(agendaWhen(ev(8, DateTime(2026, 12, 21, 16), DateTime(2026, 12, 21, 17)), now), '16:00 – 17:00');
  });

  test('journée entière : aller-retour au format Android (minuit UTC)', () {
    final m = {'id': 1, 'begin': DateTime.utc(2026, 12, 25).millisecondsSinceEpoch, 'end': DateTime.utc(2026, 12, 26).millisecondsSinceEpoch, 'title': 'Noël', 'allDay': true};
    final e = AgendaEvent.fromMap(m);
    expect(e.begin, DateTime(2026, 12, 25));
    expect(AgendaEvent.fromMap(e.toMap()).begin, DateTime(2026, 12, 25));
  });

  testWidgets('plusieurs rendez-vous : un seul bandeau, « + 2 autres » déplie la journée', (t) async {
    final n = DateTime.now();
    final h = DateTime(n.year, n.month, n.day, n.hour).add(const Duration(hours: 1));
    // seulement s'il reste au moins 3 h dans la journée (sinon le test n'a pas de sens)
    if (h.add(const Duration(hours: 3)).day != n.day) return;
    Agenda.instance.debugSet([
      AgendaEvent(id: 1, begin: h, end: h.add(const Duration(minutes: 30)), title: 'Dentiste'),
      AgendaEvent(id: 2, begin: h.add(const Duration(hours: 1)), end: h.add(const Duration(hours: 2)), title: 'Réunion'),
      AgendaEvent(id: 3, begin: h.add(const Duration(hours: 2)), end: h.add(const Duration(hours: 3)), title: 'Sport'),
    ]);
    await t.pumpWidget(const MaterialApp(home: Scaffold(body: AgendaBanners())));
    expect(find.text('Dentiste'), findsOneWidget);
    expect(find.text('Réunion'), findsNothing);
    expect(find.text('+ 2 autres aujourd\'hui'), findsOneWidget);
    await t.tap(find.text('+ 2 autres aujourd\'hui'));
    await t.pump();
    expect(find.text('Réunion'), findsOneWidget);
    expect(find.text('Sport'), findsOneWidget);
    expect(find.text('Replier'), findsOneWidget);
  });
}
