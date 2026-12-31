import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:messagerie/core/store.dart';
import 'package:messagerie/features/notifications/notifications.dart';
import 'package:messagerie/features/settings/settings_search.dart';
import 'package:messagerie/features/update/release_notes.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_matrix.dart';

/// Nouveautés de la 2.9.44 : épingler, « Me le rappeler », brouillons, messages programmés
/// (envoyés appli fermée), recherche dans les réglages, notes de version.
void main() {
  late FakeMatrix hs;
  late AppStore s;
  const loic = '@whatsapp_33611111111:test.local';
  const ana = '@meta_2002:test.local';
  const outboxUrlType = 'fr.louis.messagerie.outbox';

  Future<void> until(bool Function() ok, [String what = '']) async {
    for (var i = 0; i < 100 && !ok(); i++) {
      await Future.delayed(const Duration(milliseconds: 30));
    }
    expect(ok(), true, reason: what);
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    hs = await FakeMatrix().start();
    hs.addRoom('!wa1:test.local', protocol: 'whatsapp', people: {loic: 'Loïc'}, messages: [(loic, 'Salut')]);
    hs.addRoom('!fb1:test.local', protocol: 'meta', people: {ana: 'Ana'}, messages: [(ana, 'Coucou')]);
    s = AppStore();
    await s.login(hs.url, 'moi', 'pw');
    await until(() => s.initialSyncDone);
  });

  tearDown(() async {
    await s.logout();
    await hs.stop();
  });

  Contact named(String n) => s.contacts().firstWhere((c) => c.name == n);

  test('épingler : en haut de l\'accueil, puis les rappels arrivés à l\'heure', () async {
    final l = named('Loïc'), a = named('Ana');
    final order = s.contacts();
    expect(order.first.name, 'Ana', reason: 'la plus récente d\'abord');
    await s.togglePin(l.key);
    expect(s.pinnedFirst(s.contacts()).map((c) => c.name), ['Loïc', 'Ana']);
    await s.togglePin(l.key);
    expect(s.isPinned(l.key), false);
    // rappel passé : remonte ; rappel futur : ne bouge pas
    await s.setReminder(l.key, DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch);
    expect(s.pinnedFirst(s.contacts()).first.name, 'Ana');
    await s.setReminder(l.key, DateTime.now().subtract(const Duration(minutes: 1)).millisecondsSinceEpoch);
    expect(s.reminderDue(l.key), true);
    expect(s.pinnedFirst(s.contacts()).first.name, 'Loïc');
    await s.setReminder(l.key, null);
    expect(s.reminderOf(l.key), isNull);
    expect(a.key, isNot(l.key));
  });

  test('brouillon : gardé sur le téléphone, effacé à la déconnexion', () async {
    final l = named('Loïc');
    s.setDraft(l.key, 'Je te dis');
    expect(s.draftFor(l.key), 'Je te dis');
    await Future.delayed(const Duration(milliseconds: 800));
    final p = await SharedPreferences.getInstance();
    expect(p.getString('drafts'), contains('Je te dis'));
    s.setDraft(l.key, '   ');
    expect(s.draftFor(l.key), '');
    s.setDraft(l.key, 'secret');
    await Future.delayed(const Duration(milliseconds: 800));
    await p.setString('widgetData', '{"unread":1}');
    await s.logout();
    expect(s.draftFor(l.key), '');
    expect(p.getString('drafts'), isNull);
    expect(p.getString('widgetData'), isNull, reason: 'le widget ne montre plus rien du compte');
    // le tearDown se reconnecte pas : on rouvre une session pour le logout final
    await s.login(hs.url, 'moi', 'pw');
  });

  test('message programmé : l\'heure est publiée pour le service', () async {
    final r = s.rooms['!wa1:test.local']!;
    final at = DateTime.now().add(const Duration(hours: 2));
    await s.scheduleText(r, 'Bon anniversaire !', at: at);
    final p = await SharedPreferences.getInstance();
    expect(p.getInt('outboxNext'), at.millisecondsSinceEpoch);
    expect(hs.accountData[outboxUrlType]?['items'], hasLength(1));
  });

  group('envoi programmé appli fermée', () {
    Future<SharedPreferences> prep(List<Map<String, dynamic>> items) async {
      hs.accountData[outboxUrlType] = {'items': items};
      final p = await SharedPreferences.getInstance();
      final times = items.map((x) => x['at']).whereType<int>().toList()..sort();
      await p.setInt('outboxNext', times.first);
      return p;
    }

    final now = DateTime(2026, 12, 4, 9);
    final past = now.subtract(const Duration(minutes: 2)).millisecondsSinceEpoch;
    final later = now.add(const Duration(hours: 3)).millisecondsSinceEpoch;

    test('envoyé à l\'heure, retiré de la liste, une seule fois', () async {
      final p = await prep([
        {'id': 'o1', 'roomId': '!wa1:test.local', 'text': 'Dû', 'at': past},
        {'id': 'o2', 'roomId': '!wa1:test.local', 'text': 'Plus tard', 'at': later},
        {'id': 'o3', 'roomId': '!wa1:test.local', 'text': 'En attente'},
      ]);
      final c = http.Client();
      await sendDueOutbox(c, p, hs.url, 'jeton', FakeMatrix.me, now: now);
      expect(hs.sent.map((m) => m['body']), ['Dû']);
      expect(hs.sent.single['_path'], contains('sched-o1'), reason: 'transaction fixe : pas de doublon');
      expect((hs.accountData[outboxUrlType]!['items'] as List).map((x) => x['id']), ['o2', 'o3']);
      expect(p.getInt('outboxNext'), later);
      await sendDueOutbox(c, p, hs.url, 'jeton', FakeMatrix.me, now: now);
      expect(hs.sent.length, 1);
      c.close();
    });

    test('réseau coupé à l\'envoi : remis dans la liste, envoyé au passage suivant', () async {
      final p = await prep([
        {'id': 'o1', 'roomId': '!wa1:test.local', 'text': 'Important', 'at': past},
      ]);
      final c = http.Client();
      hs.failSends = true;
      await sendDueOutbox(c, p, hs.url, 'jeton', FakeMatrix.me, now: now);
      expect(hs.sent, isEmpty);
      expect((hs.accountData[outboxUrlType]!['items'] as List).map((x) => x['id']), ['o1'], reason: 'jamais perdu');
      expect(p.getInt('outboxNext'), past);
      hs.failSends = false;
      await sendDueOutbox(c, p, hs.url, 'jeton', FakeMatrix.me, now: now);
      expect(hs.sent.map((m) => m['body']), ['Important']);
      expect(hs.accountData[outboxUrlType]!['items'], isEmpty);
      expect(p.getInt('outboxNext'), isNull);
      c.close();
    });

    test('à l\'heure pile, le téléphone laisse le serveur envoyer (pas de doublon)', () async {
      final p = await prep([
        {'id': 'o1', 'roomId': '!wa1:test.local', 'text': 'Bonne année', 'at': now.millisecondsSinceEpoch},
      ]);
      await sendDueOutbox(http.Client(), p, hs.url, 'jeton', FakeMatrix.me, now: now.add(const Duration(seconds: 20)));
      expect(hs.sent, isEmpty);
    });

    test('rien de dû : aucune requête d\'envoi', () async {
      final p = await prep([
        {'id': 'o2', 'roomId': '!wa1:test.local', 'text': 'Plus tard', 'at': later},
      ]);
      final before = hs.requests.length;
      await sendDueOutbox(http.Client(), p, hs.url, 'jeton', FakeMatrix.me, now: now);
      expect(hs.requests.length, before);
    });
  });

  group('sans serveur', () {
    test('recherche dans les réglages : accents, tirets, plusieurs mots', () {
      List<String> t(String q) => searchSettings(q).map((e) => e.title).toList();
      expect(t('thème').first, 'Thème, couleurs et bulles');
      expect(t('arrière-plan'), contains('Autorisations'));
      expect(t('week-end'), contains('Pro / perso et horaires'));
      expect(t('mot de passe'), contains('Mot de passe'));
      expect(t('notif montre'), contains('Montre connectée'));
      expect(t('mode sombre'), contains('Thème, couleurs et bulles'));
      expect(t('x'), isEmpty);
      expect(t('zzzz'), isEmpty);
    });

    test('notes de version : le fichier livré dans l\'appli se lit', () {
      final md = File('.controle/NOUVEAUTES.md').readAsStringSync();
      final notes = parseReleaseNotes(md);
      expect(notes, isNotEmpty);
      expect(RegExp(r'^\d+\.\d+\.\d+$').hasMatch(notes.first.version), true, reason: notes.first.version);
      // la plus récente en haut, et chaque version a des lignes
      expect(notes.every((n) => n.lines.isNotEmpty), true);
      final v = RegExp(r'^version: *([\d.]+)', multiLine: true).firstMatch(File('pubspec.yaml').readAsStringSync())!.group(1);
      expect(notes.first.version, v, reason: 'les notes de la version publiée doivent être écrites');
    });
  });
}
