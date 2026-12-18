import 'dart:io';
import 'dart:convert';
import 'dart:typed_data';

import 'package:cross_file/cross_file.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:messagerie/core/models.dart';
import 'package:messagerie/core/store.dart';
import 'package:messagerie/core/settings.dart';
import 'package:messagerie/features/chat/checklist.dart';
import 'package:messagerie/features/chat/conversation_media.dart';
import 'package:messagerie/features/contacts/received_contact.dart';
import 'package:messagerie/features/media/open_file.dart';
import 'package:messagerie/features/media/pdf_page.dart';
import 'package:messagerie/features/contacts/share_contact.dart';
import 'package:messagerie/features/share/share_in.dart';
import 'package:messagerie/features/mail/mail_notify.dart';
import 'package:messagerie/features/notifications/notifications.dart';
import 'package:messagerie/features/update/updater.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_matrix.dart';

/// Parcours complet de l'appli contre un faux serveur : regroupement par personne, groupes,
/// lu / non lu, recherche, étiquettes pro / perso et ce que lit le service de notifications.
void main() {
  late FakeMatrix hs;
  late AppStore s;

  const loicWa = '@whatsapp_33611111111:test.local';
  const loicFb = '@meta_1001:test.local';
  const jason = '@whatsapp_33633333333:test.local';
  const donovan = '@whatsapp_33644444444:test.local';
  const julie = '@whatsapp_33655555555:test.local';
  const spam = '@meta_666:test.local';

  Future<void> until(bool Function() ok, [String what = '']) async {
    for (var i = 0; i < 100 && !ok(); i++) {
      await Future.delayed(const Duration(milliseconds: 30));
    }
    expect(ok(), true, reason: what);
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    hs = await FakeMatrix().start();
    hs.addRoom('!wa1:test.local',
        protocol: 'whatsapp',
        people: {loicWa: 'Loïc Martin (WA)', '@whatsappbot:test.local': 'WhatsApp bridge bot'},
        messages: [(loicWa, 'Salut, pizza ce soir ?'), (FakeMatrix.me, 'Oui !'), (loicWa, 'Super')],
        unread: 1);
    hs.addRoom('!fb1:test.local',
        protocol: 'meta', people: {loicFb: 'Loïc Martin'}, messages: [(loicFb, 'Tu as vu le match ?')], unread: 1);
    hs.addRoom('!grp:test.local',
        protocol: 'whatsapp',
        name: 'Foot du jeudi',
        people: {jason: 'Jason', donovan: 'Donovan', julie: 'Julie'},
        messages: [(jason, 'Qui vient jeudi ?'), (donovan, 'Moi'), (julie, 'Moi aussi, pizza après')]);
    hs.addRoom('!spam:test.local',
        protocol: 'meta', people: {spam: 'Vendeur Pizza'}, messages: [(spam, 'Promo pizza !!!')]);
    s = AppStore();
    await s.login(hs.url, 'moi', 'pw');
    await until(() => s.initialSyncDone, 'première synchro');
  });

  tearDown(() async {
    await s.logout();
    await hs.stop();
  });

  test('invitation d\'une passerelle : acceptée seule, la conversation apparaît', () async {
    const benoit = '@meta_2002:test.local';
    hs.invite('!fbnew:test.local', protocol: 'meta', people: {benoit: 'Benoît Test'}, messages: [(benoit, 'Coucou !')]);
    await until(() => hs.joined.contains('!fbnew:test.local'), 'invitation acceptée');
    await until(() => s.contacts().any((c) => c.name == 'Benoît Test'), 'conversation visible');
    final c = s.contacts().firstWhere((c) => c.name == 'Benoît Test');
    expect(c.rooms.single.timeline.last.body, 'Coucou !');
  });

  test('invitation : réessayée si le serveur refuse une fois', () async {
    hs.failJoins = 1;
    const ana = '@whatsapp_33677777777:test.local';
    hs.invite('!wanew:test.local', protocol: 'whatsapp', people: {ana: 'Ana Test'}, messages: [(ana, 'Hello')]);
    await until(() => hs.requests.where((r) => r.contains('/join/')).length == 1, 'premier essai');
    expect(hs.joined, isEmpty);
    await s.acceptInvites(force: true);
    await until(() => s.contacts().any((c) => c.name == 'Ana Test'), 'conversation visible après nouvel essai');
  });

  test('hors ligne : un favori n\'est jamais perdu, il part à la synchro suivante', () async {
    final loic = s.contacts().firstWhere((c) => c.name == 'Loïc Martin');
    hs.failAccountWrites = true;
    await s.toggleFavorite(loic.key); // ne plante pas
    expect(s.isFavorite(loic.key), true);
    hs.failAccountWrites = false;
    hs.push('!grp:test.local', jason, 'On joue à 20h');
    await until(() => (hs.accountData[ContactsData.type]?['favorites'] as List?)?.contains(loic.key) == true,
        'favori enregistré sur le serveur');
  });

  test('deux changements rapides arrivent dans l\'ordre au serveur', () async {
    final loic = s.contacts().firstWhere((c) => c.name == 'Loïc Martin');
    final a = s.toggleFavorite(loic.key);
    final b = s.toggleFavorite(loic.key);
    final c = s.toggleFavorite(loic.key);
    await Future.wait([a, b, c]);
    await until(() => hs.accountData[ContactsData.type] != null);
    expect((hs.accountData[ContactsData.type]!['favorites'] as List).contains(loic.key), true);
    expect(s.isFavorite(loic.key), true);
  });

  test('un évènement bizarre d\'une passerelle ne bloque jamais les autres messages', () async {
    hs.pushEvent('!wa1:test.local', {
      'type': 'm.room.message',
      'event_id': r'$bizarre',
      'sender': 42,
      'content': {'msgtype': 'm.image', 'url': 5, 'info': {'mimetype': 7, 'w': 'large'}},
    });
    hs.pushEvent('!wa1:test.local', {'type': 'm.room.member', 'state_key': 12, 'content': {'membership': 'join'}});
    hs.push('!wa1:test.local', loicWa, 'Toujours là ?');
    final r = s.rooms['!wa1:test.local']!;
    await until(() => r.timeline.any((m) => m.body == 'Toujours là ?'), 'message suivant bien reçu');
    expect(s.syncError, isNull);
    expect(r.findMsg(r'$bizarre')?.body, '📷 Photo', reason: 'la photo bizarre est quand même montrée');
  });

  test('vidéo partagée : aperçu de la passerelle et légende de vidéo gardés', () async {
    hs.pushEvent('!fb1:test.local', {
      'type': 'm.room.message',
      'sender': loicFb,
      'event_id': r'$reel',
      'content': {
        'msgtype': 'm.text',
        'body': 'https://www.facebook.com/reel/42',
        'com.beeper.linkpreviews': [
          {'matched_url': 'https://www.facebook.com/reel/42', 'og:title': 'Drôle', 'og:image': 'mxc://x/y', 'og:site_name': 'Drôles Vidéos'}
        ],
      },
    });
    hs.pushEvent('!fb1:test.local', {
      'type': 'm.room.message',
      'sender': loicFb,
      'event_id': r'$vid',
      'content': {
        'msgtype': 'm.video',
        'body': 'Regarde',
        'filename': 'v.mp4',
        'url': 'mxc://x/v',
        'info': {'thumbnail_url': 'mxc://x/t'}
      },
    });
    final r = s.rooms['!fb1:test.local']!;
    await until(() => r.timeline.any((m) => m.eventId == r'$vid'), 'vidéo reçue');
    final reel = r.timeline.firstWhere((m) => m.eventId == r'$reel');
    expect(reel.preview?['image'], 'mxc://x/y');
    expect(reel.preview?['site'], 'Drôles Vidéos');
    final vid = r.timeline.firstWhere((m) => m.eventId == r'$vid');
    expect(vid.caption, 'Regarde');
    expect(vid.thumb, 'mxc://x/t');
    // gardés dans la copie locale
    expect(Msg.fromJson(reel.toJson()).preview?['title'], 'Drôle');
  });

  test('tout message notifie : règles posées (avis MMS, autocollants, sondages), modifications jamais', () async {
    await until(() => hs.requests.contains('PUT /_matrix/client/v3/pushrules/global/override/fr.louis.edits'), 'règles posées');
    for (final id in ['fr.louis.notices', 'fr.louis.stickers', 'fr.louis.polls', 'fr.louis.polls2', 'fr.louis.edits']) {
      expect(hs.requests, contains('PUT /_matrix/client/v3/pushrules/global/override/$id'));
    }
    // la règle « modifications » passe avant les autres (posée en dernier, avec before=)
    final ids = [for (final r in kPushRules) r.$1];
    expect(ids.first, 'fr.louis.edits');
    final notices = kPushRules.firstWhere((r) => r.$1 == 'fr.louis.notices').$2;
    expect((notices['conditions'] as List).any((c) => c['pattern'] == '@*_*'), true, reason: 'pas les robots des passerelles');
    expect(notifText('m.notice', 'Waiting for attachment…'), '📷 Photo');
    expect(notifText('m.location', 'geo:1,2'), '📍 Position');
    expect(notifText('m.video', 'x.mp4'), '🎬 Vidéo');
    expect(notifText('m.audio', 'a.ogg'), '🎤 Message vocal');
  });

  test('réaction à mon message : annoncée, sans laisser la conversation en non lu', () async {
    final r = s.rooms['!wa1:test.local']!;
    final mine = r.timeline.firstWhere((m) => m.mine);
    final got = <String>[];
    s.reactionListeners.add((room, sender, key, target) => got.add('$sender $key ${target.eventId}'));
    hs.pushEvent('!wa1:test.local', {
      'type': 'm.reaction',
      'sender': loicWa,
      'event_id': r'$re1',
      'content': {
        'm.relates_to': {'rel_type': 'm.annotation', 'event_id': mine.eventId, 'key': '👍'}
      },
    }, unread: 1);
    await until(() => got.isNotEmpty, 'réaction annoncée');
    expect(got.single, '$loicWa 👍 ${mine.eventId}');
    expect(r.unread, 0, reason: 'une réaction seule ne rend pas la conversation non lue');
    await until(() => hs.requests.any((q) => q.contains('/receipt/m.read.private/')), 'accusé privé envoyé');
    expect(reactionText('Loïc', '👍', 'Oui !'), 'Loïc a réagi 👍 à « Oui ! »');
  });

  test('réaction + vrai message : la conversation reste non lue', () {
    final sync = {
      'unread_notifications': {'notification_count': 2},
      'timeline': {
        'events': [
          {'type': 'm.reaction', 'sender': '@a:x', 'event_id': r'$1'},
          {'type': 'm.room.message', 'sender': '@a:x', 'event_id': r'$2'},
        ]
      }
    };
    expect(reactionOnlyUnread(sync, '@moi:x'), isNull);
    (sync['timeline'] as Map)['events'] = [
      {'type': 'm.reaction', 'sender': '@a:x', 'event_id': r'$1'}
    ];
    sync['unread_notifications'] = {'notification_count': 1};
    expect(reactionOnlyUnread(sync, '@moi:x'), r'$1');
  });

  test('e-mails : aucune / importants / tous, expéditeurs importants gardés', () {
    expect(mailWorthNotify('off', ['a@b.fr'], 'a@b.fr'), false);
    expect(mailWorthNotify('important', ['a@b.fr'], 'A@B.fr '), true);
    expect(mailWorthNotify('important', ['a@b.fr'], 'pub@shop.com'), false);
    expect(mailWorthNotify('all', const [], 'pub@shop.com'), true);
    final st = AppSettings.fromJson({'mailNotify': 'important', 'importantSenders': ['a@b.fr'], 'notifyReactions': false});
    final back = AppSettings.fromJson(st.toJson());
    expect(back.mailNotify, 'important');
    expect(back.isImportantSender('A@b.fr'), true);
    expect(back.notifyReactions, false);
    expect(AppSettings.fromJson(null).mailNotify, 'off', reason: 'rien d\'activé sans l\'utilisateur');
  });

  test('notifications : noms de l\'appli, jamais un identifiant technique', () async {
    expect(AppStore.friendlyId('@meta_1500336220:test.local'), 'Contact Messenger');
    expect(AppStore.friendlyId('@whatsapp_lid-70094017265714:test.local'), 'Contact WhatsApp');
    expect(AppStore.friendlyId('@whatsapp_33612345678:test.local'), '+33612345678');
    expect(AppStore.friendlyId('@jason:test.local'), 'jason');
    final j = jsonDecode(s.notifNamesJson()) as Map;
    // conversation à deux : le nom du contact fusionné ; groupe : son nom, et chaque membre par son nom
    expect((j['r'] as Map)['!wa1:test.local'][0], startsWith('Loïc Martin'));
    expect((j['r'] as Map)['!grp:test.local'], ['Foot du jeudi', 1, 'WhatsApp']);
    expect((j['s'] as Map)[jason], 'Jason');
    expect((j['s'] as Map).values.any((v) => '$v'.contains('_')), false);
    expect(j['a'], isA<Map>(), reason: 'photos des contacts pour les notifications');
  });

  test('« Marketplace » : jamais le nom d\'une personne (groupe, conversation, notifications)', () async {
    expect(AppStore.isPlaceholderName('Marketplace'), true);
    expect(AppStore.isPlaceholderName('Utilisateur de Facebook'), true);
    expect(AppStore.isPlaceholderName('Donovan'), false);
    // Dono a sa conversation seul à seul ; dans un groupe Messenger la passerelle l'appelle « Marketplace »
    const dono = '@meta_4242:test.local';
    hs.addRoomLive('!fbdono:test.local', protocol: 'meta', people: {dono: 'Dono Exemple'}, messages: [(dono, 'Salut')]);
    hs.addRoomLive('!fbsoiree:test.local',
        protocol: 'meta',
        name: 'Soirée',
        people: {dono: 'Marketplace', loicFb: 'Loïc Martin', '@meta_77:test.local': 'Paul'},
        messages: [(dono, 'On se voit à 20 h ?')]);
    await until(() => s.rooms['!fbsoiree:test.local'] != null && s.rooms['!fbdono:test.local'] != null, 'salons reçus');
    final grp = s.rooms['!fbsoiree:test.local']!;
    expect(s.senderName(grp, dono), 'Dono Exemple', reason: 'le vrai nom, jamais « Marketplace »');
    final j = jsonDecode(s.notifNamesJson()) as Map;
    expect((j['s'] as Map)[dono], 'Dono Exemple', reason: 'notifications appli fermée');
    expect((j['r'] as Map)['!fbdono:test.local'][0], 'Dono Exemple');
  });

  test('liste partagée restée en « conversation » (ancienne version) : rangée dans Listes, son titre jamais pris pour le nom de la personne', () async {
    // Lou (compte de l'appli) a partagé la liste « Sin » ; une ancienne version l'a prise pour une conversation.
    // La synchro ne renvoie plus la fiche de création : seul le serveur (état du salon) sait que c'est une liste.
    const lou = '@lou:test.local';
    const liste = '!liste:test.local';
    hs.state[liste] = {
      'm.room.create|': {'type': AppStore.sharedListRoomType},
      'fr.louis.messagerie.list.meta|': {'title': 'Sin'},
      'm.room.name|': {'name': 'Sin'},
      'm.room.member|${FakeMatrix.me}': {'membership': 'join', 'displayname': 'Moi'},
      'm.room.member|$lou': {'membership': 'join', 'displayname': 'Lou'},
    };
    hs.pushRoom(liste, {
      'state': {
        'events': [
          {'type': 'm.room.name', 'state_key': '', 'content': {'name': 'Sin'}},
          {'type': 'm.room.member', 'state_key': FakeMatrix.me, 'content': {'membership': 'join', 'displayname': 'Moi'}},
          {'type': 'm.room.member', 'state_key': lou, 'content': {'membership': 'join', 'displayname': 'Lou'}},
        ]
      },
      'summary': {'m.heroes': [lou], 'm.joined_member_count': 2},
      'timeline': {'limited': false, 'events': []},
    });
    // un groupe Messenger où Lou écrit avec son propre compte (double puppet)
    hs.pushRoom('!soiree:test.local', {
      'state': {
        'events': [
          {'type': 'm.bridge', 'state_key': 'meta', 'content': {'protocol': {'id': 'meta'}}},
          {'type': 'm.room.name', 'state_key': '', 'content': {'name': 'Soirée'}},
          {'type': 'm.room.member', 'state_key': FakeMatrix.me, 'content': {'membership': 'join', 'displayname': 'Moi'}},
          {'type': 'm.room.member', 'state_key': lou, 'content': {'membership': 'join', 'displayname': 'Lou'}},
          {'type': 'm.room.member', 'state_key': '@meta_88:test.local', 'content': {'membership': 'join', 'displayname': 'Paul'}},
        ]
      },
      'summary': {'m.heroes': [lou, '@meta_88:test.local'], 'm.joined_member_count': 3},
      'timeline': {
        'limited': false,
        'events': [
          {
            'type': 'm.room.message',
            'event_id': r'$soiree1',
            'sender': lou,
            'origin_server_ts': 1700000900000,
            'content': {'msgtype': 'm.text', 'body': 'On part à 20 h'},
          }
        ]
      },
    });
    await until(() => s.rooms['!soiree:test.local'] != null, 'groupe reçu');
    await until(() => s.sharedListRooms.contains(liste) && s.rooms[liste] == null, 'liste retrouvée et sortie des conversations');
    expect(s.contacts().any((c) => c.name == 'Sin'), false, reason: 'plus de conversation « Sin »');
    await until(() => (hs.accountData[AppStore.sharedListsType]?['rooms'] as List?)?.contains(liste) == true,
        'liste notée dans le compte (autres appareils)');
    final j = jsonDecode(s.notifNamesJson()) as Map;
    expect((j['s'] as Map)[lou], 'Lou', reason: 'notifications appli fermée : le nom de la personne, jamais le titre de la liste');
    expect(s.senderName(s.rooms['!soiree:test.local']!, lou), 'Lou');
  });

  test('salon nommé entre comptes de l\'appli : son titre ne remplace pas le nom de la personne', () async {
    const jules = '@jules:test.local';
    hs.pushRoom('!courses:test.local', {
      'state': {
        'events': [
          {'type': 'm.room.create', 'state_key': '', 'content': {'room_version': '12'}},
          {'type': 'm.room.name', 'state_key': '', 'content': {'name': 'Courses'}},
          {'type': 'm.room.member', 'state_key': FakeMatrix.me, 'content': {'membership': 'join', 'displayname': 'Moi'}},
          {'type': 'm.room.member', 'state_key': jules, 'content': {'membership': 'join', 'displayname': 'Jules'}},
        ]
      },
      'summary': {'m.heroes': [jules], 'm.joined_member_count': 2},
      'timeline': {
        'limited': false,
        'events': [
          {
            'type': 'm.room.message',
            'event_id': r'$courses1',
            'sender': jules,
            'origin_server_ts': 1700000950000,
            'content': {'msgtype': 'm.text', 'body': 'Pain, lait'},
          }
        ]
      },
    });
    await until(() => s.rooms['!courses:test.local'] != null, 'salon reçu');
    expect(s.rooms['!courses:test.local']!.createType, '', reason: 'conversation ordinaire, rien à redemander au serveur');
    final j = jsonDecode(s.notifNamesJson()) as Map;
    expect((j['s'] as Map)[jules], 'Jules');
    // renommé par moi : là, c'est bien le nom que je donne à la personne
    final c = s.contacts().firstWhere((c) => c.rooms.any((r) => r.id == '!courses:test.local'));
    await s.renameContact(c.key, 'Jules Prof');
    s.notifyListeners();
    final j2 = jsonDecode(s.notifNamesJson()) as Map;
    expect((j2['s'] as Map)[jules], 'Jules Prof');
  });

  test('Perso : seulement les contacts sans autre étiquette (Pub, Famille… n\'y sont plus)', () async {
    final spamC = s.contacts().firstWhere((c) => c.name == 'Vendeur Pizza');
    expect(s.hasTag(spamC, 'perso'), true, reason: 'sans étiquette : Perso par défaut');
    final pub = await s.saveCustomTag(name: 'Pub', color: 0xFFFF0000, icon: 'campaign');
    await s.addTagTo(spamC.key, pub);
    expect(s.hasTag(s.contactByKey(spamC.key)!, 'perso'), false, reason: 'étiqueté Pub : plus dans Perso');
    expect(s.hasTag(s.contactByKey(spamC.key)!, pub), true);
    await s.addTagTo(spamC.key, 'perso');
    expect(s.hasTag(s.contactByKey(spamC.key)!, 'perso'), true, reason: 'Perso choisi à la main : reste');
    final loic = s.contacts().firstWhere((c) => c.name.startsWith('Loïc'));
    await s.addTagTo(loic.key, 'famille');
    expect(s.hasTag(s.contactByKey(loic.key)!, 'perso'), false, reason: 'Famille : idem');
  });

  test('liste en message : texte lisible partout, cases cochables, coches gardées', () async {
    final text = checklistText('Courses', [('Lait', false), ('Pain', true), ('Œufs', false)]);
    expect(text, '📝 Courses\n☐ Lait\n☑ Pain\n☐ Œufs');
    final d = parseChecklist(text)!;
    expect(d.title, 'Courses');
    expect(d.items, [('Lait', false), ('Pain', true), ('Œufs', false)]);
    // listes reçues d'ailleurs : [ ] / [x], ✅
    expect(parseChecklist('À faire\n- [ ] Appeler\n- [x] Payer')!.items, [('Appeler', false), ('Payer', true)]);
    expect(parseChecklist('Coucou\nça va ?'), isNull);
    expect(parseChecklist('☐ seule ligne'), isNull);
    final room = s.rooms['!wa1:test.local']!;
    await s.sendText(room, text);
    await until(() => hs.sent.any((m) => m['body'] == text), 'liste envoyée en texte');
    await s.setListChecks('\$liste', {0, 1}, asSent: {1});
    expect(s.data.checks['\$liste'], [0, 1]);
    await s.setListChecks('\$liste', {1}, asSent: {1});
    expect(s.data.checks.containsKey('\$liste'), false, reason: 'identique au message : rien à garder');
  });

  test('envoi sans limite de taille : fichier lu par morceaux, vraie vidéo, avancement', () async {
    final room = s.rooms['!wa1:test.local']!;
    final data = Uint8List.fromList(List.generate(300000, (i) => i % 256));
    await s.sendMedia(room, XFile.fromData(data, name: 'film.mp4'), mime: 'video/mp4', name: 'film.mp4', caption: 'Regarde');
    await until(() => hs.sent.any((m) => m['msgtype'] == 'm.video' && m['body'] == 'Regarde' && m['info']?['size'] == 300000),
        'vidéo envoyée entière');
    expect(openKind('film.mp4', null), 'video', reason: 'lue dans l\'appli');
    expect(openKind('film.mov', null), 'video');
  });

  test('vidéo envoyée : sa vignette part avec elle ; si la vignette échoue, la vidéo part quand même', () async {
    final room = s.rooms['!wa1:test.local']!;
    final dir = await Directory.systemTemp.createTemp('vignette');
    final f = File('${dir.path}/clip.mp4');
    await f.writeAsBytes(Uint8List(5000));
    s.videoThumbnailer = (path) async => (Uint8List.fromList(List.filled(1234, 7)), 360, 640);
    await s.sendMedia(room, XFile(f.path), mime: 'video/mp4', name: 'clip.mp4');
    await until(() => hs.sent.any((m) => m['msgtype'] == 'm.video' && m['info']?['size'] == 5000), 'vidéo envoyée');
    final info = hs.sent.lastWhere((m) => m['msgtype'] == 'm.video')['info'] as Map;
    expect('${info['thumbnail_url']}', startsWith('mxc://'), reason: 'vignette jointe');
    expect(info['thumbnail_info']['w'], 360);
    expect((info['w'], info['h']), (360, 640), reason: 'proportions de la vidéo (portrait)');
    // vignette impossible (format rare) : la vidéo part sans
    s.videoThumbnailer = (path) async => throw Exception('format');
    await s.sendMedia(room, XFile(f.path), mime: 'video/mp4', name: 'clip2.mp4');
    await until(() => hs.sent.any((m) => m['msgtype'] == 'm.video' && m['filename'] == 'clip2.mp4'), 'vidéo envoyée sans vignette');
    expect((hs.sent.lastWhere((m) => m['filename'] == 'clip2.mp4')['info'] as Map).containsKey('thumbnail_url'), false);
    s.videoThumbnailer = null;
    await dir.delete(recursive: true);
  });

  test('gros fichier du téléphone : envoyé entier, avancement qui progresse vraiment', () async {
    final room = s.rooms['!wa1:test.local']!;
    final dir = await Directory.systemTemp.createTemp('envoi');
    final f = File('${dir.path}/grande-video.mp4');
    const size = 6 * 1024 * 1024;
    await f.writeAsBytes(Uint8List(size));
    final seen = <double>{};
    void watch() {
      for (final m in room.timeline) {
        if (m.progress != null) seen.add(m.progress!);
      }
    }

    s.addListener(watch);
    await s.sendMedia(room, XFile(f.path), mime: 'video/mp4', name: 'grande-video.mp4');
    s.removeListener(watch);
    expect(hs.uploads.last, size, reason: 'fichier reçu en entier');
    expect(seen.where((p) => p > 0 && p < 1).length, greaterThan(3), reason: 'avancement en plusieurs étapes, pas 0 puis 100 %');
    await until(() => hs.sent.any((m) => m['msgtype'] == 'm.video' && m['info']?['size'] == size));
    await dir.delete(recursive: true);
  });

  test('partager un contact : fiche .vcf relisible, texte pour les réseaux sans fiche', () async {
    const card = SharedCard('Loïc Martin', ['+33611111111'], ['loic@exemple.fr']);
    final back = ReceivedContact.parseVcard(card.vcard())!;
    expect(back.name, 'Loïc Martin');
    expect(back.phones, ['+33611111111']);
    expect(back.emails, ['loic@exemple.fr']);
    expect(card.text(), '👤 Loïc Martin\n📞 +33611111111\n✉️ loic@exemple.fr');
    expect(card.fileName, 'Loïc_Martin.vcf');
    expect(sendsVcard(Network.whatsapp), true);
    expect(sendsVcard(Network.messenger), false);
    expect(sendsVcard(Network.instagram), false);
    // Messenger : envoyé en texte
    await sendContactCard(s.rooms['!fb1:test.local']!, card, via: s);
    await until(() => hs.sent.any((m) => m['body'] == card.text()), 'texte envoyé');
    // WhatsApp : fiche envoyée comme fichier
    await sendContactCard(s.rooms['!wa1:test.local']!, card, via: s);
    await until(() => hs.sent.any((m) => m['msgtype'] == 'm.file' && m['body'] == 'Loïc_Martin.vcf'), 'fiche envoyée');
    // le contact se retrouve avec ses numéros
    expect(SharedCard.of(s.contacts().firstWhere((c) => c.name.startsWith('Loïc')), via: s).phones, isNotEmpty);
  });

  test('partager vers Messagerie : photo avec légende, vidéo, texte seul, récents en tête', () async {
    final p = SharedPayload.fromMap({
      'files': [
        {'path': '/x/0-plage.jpg', 'name': 'plage.jpg', 'mime': 'image/jpeg', 'size': 3},
        {'path': '/x/1-film.mp4', 'name': 'film.mp4', 'mime': 'video/mp4', 'size': 3},
      ],
      'text': ' Regarde ça ',
      'tooBig': 1,
    });
    expect(p.files.length, 2);
    expect(p.files.first.isImage, true);
    expect(p.files.last.isVideo, true);
    expect(p.text, 'Regarde ça');
    expect(p.tooBig, 1);
    final room = s.rooms['!wa1:test.local']!;
    await sendShared(room, p, p.text, via: s, read: (_) async => Uint8List.fromList([1, 2, 3]));
    await until(() => hs.sent.any((m) => m['msgtype'] == 'm.image' && m['body'] == 'Regarde ça' && m['filename'] == 'plage.jpg'),
        'photo avec légende');
    await until(() => hs.sent.any((m) => m['msgtype'] == 'm.video' && m['body'] == 'film.mp4'), 'vraie vidéo, sans légende');
    // lien partagé depuis le navigateur : titre + lien, envoyé en texte
    final link = SharedPayload.fromMap({'text': 'https://exemple.fr/a', 'subject': 'Un article'});
    expect(link.text, 'Un article\nhttps://exemple.fr/a');
    await sendShared(room, link, link.text, via: s);
    await until(() => hs.sent.any((m) => m['body'] == 'Un article\nhttps://exemple.fr/a'), 'texte envoyé');
    expect(SharedPayload.fromMap({'files': [], 'text': ''}).isEmpty, true);
    final cands = shareCandidates(s);
    expect(cands.map((c) => c.name), contains('Foot du jeudi'), reason: 'on peut partager dans un groupe');
    for (var i = 1; i < cands.length; i++) {
      expect(cands[i - 1].lastTs >= cands[i].lastTs, true, reason: 'les plus récents d\'abord');
    }
  });

  test('légende reçue sur une photo ou un fichier (WhatsApp, Messenger…)', () async {
    hs.pushEvent('!wa1:test.local', {
      'type': 'm.room.message',
      'sender': loicWa,
      'event_id': r'$legende1',
      'content': {'msgtype': 'm.image', 'body': 'Coucou de la plage', 'filename': 'IMG_1.jpg', 'url': 'mxc://test.local/a', 'info': {'mimetype': 'image/jpeg'}},
    });
    hs.pushEvent('!wa1:test.local', {
      'type': 'm.room.message',
      'sender': loicWa,
      'event_id': r'$legende2',
      'content': {'msgtype': 'm.file', 'body': 'Le devis', 'filename': 'devis.pdf', 'url': 'mxc://test.local/b', 'info': {'mimetype': 'application/pdf'}},
    });
    final r = s.rooms['!wa1:test.local']!;
    await until(() => r.timeline.any((m) => m.caption == 'Le devis'), 'légende du fichier');
    final img = r.timeline.firstWhere((m) => m.caption == 'Coucou de la plage');
    expect(img.body, '📷 Photo');
    expect(r.timeline.firstWhere((m) => m.caption == 'Le devis').body, '📎 devis.pdf');
  });

  test('mauvais mot de passe refusé', () async {
    final other = AppStore();
    await expectLater(other.login(hs.url, 'moi', 'faux'), throwsA(anything));
  });

  test('une personne = une conversation, tous réseaux confondus', () {
    final cs = s.contacts();
    final loic = cs.firstWhere((c) => c.name == 'Loïc Martin');
    expect(loic.rooms.length, 2, reason: 'WhatsApp + Messenger regroupés');
    expect(s.networksOf(loic), {Network.whatsapp, Network.messenger});
    expect(cs.length, 3); // Loïc, le groupe, le vendeur
  });

  test('groupe : reconnu, participants triés, nom gardé', () {
    final g = s.contacts().firstWhere((c) => c.name == 'Foot du jeudi');
    final r = g.rooms.single;
    expect(s.isGroup(r), true);
    expect(s.groupMembers(r).map((u) => s.senderName(r, u)), ['Donovan', 'Jason', 'Julie']);
    expect(s.membersLabel(g), 'Donovan, Jason, Julie');
    final loic = s.contacts().firstWhere((c) => c.name == 'Loïc Martin');
    expect(loic.rooms.any(s.isGroup), false, reason: 'le robot du pont ne compte pas comme participant');
  });

  test('lu : accusé envoyé au serveur sur le dernier message', () async {
    final loic = s.contacts().firstWhere((c) => c.name == 'Loïc Martin');
    s.markRead(loic);
    expect(loic.rooms.every((r) => r.unread == 0), true);
    await until(() => hs.receipts.length == 2, 'deux accusés (WhatsApp et Messenger)');
    expect(hs.receipts['!wa1:test.local'], '\$!wa1:test.local-2');
    expect(s.pendingReceipts, isEmpty);
  });

  test('lu hors ligne : accusé renvoyé à la synchro suivante', () async {
    hs.failReceipts = true;
    final loic = s.contacts().firstWhere((c) => c.name == 'Loïc Martin');
    s.markRead(loic);
    await until(() => s.pendingReceipts.length == 2, 'accusés gardés en attente');
    expect(hs.receipts, isEmpty);
    hs.failReceipts = false;
    hs.push('!grp:test.local', jason, 'Nouveau message ailleurs');
    await until(() => hs.receipts.length == 2 && s.pendingReceipts.isEmpty, 'accusés renvoyés');
  });

  test('non lu bloqué : réaction arrivée après le dernier message → lu jusqu\'à elle', () async {
    const room = '!wa1:test.local';
    hs.push(room, loicWa, 'Tu viens ?', eventId: r'$q1', unread: 1);
    await until(() => s.rooms[room]!.findMsg(r'$q1') != null);
    hs.pushEvent(room, {
      'type': 'm.reaction',
      'event_id': r'$r1',
      'sender': loicWa,
      'content': {
        'm.relates_to': {'rel_type': 'm.annotation', 'event_id': r'$q1', 'key': '👍'}
      },
    }, unread: 2);
    await until(() => s.rooms[room]!.unread == 2);
    final loic = s.contacts().firstWhere((c) => c.name == 'Loïc Martin');
    s.markRead(loic);
    await until(() => hs.privateReceipts[room] == r'$r1', 'accusé privé jusqu\'à la réaction');
    expect(hs.receipts[room], r'$q1', reason: 'accusé public sur le dernier vrai message (coches bleues)');
    expect(s.pendingReceipts, isEmpty);
  });

  test('non lu bloqué : modification / vote / avis invisibles comptés par le serveur', () async {
    const room = '!fb1:test.local';
    hs.pushEvent(room, {
      'type': 'org.matrix.msc3381.poll.response',
      'event_id': r'$vote',
      'sender': loicFb,
      'content': {
        'm.relates_to': {'rel_type': 'm.reference', 'event_id': r'$inconnu'},
        'org.matrix.msc3381.poll.response': {'answers': ['a']}
      },
    }, unread: 2);
    await until(() => s.rooms[room]!.unread == 2);
    s.markRead(s.contacts().firstWhere((c) => c.name == 'Loïc Martin'));
    await until(() => hs.privateReceipts[room] == r'$vote');
    expect(s.rooms[room]!.unread, 0);
  });

  test('non lu sans message chargé : lu jusqu\'au dernier évènement du serveur', () async {
    const room = '!fb1:test.local';
    final r = s.rooms[room]!;
    r.timeline.clear();
    r.lastEventId = null;
    r.unread = 3;
    hs.latestEvent[room] = r'$dernier';
    s.markRead(s.contacts().firstWhere((c) => c.name == 'Loïc Martin'));
    expect(r.unread, 0);
    await until(() => hs.receipts[room] == r'$dernier', 'accusé sur le dernier évènement');
  });

  test('accusé privé hors ligne : renvoyé à la synchro suivante', () async {
    const room = '!wa1:test.local';
    hs.pushEvent(room, {
      'type': 'm.reaction',
      'event_id': r'$r2',
      'sender': loicWa,
      'content': {
        'm.relates_to': {'rel_type': 'm.annotation', 'event_id': '\$!wa1:test.local-2', 'key': '❤️'}
      },
    }, unread: 2);
    await until(() => s.rooms[room]!.unread == 2);
    hs.failReceipts = true;
    s.markRead(s.contacts().firstWhere((c) => c.name == 'Loïc Martin'));
    await until(() => s.pendingReceipts.containsKey('$room|p'), 'accusé privé gardé');
    hs.failReceipts = false;
    hs.push('!grp:test.local', jason, 'Réveil');
    await until(() => hs.privateReceipts[room] == r'$r2' && s.pendingReceipts.isEmpty, 'accusé privé renvoyé');
  });

  test('lu sur WhatsApp (téléphone) jusqu\'au dernier message : la réaction après ne laisse pas « non lu »', () async {
    const room = '!grp:test.local';
    hs.push(room, julie, 'Il a enfin redormi', eventId: r'$dodo', unread: 1);
    await until(() => s.rooms[room]!.findMsg(r'$dodo') != null);
    hs.pushEvent(room, {
      'type': 'm.reaction',
      'event_id': r'$coeur',
      'sender': jason,
      'content': {
        'm.relates_to': {'rel_type': 'm.annotation', 'event_id': r'$dodo', 'key': '❤️'}
      },
    }, unread: 2);
    await until(() => s.rooms[room]!.unread == 2);
    hs.pushReceipt(room, r'$dodo', FakeMatrix.me, DateTime.now().millisecondsSinceEpoch);
    await until(() => hs.privateReceipts[room] == r'$coeur', 'compteur remis à zéro jusqu\'à la réaction');
    expect(s.rooms[room]!.unread, 0);
  });

  test('après mise à jour (dernier évènement inconnu) : lu jusqu\'au dernier évènement du serveur', () async {
    const room = '!wa1:test.local';
    final r = s.rooms[room]!;
    r.lastEventId = null;
    r.unread = 3;
    hs.latestEvent[room] = r'$cache';
    s.markRead(s.contacts().firstWhere((c) => c.name == 'Loïc Martin'));
    await until(() => hs.privateReceipts[room] == r'$cache');
    expect(hs.receipts[room], '\$!wa1:test.local-2', reason: 'accusé public sur le dernier message affiché');
  });

  test('cache : le dernier évènement est gardé au redémarrage', () {
    final r = RoomInfo('!x:test.local')..lastEventId = r'$fin';
    expect(RoomInfo.fromJson(jsonDecode(jsonEncode(r.toJson()))).lastEventId, r'$fin');
  });

  test('nouveau message : compteur de non lus mis à jour', () async {
    hs.push('!grp:test.local', donovan, 'On commence à 19h', unread: 1);
    await until(() => s.rooms['!grp:test.local']!.unread == 1);
    expect(s.rooms['!grp:test.local']!.timeline.last.body, 'On commence à 19h');
  });

  test('photo MMS : « Waiting for attachment » remplacé par la photo, sans « modifié »', () async {
    const room = '!wa1:test.local';
    hs.pushEvent(room, {
      'type': 'm.room.message',
      'event_id': r'$mms1',
      'sender': loicWa,
      'content': {'msgtype': 'm.notice', 'body': 'Waiting for attachment 8444.jpg'},
    });
    await until(() => s.rooms[room]!.findMsg(r'$mms1') != null);
    for (final url in ['mxc://test.local/mini', 'mxc://test.local/grande']) {
      hs.pushEvent(room, {
        'type': 'm.room.message',
        'event_id': '\$edit-$url',
        'sender': loicWa,
        'content': {
          'msgtype': 'm.image',
          'body': '* 8444.jpg',
          'url': url,
          'm.new_content': {'msgtype': 'm.image', 'body': '8444.jpg', 'url': url, 'info': {'mimetype': 'image/jpeg', 'w': 800, 'h': 600}},
          'm.relates_to': {'rel_type': 'm.replace', 'event_id': r'$mms1'},
        },
      });
      await until(() => s.rooms[room]!.findMsg(r'$mms1')!.mxc == url, 'photo $url');
    }
    final m = s.rooms[room]!.findMsg(r'$mms1')!;
    expect(m.msgtype, 'm.image');
    expect(m.isImage, true);
    expect(m.edited, false);
    expect(m.width, 800);
    // une vraie modification de texte garde « modifié »
    hs.pushEvent(room, {
      'type': 'm.room.message',
      'event_id': r'$txt-edit',
      'sender': loicWa,
      'content': {
        'msgtype': 'm.text',
        'body': '* Super !',
        'm.new_content': {'msgtype': 'm.text', 'body': 'Super !'},
        'm.relates_to': {'rel_type': 'm.replace', 'event_id': s.rooms[room]!.timeline.firstWhere((x) => x.body == 'Super').eventId},
      },
    });
    await until(() => s.rooms[room]!.timeline.any((x) => x.body == 'Super !' && x.edited));
  });

  test('notifications : rien pour l\'historique rapatrié par une passerelle, oui pour un nouveau message', () async {
    const room = '!wa1:test.local';
    final got = <String>[];
    void l(Contact c, RoomInfo r, Msg m) => got.add(m.body);
    s.incomingListeners.add(l);
    hs.pushEvent(room, {
      'type': 'm.room.message',
      'event_id': r'$vieux',
      'sender': loicWa,
      'origin_server_ts': DateTime.now().subtract(const Duration(days: 40)).millisecondsSinceEpoch,
      'content': {'msgtype': 'm.text', 'body': 'Message d\'il y a un mois'},
    }, unread: 3);
    await until(() => s.rooms[room]!.findMsg(r'$vieux') != null);
    hs.push(room, loicWa, 'Tout nouveau', unread: 4);
    await until(() => got.isNotEmpty, 'notification du nouveau message');
    s.incomingListeners.remove(l);
    expect(got, ['Tout nouveau']);
  });

  test('tirer pour actualiser : une synchronisation part tout de suite', () async {
    final before = s.syncCount;
    final t = DateTime.now();
    await s.refresh();
    expect(s.syncCount, greaterThan(before));
    expect(DateTime.now().difference(t).inSeconds, lessThan(10));
  });

  test('recherche : trouve partout, sauf chez les contacts bloqués', () async {
    var r = await s.searchMessages('PIZZA');
    expect(r.length, 3, reason: 'Loïc, le groupe et le vendeur');
    final vendeur = s.contacts().firstWhere((c) => c.name == 'Vendeur Pizza');
    await s.block(vendeur.key);
    r = await s.searchMessages('pizza');
    expect(r.map((e) => e.$1.name).toSet(), {'Loïc Martin', 'Foot du jeudi'});
    expect(await s.searchMessages('   '), isEmpty, reason: 'champ vide : aucun résultat');
    // accents ignorés
    expect((await s.searchMessages('qui VIENT jeudi')).length, 1);
  });

  test('rechercher dans une conversation : seulement ses réseaux à elle', () async {
    final loic = s.contacts().firstWhere((c) => c.name == 'Loïc Martin');
    final r = await s.searchIn(loic, 'pizza');
    expect(r, isNotEmpty);
    final ids = loic.rooms.map((x) => x.id).toSet();
    expect(r.every((m) => ids.contains(m.roomId)), true, reason: 'pas les messages du groupe ni du vendeur');
    for (var i = 1; i < r.length; i++) {
      expect(r[i - 1].ts >= r[i].ts, true, reason: 'le plus récent d\'abord');
    }
  });

  test('PDF reçu : reconnu (type ou nom) pour s\'ouvrir dans l\'appli', () {
    Msg f(String body, String? mime) =>
        Msg(eventId: 'p', roomId: '!r', sender: '@a', ts: 1, body: body, msgtype: 'm.file', mine: false)
          ..mxc = 'mxc://a/p'
          ..mimetype = mime;
    expect(isPdf(f('📎 Devis.PDF', null)), true);
    expect(isPdf(f('📎 facture', 'application/pdf')), true);
    expect(isPdf(f('📎 photo.zip', 'application/zip')), false);
    expect(isPdf(Msg(eventId: 'q', roomId: '!r', sender: '@a', ts: 1, body: 'a.pdf', msgtype: 'm.text', mine: false)), false,
        reason: 'un texte qui finit par .pdf n\'est pas un fichier');
  });

  test('écrire à un numéro : la conversation existante est retrouvée (06…, +33…, espaces)', () {
    final loic = s.contacts().firstWhere((c) => c.name == 'Loïc Martin');
    expect(s.chatForPhone('06 11 11 11 11')?.key, loic.key);
    expect(s.chatForPhone('+33611111111')?.key, loic.key);
    expect(s.chatForPhone('0699999999'), isNull, reason: 'numéro inconnu : nouvelle conversation');
    expect(s.chatForPhone('12'), isNull);
  });

  test('photos, liens et fichiers d\'une conversation', () {
    Msg m(String id, String type, String body, {String? mxc, int ts = 1}) =>
        Msg(eventId: id, roomId: '!r', sender: '@a', ts: ts, body: body, msgtype: type, mine: false)..mxc = mxc;
    final all = ConvMedia.of([
      m('1', 'm.image', '📷 Photo', mxc: 'mxc://a/1', ts: 1),
      m('2', 'm.text', 'Regarde https://exemple.fr/a. et https://youtu.be/x', ts: 2),
      m('3', 'm.file', '📎 devis.pdf', mxc: 'mxc://a/3', ts: 3),
      m('4', 'm.video', '🎬 Vidéo', mxc: 'mxc://a/4', ts: 4),
      m('5', 'm.text', 'encore https://exemple.fr/a', ts: 5),
    ]);
    expect(all.media.map((x) => x.eventId), ['4', '1'], reason: 'photos et vidéos, le plus récent d\'abord');
    expect(all.files.single.eventId, '3');
    expect(all.links.map((x) => x.$1), ['https://exemple.fr/a', 'https://youtu.be/x'], reason: 'sans doublon ni ponctuation');
  });

  test('pro / perso : pro coupé, le service d\'arrière-plan suit l\'heure', () async {
    final loic = s.contacts().firstWhere((c) => c.name == 'Loïc Martin');
    await s.setTags(loic.key, {'pro'});
    expect(s.hasTag(s.contactByKey(loic.key)!, 'pro'), true);
    expect(s.isProRoom(loic.rooms.first, contactKey: loic.key), true);

    await s.setFocusMode('work_off');
    expect(s.contacts().any((c) => c.key == loic.key), false, reason: 'pro masqué en Off travail');
    final p = await SharedPreferences.getInstance();
    expect(p.getStringList('proMuteRooms'), containsAll(['!wa1:test.local', '!fb1:test.local']));
    expect(mutedRoomsNow(p, DateTime(2026, 12, 7, 10)), contains('!wa1:test.local'));

    // horaires automatiques : coupé le soir, de nouveau notifié le lendemain matin sans rouvrir l'appli
    await s.setFocusMode('auto');
    expect(mutedRoomsNow(p, DateTime(2026, 12, 7, 22)), contains('!wa1:test.local')); // lundi 22 h
    expect(mutedRoomsNow(p, DateTime(2026, 12, 8, 10)), isNot(contains('!wa1:test.local'))); // mardi 10 h
    expect(mutedRoomsNow(p, DateTime(2026, 12, 6, 10)), contains('!wa1:test.local')); // dimanche

    // exception : passe en Off travail, pas en Totalement off
    await s.setException(loic.key, true);
    await s.setFocusMode('work_off');
    expect(p.getStringList('proMuteRooms') ?? const [], isNot(contains('!wa1:test.local')));
    await s.setFocusMode('all_off');
    expect(p.getStringList('proMuteRooms'), contains('!wa1:test.local'));

    // tout voir
    await s.setFocusMode('on');
    expect(mutedRoomsNow(p, DateTime(2026, 12, 7, 22)), isNot(contains('!wa1:test.local')));
    expect(s.contacts().any((c) => c.key == loic.key), true);
  });

  test('couper une conversation : 1 h ou toujours, appli ouverte ou fermée, puis réactiver', () async {
    final loic = s.contacts().firstWhere((c) => c.name == 'Loïc Martin');
    final wa = s.rooms['!wa1:test.local']!;
    final p = await SharedPreferences.getInstance();
    await s.setConvMuted(loic.key, d: const Duration(hours: 1));
    expect(s.isRoomMuted(wa, contactKey: loic.key), true);
    expect(s.mutedUntil(loic.key), isNotNull);
    final now = DateTime.now();
    expect(mutedRoomsNow(p, now), containsAll(['!wa1:test.local', '!fb1:test.local']), reason: 'tous ses réseaux');
    expect(mutedRoomsNow(p, now.add(const Duration(hours: 2))), isNot(contains('!wa1:test.local')), reason: 'revient tout seul');
    await s.setConvMuted(loic.key);
    expect(mutedRoomsNow(p, now.add(const Duration(days: 400))), contains('!wa1:test.local'), reason: 'toujours');
    expect((hs.accountData[ContactsData.type]?['muted'] as Map?)?[loic.key], 0, reason: 'gardé dans le compte (tous les appareils)');
    // coupée, mais toujours visible sur l'accueil, même pendant les heures « Off travail »
    await s.setFocusMode('all_off');
    expect(s.contacts().any((c) => c.key == loic.key), true);
    await s.setFocusMode('on');
    await s.setConvMuted(loic.key, on: false);
    expect(s.isRoomMuted(wa, contactKey: loic.key), false);
    expect(mutedRoomsNow(p, now), isNot(contains('!wa1:test.local')));
  });

  test('transférer un message : texte, et photo sans la re-télécharger', () async {
    final fb = s.rooms['!fb1:test.local']!;
    final photo = Msg(eventId: r'$photoX', roomId: '!wa1:test.local', sender: loicWa, ts: 1, body: '📷 Photo', msgtype: 'm.image', mine: false)
      ..mxc = 'mxc://test.local/photoX'
      ..mimetype = 'image/jpeg';
    await s.forwardMsg(fb, photo);
    await until(() => hs.sent.any((m) => m['msgtype'] == 'm.image' && m['url'] == 'mxc://test.local/photoX'), 'même photo transférée');
    final txt = Msg(eventId: r'$t', roomId: '!wa1:test.local', sender: loicWa, ts: 1, body: 'Rendez-vous à 18 h', msgtype: 'm.text', mine: false);
    await s.forwardMsg(fb, txt);
    await until(() => hs.sent.any((m) => m['body'] == 'Rendez-vous à 18 h'), 'texte transféré');
  });

  test('« écrit… » : reçu de la personne (jamais de soi), envoyé pendant la frappe', () async {
    final loic = s.contacts().firstWhere((c) => c.name == 'Loïc Martin');
    hs.pushTyping('!wa1:test.local', [loicWa, s.myUserId!]);
    await until(() => s.typingIn(loic).isNotEmpty, 'Loïc écrit');
    expect(s.typingIn(loic), ['Loïc Martin']);
    hs.pushTyping('!wa1:test.local', []);
    await until(() => s.typingIn(loic).isEmpty, 'a fini');
    final wa = s.rooms['!wa1:test.local']!;
    await s.sendTyping(wa, true);
    expect(hs.typingSent['!wa1:test.local'], true);
    await s.sendTyping(wa, false);
    expect(hs.typingSent['!wa1:test.local'], false);
  });

  test('modifier un message envoyé : délai du réseau respecté, correction envoyée à la passerelle', () async {
    final wa = s.rooms['!wa1:test.local']!;
    final now = DateTime.now();
    final m = Msg(eventId: r'$moi1', roomId: wa.id, sender: s.myUserId!, ts: now.millisecondsSinceEpoch, body: 'A demain', msgtype: 'm.text', mine: true);
    expect(s.canEdit(m), true);
    expect(s.canEdit(m, now.add(const Duration(minutes: 20))), false, reason: 'WhatsApp : 15 minutes');
    final autre = Msg(eventId: r'$lui', roomId: wa.id, sender: loicWa, ts: now.millisecondsSinceEpoch, body: 'x', msgtype: 'm.text', mine: false);
    expect(s.canEdit(autre), false, reason: 'jamais le message de quelqu\'un d\'autre');
    expect(await s.editMessage(m, 'À demain 18 h'), true);
    expect(m.body, 'À demain 18 h');
    await until(
        () => hs.sent.any((e) =>
            e['m.relates_to']?['rel_type'] == 'm.replace' &&
            e['m.relates_to']?['event_id'] == r'$moi1' &&
            e['m.new_content']?['body'] == 'À demain 18 h'),
        'modification envoyée');
  });

  test('message important, message épinglé, répondre en privé à quelqu\'un d\'un groupe', () async {
    final loic = s.contacts().firstWhere((c) => c.name == 'Loïc Martin');
    final m = s.mergedTimeline(loic).last;
    await s.toggleStar(m);
    expect(s.isStarred(m.eventId), true);
    expect(s.starredIn(loic).single.$1, m.eventId);
    final groupe = s.contacts().firstWhere((c) => c.name == 'Foot du jeudi');
    expect(s.starredIn(groupe), isEmpty, reason: 'seulement ceux de la conversation');
    await until(() => (hs.accountData[ContactsData.type]?['starred'] as Map?)?.containsKey(m.eventId) == true, 'gardé dans le compte');
    await s.toggleStar(m);
    expect(s.isStarred(m.eventId), false);

    await s.setPinnedMsg(loic.key, m);
    expect(s.pinnedMsgOf(loic)?.eventId, m.eventId);
    expect(s.isPinnedMsg(loic, m), true);
    await s.setPinnedMsg(loic.key, null);
    expect(s.pinnedMsgOf(loic), isNull);

    expect(s.directWith(loicWa)?.key, loic.key, reason: 'Loïc écrit dans un groupe : on retrouve sa conversation');
    expect(s.directWith('@whatsapp_inconnu:test.local'), isNull);
  });

  test('groupe : « Lu par » chaque personne avec l\'heure, et qui n\'a pas encore lu', () async {
    hs.push('!grp:test.local', FakeMatrix.me, 'Je ramène le ballon', eventId: r'$ballon', unread: 0);
    final g = s.rooms['!grp:test.local']!;
    await until(() => g.findMsg(r'$ballon') != null, 'mon message');
    final m = g.findMsg(r'$ballon')!;
    hs.pushReceipt('!grp:test.local', r'$ballon', jason, 1000);
    hs.pushReceipt('!grp:test.local', r'$ballon', julie, 900);
    hs.pushReceipt('!grp:test.local', r'$ballon', '@whatsappbot:test.local', 800);
    await until(() => s.readersOf(m).length == 2, 'Jason et Julie');
    expect(s.readersOf(m).map((x) => x.$1), ['Julie', 'Jason'], reason: 'dans l\'ordre de lecture, sans le robot');
    expect(s.readersOf(m).first.$2, 900);
    expect(s.notReadYet(m), ['Donovan']);
  });

  test('non lus par puce de l\'accueil : Tout, étiquette, réseau', () async {
    final all = s.unreadForChip(tag: 'all');
    expect(all, greaterThan(0));
    final loic = s.contacts().firstWhere((c) => c.name == 'Loïc Martin');
    await s.setTags(loic.key, {'famille'});
    expect(s.unreadForChip(tag: 'famille'), AppStore.unreadSum([s.contactByKey(loic.key)!]));
    expect(s.unreadForChip(network: Network.instagram), 0);
    expect(s.unreadForChip(network: Network.messenger), greaterThan(0));
  });

  test('tous les formats de fichier : bon type à l\'envoi, ouverture dans l\'appli ou ailleurs', () {
    expect(mimeForName('Compte rendu.DOCX'), contains('wordprocessingml'));
    expect(mimeForName('photo.HEIC'), 'image/heic');
    expect(mimeForName('inconnu.xyz', 'application/x-truc'), 'application/x-truc');
    expect(mimeForName('inconnu.xyz'), 'application/octet-stream');
    expect(openKind('a.pdf', null), 'pdf');
    expect(openKind('a.png', null), 'image');
    expect(openKind('notes.txt', null), 'text');
    expect(openKind('data.csv', null), 'text');
    expect(openKind('tableur.xlsx', null), 'other', reason: 'Excel : ouvert avec une autre appli');
    expect(openKind('fiche.vcf', null), 'other');
    expect(openKind('film.mkv', null), 'other');
    expect(openKind('chanson.mp3', null), 'audio', reason: 'musique lue dans l\'appli');
  });

  test('position et sondage : vrais sur WhatsApp, lien / texte numéroté ailleurs ; reçus touchables', () async {
    final wa = s.rooms['!wa1:test.local']!, fb = s.rooms['!fb1:test.local']!;
    await s.sendLocation(wa, 48.8584, 2.2945);
    await until(() => hs.sent.any((m) => m['msgtype'] == 'm.location' && m['geo_uri'] == 'geo:48.858400,2.294500'), 'position WhatsApp');
    await s.sendLocation(fb, 48.8584, 2.2945);
    await until(() => hs.sent.any((m) => m['msgtype'] == 'm.text' && '${m['body']}'.contains('maps.google.com/?q=48.858400,2.294500')),
        'lien carte sur Messenger');
    await s.sendPoll(wa, 'Pizza ou sushi ?', ['Pizza', 'Sushi', '']);
    await until(() => hs.sent.any((m) => '${m['_path']}'.contains('poll.start') &&
        (m['org.matrix.msc3381.poll.start']['answers'] as List).length == 2), 'vrai sondage WhatsApp');
    await s.sendPoll(fb, 'Pizza ou sushi ?', ['Pizza', 'Sushi']);
    await until(() => hs.sent.any((m) => m['body'] == '📊 Sondage : Pizza ou sushi ?\n1. Pizza\n2. Sushi\n${AppStore.textPollHint}'),
        'texte numéroté sur Messenger');
    final parsed = AppStore.textPoll('📊 Sondage : Pizza ou sushi ?\n1. Pizza\n2. Sushi\n${AppStore.textPollHint}')!;
    expect(parsed.$1, 'Pizza ou sushi ?');
    expect(parsed.$2, ['Pizza', 'Sushi']);
    // sondage en texte : cocher = réaction 2️⃣ (aucun message), cocher l'autre remplace, recocher retire
    final tp = Msg(eventId: r'$tp', roomId: '!fb1:test.local', sender: s.myUserId!, ts: 1, msgtype: 'm.text', mine: true,
        body: '📊 Sondage : Pizza ou sushi ?\n1. Pizza\n2. Sushi\n${AppStore.textPollHint}');
    fb.timeline.add(tp);
    final textsBefore = hs.sent.where((m) => m['msgtype'] == 'm.text').length;
    await s.votePoll(tp, '2');
    expect(s.myPollChoices(tp), {'2'});
    await until(() => hs.sent.any((m) => m['m.relates_to']?['key'] == '2️⃣'), 'réaction 2️⃣');
    await s.votePoll(tp, '1');
    expect(s.myPollChoices(tp), {'1'});
    await s.votePoll(tp, '1');
    expect(s.myPollChoices(tp), isEmpty);
    expect(hs.sent.where((m) => m['msgtype'] == 'm.text').length, textsBefore, reason: 'voter n\'écrit aucun message');
    expect(() => s.sendPoll(wa, 'Seul choix ?', ['Oui']), throwsArgumentError);
    // reçus : position touchable (carte), sondage avec ses choix, vote envoyé
    hs.pushEvent('!wa1:test.local', {
      'type': 'm.room.message',
      'event_id': r'$loc1',
      'sender': loicWa,
      'origin_server_ts': DateTime.now().millisecondsSinceEpoch,
      'content': {'msgtype': 'm.location', 'body': 'Location', 'geo_uri': 'geo:43.2965,5.3698;u=12'},
    });
    hs.pushEvent('!wa1:test.local', {
      'type': 'org.matrix.msc3381.poll.start',
      'event_id': r'$poll1',
      'sender': loicWa,
      'origin_server_ts': DateTime.now().millisecondsSinceEpoch,
      'content': {
        'org.matrix.msc3381.poll.start': {
          'question': {'org.matrix.msc1767.text': 'On se voit quand ?'},
          'answers': [
            {'id': 'a', 'org.matrix.msc1767.text': 'Samedi'},
            {'id': 'b', 'org.matrix.msc1767.text': 'Dimanche'}
          ],
        },
      },
    });
    await until(() => wa.findMsg(r'$loc1') != null && wa.findMsg(r'$poll1') != null, 'position et sondage reçus');
    expect(wa.findMsg(r'$loc1')!.preview?['geo'], '43.2965,5.3698');
    final poll = wa.findMsg(r'$poll1')!;
    expect(poll.preview?['pollQ'], 'On se voit quand ?');
    expect(poll.body, contains('Samedi'));
    expect(await s.votePoll(poll, 'b'), true);
    await until(() => hs.sent.any((m) => '${m['_path']}'.contains('poll.response') &&
        m['m.relates_to']['event_id'] == r'$poll1' && (m['org.matrix.msc3381.poll.response']['answers'] as List).first == 'b'), 'vote');
    expect(s.myPollChoices(poll), {'b'});
    // vote d'une autre personne reçu, puis changé : compté une seule fois, sur son dernier choix
    hs.pushEvent('!wa1:test.local', {
      'type': 'org.matrix.msc3381.poll.response',
      'event_id': r'$v1',
      'sender': loicWa,
      'origin_server_ts': DateTime.now().millisecondsSinceEpoch,
      'content': {
        'm.relates_to': {'rel_type': 'm.reference', 'event_id': r'$poll1'},
        'org.matrix.msc3381.poll.response': {'answers': ['a']},
      },
    });
    await until(() => wa.pollVotes(r'$poll1')['a']?.contains(loicWa) ?? false, 'vote de Loïc');
    hs.pushEvent('!wa1:test.local', {
      'type': 'org.matrix.msc3381.poll.response',
      'event_id': r'$v2',
      'sender': loicWa,
      'origin_server_ts': DateTime.now().millisecondsSinceEpoch,
      'content': {
        'm.relates_to': {'rel_type': 'm.reference', 'event_id': r'$poll1'},
        'org.matrix.msc3381.poll.response': {'answers': ['b']},
      },
    });
    await until(() => wa.pollVotes(r'$poll1')['b']?.length == 2, 'Loïc change pour Dimanche');
    expect(wa.pollVotes(r'$poll1')['a'] ?? {}, isEmpty);
    expect(wa.reactionsFor(r'$poll1'), isEmpty, reason: 'les votes ne s\'affichent pas comme des réactions');
    // recocher le même choix retire mon vote
    await s.votePoll(poll, 'b');
    expect(s.myPollChoices(poll), isEmpty);
    expect(AppStore.geoOf({'geo_uri': 'geo:abc'}), null);
    expect(AppStore.geoOf({'org.matrix.msc3488.location': {'uri': 'geo:1.5,-2.25'}}), '1.5,-2.25');
  });

  test('bloqué : jamais notifié par le service', () async {
    final vendeur = s.contacts().firstWhere((c) => c.name == 'Vendeur Pizza');
    await s.block(vendeur.key);
    hs.push('!wa1:test.local', loicWa, 'déclenche une synchro');
    final p = await SharedPreferences.getInstance();
    await until(() => (p.getStringList('blockedRooms') ?? const []).contains('!spam:test.local'));
    expect(mutedRoomsNow(p, DateTime.now()), contains('!spam:test.local'));
    expect(s.contacts().any((c) => c.key == vendeur.key), false);
  });

  test('étiquettes cumulables', () async {
    final loic = s.contacts().firstWhere((c) => c.name == 'Loïc Martin');
    await s.setTags(loic.key, {'pro', 'famille'});
    final c = s.contactByKey(loic.key)!;
    expect(s.hasTag(c, 'pro') && s.hasTag(c, 'famille'), true);
    await s.removeTagFrom(loic.key, 'pro');
    expect(s.hasTag(s.contactByKey(loic.key)!, 'pro'), false);
    expect(s.hasTag(s.contactByKey(loic.key)!, 'famille'), true);
  });

  test('mention @prénom : lien vers la bonne personne', () async {
    final r = s.rooms['!grp:test.local']!;
    await s.sendText(r, '@Jason tu prends le ballon ? <3', mentions: {'@Jason': jason, '@Julie': julie});
    await until(() => hs.sent.isNotEmpty);
    final m = hs.sent.single;
    expect(m['body'], '@Jason tu prends le ballon ? <3');
    expect(m['m.mentions'], {'user_ids': [jason]}, reason: 'Julie pas citée dans le texte');
    expect(m['formatted_body'], '<a href="https://matrix.to/#/$jason">@Jason</a> tu prends le ballon ? &lt;3');
    await until(() => !r.timeline.last.pending, 'message confirmé');
    expect(r.timeline.last.failed, false);
  });

  group('sans serveur', () {
    test('copie locale : non lu forcé, « Lu », numéro gardés ; pas de trou dans l\'historique', () {
      final r = RoomInfo('!x:t')
        ..markedUnread = true
        ..othersReadMsgTs = 5
        ..othersReadAt = 6
        ..myReadMsgTs = 7
        ..bridgeChannel = '+33600000000'
        ..prevBatch = 'avant';
      for (var i = 0; i < 80; i++) {
        r.timeline.add(Msg(eventId: '\$$i', roomId: r.id, sender: '@a:t', ts: i, body: '$i', msgtype: 'm.text', mine: false));
      }
      final back = RoomInfo.fromJson(r.toJson());
      expect(back.markedUnread, true);
      expect(back.othersReadMsgTs, 5);
      expect(back.myReadMsgTs, 7);
      expect(back.bridgeChannel, '+33600000000');
      expect(back.timeline.length, 60);
      expect(back.prevBatch, isNull, reason: 'copie raccourcie : on recharge depuis la fin, sans sauter 20 messages');
      expect(back.hasMoreHistory, true);
      r.timeline.removeRange(0, 30);
      expect(RoomInfo.fromJson(r.toJson()).prevBatch, 'avant');
    });

    test('mise à jour : comparaison des numéros de version', () {
      expect(Updater.newer('2.9.36', '2.9.35'), true);
      expect(Updater.newer('2.10.0', '2.9.99'), true);
      expect(Updater.newer('2.9.35', '2.9.35'), false);
      expect(Updater.newer('2.9.34', '2.9.35'), false);
      expect(Updater.newer('v2.9.36+80', '2.9.35'), true);
      expect(Updater.newer('2.9.35+80', '2.9.35'), false, reason: 'même version, autre compilation');
      expect(Updater.newer('', '2.9.35'), false);
    });

    test('règle pro coupé', () {
      final rule = {'mode': 'auto', 'start': 480, 'end': 1020, 'days': [1, 2, 3, 4, 5]};
      expect(AppSettings.proMutedByRule(rule, DateTime(2026, 12, 7, 9)), false); // lundi 9 h
      expect(AppSettings.proMutedByRule(rule, DateTime(2026, 12, 7, 17)), true); // lundi 17 h pile
      expect(AppSettings.proMutedByRule(rule, DateTime(2026, 12, 5, 9)), true); // samedi
      expect(AppSettings.proMutedByRule({'mode': 'on'}, DateTime(2026, 12, 5, 9)), false);
      expect(AppSettings.proMutedByRule(null, DateTime(2026, 12, 5, 9)), false);
      expect(AppSettings.proMutedByRule({'mode': 'all_off'}, DateTime(2026, 12, 7, 9)), true);
    });
  });
}
