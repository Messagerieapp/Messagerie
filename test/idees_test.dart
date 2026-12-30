import 'package:flutter_test/flutter_test.dart';
import 'package:messagerie/core/app.dart';
import 'package:messagerie/features/contacts/unanswered.dart';
import 'package:messagerie/features/notifications/codes.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_matrix.dart';

/// Rappel de réponse, « Copier le code », annuler un envoi.
void main() {
  group('codes', () {
    test('codes reconnus', () {
      for (final (text, code) in const [
        ('Votre code de vérification est 482913. Ne le partagez pas.', '482913'),
        ('123 456 est votre code WhatsApp', '123456'),
        ('Votre code WhatsApp : 123-456', '123456'),
        ('G-654321 is your Google verification code.', '654321'),
        ('Banque: code 90817263 pour un paiement de 1250 EUR, carte *4321', '90817263'),
        ('Paiement de 49,90 € le 12/03/2026 à 14:30. Code : 5531', '5531'),
        ('Le digicode c\'est 4512', '4512'),
      ]) {
        expect(codeIn(text), code, reason: text);
      }
    });
    test('pas des codes', () {
      for (final text in const [
        'On se voit à 1930 ?',
        'Rappelle-moi au 06 12 34 56 78, j\'ai le code',
        'Code promo NOEL : 2026 cadeaux',
        'Mon code postal 75011',
        'Le code de la route, 40 questions',
        'Appelez le 0800 123 456 pour votre mot de passe',
        'Votre code : https://exemple.fr/123456',
      ]) {
        expect(codeIn(text), isNull, reason: text);
      }
    });
  });

  test('questions', () {
    expect(isQuestion('Tu viens samedi ?'), true);
    expect(isQuestion('tu peux passer prendre le pain'), true);
    expect(isQuestion('Regarde https://exemple.fr/?id=3'), false);
    expect(isQuestion('Super, à demain'), false);
  });

  group('avec serveur', () {
    late FakeMatrix hs;
    const room = '!a:test.local', marie = '@whatsapp_33611111111:test.local';

    Future<void> until(bool Function() ok) async {
      for (var i = 0; i < 100 && !ok(); i++) {
        await Future.delayed(const Duration(milliseconds: 30));
      }
      expect(ok(), true);
    }

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      hs = await FakeMatrix().start();
      hs.addRoom(room, protocol: 'whatsapp', people: {marie: 'Marie'}, messages: [(marie, 'Salut'), (FakeMatrix.me, 'Coucou')]);
      hs.addRoom('!g:test.local',
          protocol: 'whatsapp', name: 'Foot', people: {marie: 'Marie', '@whatsapp_2:test.local': 'Jo', '@whatsapp_3:test.local': 'Al'});
      await store.login(hs.url, 'moi', 'pw');
      await until(() => store.initialSyncDone && store.rooms.length == 2);
      store.settings.undoSendSeconds = 5;
    });
    tearDown(() async {
      await store.logout();
      await hs.stop();
    });

    RoomInfo r() => store.rooms[room]!;
    Contact c() => store.contacts().firstWhere((c) => c.rooms.any((x) => x.id == room));
    List<String> sentTexts() => [for (final m in hs.sent) '${(m['content'] ?? m)['body']}'];

    test('question lue sans réponse : rappelée après le délai, effacée par une réponse ou un glisser', () async {
      hs.push('!g:test.local', marie, 'Qui vient ?', unread: 0);
      hs.push(room, marie, 'Tu viens samedi ?', unread: 1);
      await until(() => r().timeline.last.body == 'Tu viens samedi ?');
      final later = DateTime.now().add(const Duration(hours: 4));
      expect(unansweredQuestions(now: later), isEmpty, reason: 'pas encore lue');
      store.markRead(c());
      expect(unansweredQuestions(), isEmpty, reason: 'trop tôt');
      expect(unansweredQuestions(now: later).single.contact.name, 'Marie', reason: 'pas le groupe');
      expect(unansweredQuestions(now: later.add(const Duration(days: 8))), isEmpty, reason: 'trop vieux');

      final q = unansweredQuestions(now: later).single.question;
      await store.dismissReply(room, q.ts);
      expect(unansweredQuestions(now: later), isEmpty);
      expect(ContactsData.fromJson(store.data.toJson()).replyDone[room], q.ts, reason: 'synchronisé');
      await store.undoReply(room);
      expect(unansweredQuestions(now: later), hasLength(1));

      store.settings.replyReminderHours = 0;
      expect(unansweredQuestions(now: later), isEmpty, reason: 'coupé dans les réglages');
      store.settings.replyReminderHours = 3;

      await store.toggleReaction(q, '👍');
      expect(unansweredQuestions(now: later), isEmpty, reason: 'une réaction est une réponse');
    });

    test('envoi annulé : rien ne part', () async {
      await store.sendTextUndoable(r(), 'Oups');
      expect(r().timeline.last.body, 'Oups');
      expect(store.heldFor(c()), hasLength(1));
      expect(store.cancelHeld(store.heldFor(c()).single), true);
      await store.flushAllHeld();
      expect(sentTexts(), isNot(contains('Oups')));
      expect(r().timeline.any((m) => m.body == 'Oups'), false);
      final p = await SharedPreferences.getInstance();
      expect(p.getKeys().where((k) => k.startsWith('retenu.')), isEmpty);
    });

    test('l\'ordre est gardé et chaque message part une seule fois', () async {
      await store.sendTextUndoable(r(), 'un');
      await store.sendTextUndoable(r(), 'deux');
      await store.sendText(r(), 'trois');
      expect(sentTexts(), ['un', 'deux', 'trois']);
      expect(store.heldFor(c()), isEmpty);
    });

    test('part tout seul à la fin du délai', () async {
      store.settings.undoSendSeconds = 1;
      await store.sendTextUndoable(r(), 'patience');
      expect(sentTexts(), isEmpty);
      await Future.delayed(const Duration(milliseconds: 1300));
      await until(() => sentTexts().contains('patience'));
      expect(r().timeline.lastWhere((m) => m.body == 'patience').failed, false);
    });

    test('appli tuée pendant l\'attente : le message part au redémarrage, une seule fois', () async {
      final p = await SharedPreferences.getInstance();
      await p.setString('retenu.txn1',
          '{"user":"${store.myUserId}","room":"$room","text":"revenant","reply":null,"mentions":{},"due":1}');
      await p.setString('retenu.txn2', '{"user":"@autre:x","room":"$room","text":"pas à moi","due":1}');
      await store.restore();
      await until(() => sentTexts().contains('revenant'));
      await until(() => !p.getKeys().any((k) => k.startsWith('retenu.')));
      expect(sentTexts().where((t) => t == 'revenant'), hasLength(1));
      expect(sentTexts(), isNot(contains('pas à moi')));
    });
  });
}
