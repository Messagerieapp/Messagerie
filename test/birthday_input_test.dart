import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:messagerie/core/app.dart';
import 'package:messagerie/features/agenda/agenda.dart';
import 'package:messagerie/features/agenda/birthday_agenda.dart';
import 'package:messagerie/features/contacts/device_contacts.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final now = DateTime(2026, 6, 15);

  group('saisie jour / mois / année', () {
    test('date complète, sans année, année courte', () {
      expect(birthdayFromInput('12/05/1990', now: now), '1990-05-12');
      expect(birthdayFromInput('1.2.1990', now: now), '1990-02-01');
      expect(birthdayFromInput('12/05/', now: now), '--05-12');
      expect(birthdayFromInput('12/05/90', now: now), '1990-05-12');
      expect(birthdayFromInput('12/05/10', now: now), '2010-05-12');
      expect(birthdayFromInput('29/02', now: now), '--02-29');
    });

    test('dates impossibles ou futures refusées', () {
      for (final s in ['31/02/1990', '05/13/1990', '29/02/1990', '12/05/2090', '12', 'abc']) {
        expect(birthdayFromInput(s, now: now), isNull, reason: s);
      }
    });

    test('la fiche se réaffiche au format français', () {
      expect(birthdayToInput('1990-05-12'), '12/05/1990');
      expect(birthdayToInput('--05-12'), '12/05');
      expect(birthdayToInput(null), '');
    });

    test('une date déjà tapée à la française dans l\'ancien champ est comprise', () {
      expect(parseBirthday('12/05/1990'), (1990, 5, 12));
      expect(isBirthdayToday('15/06/1990', now: now), isTrue);
      expect(parseBirthday('1990-13-12'), isNull);
    });

    test('les barres se placent toutes seules', () {
      const f = BirthdayInputFormatter();
      var v = TextEditingValue.empty;
      TextEditingValue type(String c) {
        final t = v.text + c;
        return v = f.formatEditUpdate(v, TextEditingValue(text: t, selection: TextSelection.collapsed(offset: t.length)));
      }

      for (final c in '12051990'.split('')) {
        type(c);
      }
      expect(v.text, '12/05/1990');
      v = TextEditingValue.empty;
      for (final c in '1/2/1990'.split('')) {
        type(c);
      }
      expect(v.text, '01/02/1990');
    });
  });

  group('agenda', () {
    const ch = MethodChannel('fr.louis.messagerie/snap');
    late List<Map> written;
    late bool allowed;
    late int? answer;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      written = [];
      allowed = true;
      answer = 42;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(ch, (c) async {
        if (c.method == 'agendaCanWrite' || c.method == 'agendaAskWrite') return allowed;
        if (c.method == 'agendaBirthday') {
          written.add(c.arguments as Map);
          return answer;
        }
        return null;
      });
    });

    Future<bool> sync(Map<String, Map<String, dynamic>> cards, {String name = 'Papa'}) =>
        BirthdayAgenda.sync(cards: cards, nameOf: (_) => name, now: now);

    test('un anniversaire saisi à la main crée un évènement annuel, une seule fois', () async {
      final cards = {'papa': {'birthday': '1990-05-12', 'birthdayManual': true}};
      expect(await sync(cards), isTrue);
      expect(await sync(cards), isTrue);
      expect(written, hasLength(1));
      expect(written.single['title'], 'Anniversaire de Papa');
      expect(written.single['rrule'], 'FREQ=YEARLY');
      expect(written.single['start'], DateTime.utc(2026, 5, 12).millisecondsSinceEpoch);
    });

    test('ceux qui viennent du carnet du téléphone ne sont pas recopiés', () async {
      await sync({'papa': {'birthday': '1990-05-12'}});
      expect(written, isEmpty);
    });

    test('29 février : dernier jour de février chaque année', () async {
      await sync({'papa': {'birthday': '--02-29', 'birthdayManual': true}});
      expect(written.single['rrule'], 'FREQ=YEARLY;BYMONTH=2;BYMONTHDAY=-1');
      expect(written.single['start'], DateTime.utc(2026, 2, 28).millisecondsSinceEpoch);
    });

    test('date corrigée : le même évènement est déplacé ; effacée : il est retiré', () async {
      await sync({'papa': {'birthday': '1990-05-12', 'birthdayManual': true}});
      await sync({'papa': {'birthday': '1990-05-13', 'birthdayManual': true}});
      expect(written.last['id'], 42);
      await sync({'papa': {'birthdayManual': false}});
      expect(written.last['id'], 42);
      expect(written.last['delete'], isTrue);
      expect(written, hasLength(3));
    });

    test('fiches pas encore chargées : rien n\'est supprimé', () async {
      await sync({'papa': {'birthday': '1990-05-12', 'birthdayManual': true}});
      await sync({});
      expect(written, hasLength(1));
    });

    test('sans autorisation ou sans agenda, on réessaie la fois suivante', () async {
      final cards = {'papa': {'birthday': '1990-05-12', 'birthdayManual': true}};
      allowed = false;
      expect(await sync(cards), isFalse);
      allowed = true;
      answer = null;
      expect(await sync(cards), isFalse);
      answer = 7;
      expect(await sync(cards), isTrue);
      expect(written, hasLength(2));
    });

    test('deux synchros en même temps ne créent pas de doublon', () async {
      final cards = {'papa': {'birthday': '1990-05-12', 'birthdayManual': true}};
      await Future.wait([sync(cards), sync(cards)]);
      expect(written, hasLength(1));
    });

    test('le bandeau ne montre pas deux fois le même anniversaire', () {
      AgendaEvent e(String t) => AgendaEvent(id: 1, begin: now, end: now, title: t, allDay: true);
      final names = {AppStore.normalize('Hélène Test')};
      expect(isKnownBirthday(e('Anniversaire de Hélène Test'), names), isTrue);
      expect(isKnownBirthday(e('Anniversaire de Autre'), names), isFalse);
      expect(isKnownBirthday(e('Réunion'), names), isFalse);
    });
  });
}
