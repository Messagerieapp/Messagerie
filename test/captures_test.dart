// Captures d'écran des écrans principaux (clair/sombre, téléphone/PC), avec de fausses données.
// Lancées par le contrôle de la nuit : CAPTURES=1 flutter test test/captures_test.dart
// Les images arrivent dans build/captures/ ; Claude les regarde pour repérer les bugs visuels
// (texte coupé, chevauchements, couleurs illisibles, éléments mal alignés). Ignoré dans un « flutter test » normal.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:messagerie/core/app.dart';
import 'package:messagerie/features/chat/conversation.dart';
import 'package:messagerie/features/cloud/cloud_page.dart';
import 'package:messagerie/features/cloud/cloud_store.dart';
import 'package:messagerie/features/cloud/lists_page.dart';
import 'package:messagerie/features/notifications/notifications.dart';
import 'package:messagerie/features/ai/ai_access_page.dart';
import 'package:messagerie/features/chat/quick_replies.dart';
import 'package:messagerie/features/contacts/blocked_page.dart';
import 'package:messagerie/features/contacts/contact_page.dart';
import 'package:messagerie/features/contacts/tags.dart';
import 'package:messagerie/features/contacts/trash_page.dart';
import 'package:messagerie/features/help/guide_page.dart';
import 'package:messagerie/features/mail/mail_notify.dart';
import 'package:messagerie/features/share/share_in.dart';
import 'package:messagerie/features/networks/networks_page.dart';
import 'package:messagerie/features/onboarding/invite_page.dart';
import 'package:messagerie/features/onboarding/members_page.dart';
import 'package:messagerie/features/search/search_page.dart';
import 'package:messagerie/features/settings/my_apps_page.dart';
import 'package:messagerie/features/settings/permissions_page.dart';
import 'package:messagerie/features/settings/settings_page.dart';
import 'package:messagerie/features/tidy/tidy_page.dart';
import 'package:messagerie/features/update/release_notes.dart';
import 'package:messagerie/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_matrix.dart';

final _on = Platform.environment['CAPTURES'] != null;

Future<void> _fonts() async {
  // polices fournies avec Flutter (le banc de test affiche sinon des carrés à la place du texte)
  final exe = Platform.resolvedExecutable;
  final root = Platform.environment['FLUTTER_ROOT'] ??
      (exe.contains('/bin/cache/') ? exe.substring(0, exe.indexOf('/bin/cache/')) : '../flutter');
  final dir = '$root/bin/cache/artifacts/material_fonts';
  Future<void> load(String family, List<String> files) async {
    final l = FontLoader(family);
    for (final f in files) {
      final file = File('$dir/$f');
      if (file.existsSync()) l.addFont(Future.value(ByteData.sublistView(file.readAsBytesSync())));
    }
    await l.load();
  }

  await load('Roboto', ['Roboto-Regular.ttf', 'Roboto-Medium.ttf', 'Roboto-Bold.ttf']);
  await load('MaterialIcons', ['MaterialIcons-Regular.otf']);
}

void main() {
  const loic = '@whatsapp_33611111111:test.local';
  const jason = '@whatsapp_33633333333:test.local';
  const donovan = '@meta_1002:test.local';
  late FakeMatrix hs;
  final key = GlobalKey();

  Future<void> shot(WidgetTester tester, String name) async {
    await tester.pump(const Duration(milliseconds: 300));
    await tester.runAsync(() async {
      final b = key.currentContext!.findRenderObject() as RenderRepaintBoundary;
      final img = await b.toImage(pixelRatio: 1);
      final png = await img.toByteData(format: ui.ImageByteFormat.png);
      final f = File('build/captures/$name.png')..createSync(recursive: true);
      f.writeAsBytesSync(png!.buffer.asUint8List());
    });
  }

  for (final dark in [false, true]) {
    for (final size in [const Size(400, 860), const Size(1280, 800)]) {
      final label = '${size.width < 600 ? 'telephone' : 'pc'}_${dark ? 'sombre' : 'clair'}';
      testWidgets('captures $label', (tester) async {
        HttpOverrides.global = null; // vrai faux serveur local (le banc de test bloque le réseau par défaut)
        // modules du téléphone absents du banc de test (micro, service de fond) : réponses vides
        for (final ch in const ['com.llfbandit.record/messages', 'flutter_foreground_task/methods']) {
          tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(MethodChannel(ch), (c) async => c.method.startsWith('check') ? 0 : null);
        }
        await _fonts();
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.platformBrightnessTestValue = dark ? Brightness.dark : Brightness.light;
        await tester.runAsync(() async {
          SharedPreferences.setMockInitialValues({});
          hs = await FakeMatrix().start();
          hs.addRoom('!wa:test.local',
              protocol: 'whatsapp',
              people: {loic: 'Loïc Martin'},
              messages: [
                (loic, 'Salut ! Tu viens ce soir ? On se retrouve vers 20 h devant le cinéma, avec Julie et les enfants'),
                (FakeMatrix.me, 'Oui avec plaisir 😊'),
                (loic, 'Super, à tout à l\'heure'),
              ],
              unread: 1);
          hs.addRoom('!grp:test.local',
              protocol: 'whatsapp',
              name: 'Foot du jeudi',
              people: {jason: 'Jason', donovan: 'Donovan Slaski'},
              messages: [(jason, 'Qui vient jeudi ?'), (donovan, 'Moi, et je ramène le ballon')]);
          await store.restore();
          await store.login(hs.url, 'moi', 'pw');
          for (var i = 0; i < 100 && !store.initialSyncDone; i++) {
            await Future.delayed(const Duration(milliseconds: 30));
          }
          for (var i = 0; i < 100 && store.contacts().length < 2; i++) {
            await Future.delayed(const Duration(milliseconds: 30));
          }
          // ignore: avoid_print
          print('contacts: ${store.contacts().map((c) => c.name).toList()} sync=${store.initialSyncDone}');
        });
        await tester.pumpWidget(RepaintBoundary(key: key, child: const MessagerieApp()));
        await tester.pump(const Duration(seconds: 1));
        await shot(tester, '${label}_accueil');

        // Cloud et Listes, avec de faux fichiers
        await tester.runAsync(cloud.refresh);
        cloud.applyForTest([
          {'type': 'fr.louis.messagerie.cloud.item', 'state_key': 'd1', 'content': {'kind': 'folder', 'name': 'Papiers', 'parent': ''}},
          {'type': 'fr.louis.messagerie.cloud.item', 'state_key': 'd2', 'content': {'kind': 'folder', 'name': 'Vacances 2026', 'parent': ''}},
          for (final (id, n, m, size) in const [
            ('f1', 'Facture électricité.pdf', 'application/pdf', 240000),
            ('f2', 'Budget maison.xlsx', 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet', 52000),
            ('f3', 'Anniversaire.mp4', 'video/mp4', 820000000),
            ('f4', 'Plage.heic', 'image/heic', 3200000),
            ('f5', 'Chanson.mp3', 'audio/mpeg', 7000000),
            ('f6', 'Contrat.docx', 'application/vnd.openxmlformats-officedocument.wordprocessingml.document', 88000),
          ])
            {'type': 'fr.louis.messagerie.cloud.item', 'state_key': id, 'content': {'kind': 'file', 'name': n, 'mime': m, 'size': size, 'parent': ''}},
          {'type': 'fr.louis.messagerie.cloud.item', 'state_key': 'f7', 'content': {'kind': 'file', 'name': 'Passeport.pdf', 'mime': 'application/pdf', 'size': 900000, 'parent': 'd1'}},
          {
            'type': 'fr.louis.messagerie.cloud.list',
            'state_key': 'l1',
            'content': {
              'title': 'Courses',
              'emoji': '🛒',
              'items': [
                {'t': 'Lait'},
                {'t': 'Pain', 'd': true},
                {'t': 'Tomates'},
              ]
            }
          },
        ]);
        appNavigatorKey.currentState!.push(MaterialPageRoute(builder: (_) => const CloudPage()));
        await tester.pump(const Duration(seconds: 1));
        await shot(tester, '${label}_cloud');
        appNavigatorKey.currentState!.pop();
        appNavigatorKey.currentState!.push(MaterialPageRoute(builder: (_) => const ListsPage()));
        await tester.pump(const Duration(seconds: 1));
        await shot(tester, '${label}_listes');
        appNavigatorKey.currentState!.pop();
        await tester.pump(const Duration(milliseconds: 500));

        final loicKey = store.contacts().firstWhere((c) => c.name.startsWith('Loïc')).key;
        appNavigatorKey.currentState!.push(MaterialPageRoute(
            builder: (_) => ConversationView(contactKey: loicKey, onKeyChanged: (_) {}, standalone: true)));
        await tester.pump(const Duration(seconds: 1));
        await shot(tester, '${label}_conversation');

        // appui long (téléphone) / clic droit (PC) sur un message : réactions et actions
        await tester.longPress(find.textContaining('Tu viens ce soir'));
        await tester.pump(const Duration(seconds: 1));
        await shot(tester, '${label}_actions_message');
        final rep = find.text('Répondre');
        if (rep.evaluate().isNotEmpty) {
          await tester.tap(rep.first);
          await tester.pump(const Duration(seconds: 1));
          await shot(tester, '${label}_reponse_en_cours');
        }
        // champ de saisie actif : réponses rapides et « Demander à Claude »
        await tester.tap(find.byType(TextField).last);
        await tester.pump(const Duration(seconds: 1));
        await shot(tester, '${label}_clavier');

        // toutes les autres pages, une par une
        final pages = <String, Widget Function()>{
          'reglages': () => const SettingsPage(),
          'reseaux': () => const NetworksPage(),
          'fiche_contact': () => ContactPage(contactKey: loicKey, onKeyChanged: (_) {}),
          'mes_applis': () => const MyAppsPage(),
          'etiquettes': () => const TagsPage(),
          'corbeille': () => TrashPage(onOpen: (_) {}),
          'bloques': () => const BlockedPage(),
          'notes_version': () => const ReleaseNotesPage(),
          'reponses_rapides': () => const QuickRepliesPage(),
          'guide': () => const GuidePage(),
          'recherche': () => SearchPage(onOpen: (_) {}),
          'connexion_ia': () => const AiAccessPage(),
          'ranger': () => const TidyPage(),
          'membres': () => const MembersPage(),
          'inviter': () => const InvitePage(),
          'autorisations': () => const PermissionsPage(),
          'notif_emails': () => const MailNotifyPage(),
          'partage_recu': () => const ShareInPage(
              payload: SharedPayload(
                  files: [SharedFile('/nulle/part.jpg', 'plage.jpg', 'image/jpeg', 2400000), SharedFile('/x.pdf', 'Devis cuisine.pdf', 'application/pdf', 180000)],
                  text: '')),
        };
        for (final e in pages.entries) {
          appNavigatorKey.currentState!.popUntil((r) => r.isFirst);
          await tester.pump(const Duration(milliseconds: 400));
          try {
            appNavigatorKey.currentState!.push(MaterialPageRoute(builder: (_) => e.value()));
            await tester.pump(const Duration(seconds: 1));
            await tester.pump(const Duration(seconds: 1)); // fin de l'animation d'ouverture
            await shot(tester, '${label}_${e.key}');
            // pages longues : la suite, écran par écran
            final scroll = find.byType(Scrollable);
            for (var n = 2; n <= 6 && scroll.evaluate().isNotEmpty; n++) {
              await tester.drag(scroll.first, Offset(0, -size.height * 0.8), warnIfMissed: false);
              await tester.pump(const Duration(milliseconds: 600));
              await shot(tester, '${label}_${e.key}_$n');
            }
          } catch (err) {
            // ignore: avoid_print
            print('PAGE ${e.key} : $err');
          }
        }

        // aperçus de vidéos (façon Messenger) : lien seul, lien avec aperçu de la passerelle, vidéo reçue
        appNavigatorKey.currentState!.popUntil((r) => r.isFirst);
        await tester.runAsync(() async {
          hs.pushEvent('!wa:test.local', {
            'type': 'm.room.message',
            'sender': loic,
            'event_id': r'$v1',
            'content': {
              'msgtype': 'm.text',
              'body': 'Une bonne action pour nos amis vegans\nhttps://www.facebook.com/reel/123456',
              'com.beeper.linkpreviews': [
                {'matched_url': 'https://www.facebook.com/reel/123456', 'og:title': 'J\'étais pas prêt 😭 #humour #vegan', 'og:site_name': 'Drôles Vidéos'}
              ],
            },
          });
          hs.pushEvent('!wa:test.local', {
            'type': 'm.room.message',
            'sender': loic,
            'event_id': r'$v2',
            'content': {'msgtype': 'm.video', 'body': 'Regarde ça', 'filename': 'video.mp4', 'url': 'mxc://test.local/vid', 'info': {'mimetype': 'video/mp4'}},
          });
          hs.pushEvent('!wa:test.local', {
            'type': 'm.room.message',
            'sender': FakeMatrix.me,
            'event_id': r'$v3',
            'content': {'msgtype': 'm.text', 'body': 'Et un article https://www.lemonde.fr/article'},
          });
          await Future.delayed(const Duration(seconds: 2));
        });
        appNavigatorKey.currentState!.push(MaterialPageRoute(
            builder: (_) => ConversationView(contactKey: loicKey, onKeyChanged: (_) {}, standalone: true)));
        await tester.pump(const Duration(seconds: 1));
        await tester.pump(const Duration(seconds: 1));
        await shot(tester, '${label}_videos');

        await tester.runAsync(() async {
          await store.logout();
          await hs.stop();
        });
        await tester.pumpWidget(const SizedBox());
        tester.view.reset();
      }, skip: !_on);
    }
  }
}
