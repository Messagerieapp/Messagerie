// Garde-fous des petits bugs déjà signalés par l'utilisateur (voir .controle/CONTROLE-UX.md).
// Ce sont des vérifications du code source : si l'un échoue, un comportement corrigé a été retiré.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String src(String path) => File(path).readAsStringSync();

void main() {
  test('web : le clic droit ouvre le menu de l\'appli, pas celui du navigateur', () {
    expect(src('lib/main.dart'), contains('BrowserContextMenu.disableContextMenu'));
  });

  test('PC/web : bouton « Réagir » au survol et clic droit sur une bulle', () {
    final b = src('lib/features/chat/message_bubble.dart');
    expect(b, contains('BubbleGestures(')); // clic droit : testé pour de vrai dans select_text_test.dart
    expect(src('lib/features/chat/selectable_message_text.dart'), contains('onSecondaryTap: onLongPress'));
    expect(b, contains('class _HoverReact'));
  });

  test('PC : Entrée envoie, Maj+Entrée va à la ligne', () {
    final c = src('lib/features/chat/composer.dart');
    expect(c, contains('focus.onKeyEvent'));
    expect(c, contains('isShiftPressed'));
  });

  test('PC : on peut toujours fermer l\'appli (icône près de l\'horloge ou fermeture réelle)', () {
    final d = src('lib/features/desktop/desktop.dart');
    expect(d, contains("if (_quitting || !_tray) return quit();"));
    expect(d, contains("'quit'"));
    expect(src('windows/runner/main.cpp'), contains('CreateMutexW'));
  });

  test('PC : pas de plantage au démarrage (window_manager initialisé avant la barre des tâches)', () {
    final d = src('lib/features/desktop/desktop.dart');
    final wait = d.indexOf('await windowManager.waitUntilReadyToShow()');
    expect(wait, greaterThan(0));
    expect(wait, lessThan(d.indexOf('windowManager.setSkipTaskbar')));
    expect(d, contains('if (_hidden && !_quitting)'), reason: 'setSkipTaskbar seulement après un vrai rangement');
  });

  test('PC/web : glisser-déposer un fichier dans une conversation', () {
    expect(src('lib/features/chat/conversation.dart'), contains('DropTarget('));
  });

  test('une réponse affiche qui répond', () {
    expect(src('lib/features/chat/conversation.dart'), contains("senderName: m.replyTo != null"));
  });

  test('pas d\'avalanche de notifications à la reconnexion d\'un réseau', () {
    final s = src('lib/core/store.dart');
    expect(s, contains('notifyWorthy'));
    expect(s, contains('kMaxNotifRooms'));
    expect(src('lib/features/notifications/notifications.dart'), contains('kNotifMaxAge'));
  });

  test('accusés : « Lu », jamais « Vu »', () {
    expect(src('lib/features/chat/conversation.dart'), contains("'Lu"));
  });

  test('accueil : tirer vers le bas actualise les conversations', () {
    expect(src('lib/features/contacts/home_page.dart'), contains('RefreshIndicator('));
  });

  test('connexion : identifiant prérempli', () {
    expect(src('lib/features/auth/login_page.dart'), contains("'lastUser'"));
  });

  test('notification d\'arrière-plan : un évènement bizarre n\'annule jamais la notification', () {
    final s = src('lib/features/notifications/notifications.dart');
    final i = s.indexOf('for (final ev in states)', s.indexOf('Future<void> _notifyRoom('));
    final body = s.substring(i, s.indexOf('final events = fresh[', i));
    expect(body.contains('return;'), false, reason: 'utiliser continue, pas return, dans la lecture des évènements');
  });

  test('galerie photo fluide : voisines préchargées, glissement bloqué seulement quand zoomé', () {
    final s = src('lib/features/media/images.dart');
    expect(s, contains('precacheImage('));
    expect(s, contains('ResizeImage('));
    expect(s, contains('NeverScrollableScrollPhysics'));
  });

  test('doubles notifications : celle de l\'appli d\'origine n\'est effacée que si Messagerie a déjà la sienne', () {
    final s = src('android/app/src/main/kotlin/fr/louis/messagerie/SnapListener.kt');
    expect(s, contains('messagerieShowsRecent(sbn)'));
    expect(s, contains('clearDuplicates(sbn)'));
  });

  test('Partager vers Messagerie : présent dans le menu Partager d\'Android, toutes sortes de contenus', () {
    final m = src('android/app/src/main/AndroidManifest.xml');
    expect(m, contains('android.intent.action.SEND"'));
    expect(m, contains('android.intent.action.SEND_MULTIPLE'));
    expect(m, contains('android:mimeType="*/*"'));
    expect(m, contains('@xml/shortcuts'));
    expect(src('android/app/src/main/res/xml/shortcuts.xml'), contains('fr.louis.messagerie.SHARE'));
    final a = src('android/app/src/main/kotlin/fr/louis/messagerie/MainActivity.kt');
    expect(a, contains('override fun onNewIntent'), reason: 'appli déjà ouverte : le partage arrive quand même');
    expect(a, contains('"take"'));
    expect(src('android/app/src/main/kotlin/fr/louis/messagerie/Share.kt'), contains('FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY'),
        reason: 'rouvrir l\'appli depuis les applis récentes ne repartage pas');
    expect(src('lib/main.dart'), contains('ShareIn.init()'));
  });

  test('PDF reçu : ouvert dans l\'appli, partage Android par un fournisseur de fichiers limité au cache', () {
    expect(src('lib/features/media/open_file.dart'), contains('PdfPage('));
    final m = src('android/app/src/main/AndroidManifest.xml');
    expect(m, contains('androidx.core.content.FileProvider'));
    expect(m, contains('android:exported="false"'));
    expect(src('android/app/src/main/res/xml/fichiers.xml'), contains('<cache-path'));
    expect(src('android/app/src/main/kotlin/fr/louis/messagerie/MainActivity.kt'), contains('"shareFile"'));
  });

  test('Contacts : toucher un contact du téléphone = écrire, avec une attente visible et une erreur claire', () {
    final d = src('lib/features/contacts/directory_page.dart');
    expect(d, contains("onTap: phones.isEmpty ? null : () => startChat("));
    expect(d, contains('Ouverture de la conversation'));
    expect(d, contains('Essayer par'));
  });

  test('Fichiers : tous les formats ouverts (appli ou « Ouvrir avec… »), Enregistrer sous…, Ouvrir l\'emplacement', () {
    final o = src('lib/features/media/open_file.dart');
    expect(o, contains('Enregistrer sous…'));
    expect(o, contains("'openFile'"));
    final b = src('lib/features/chat/message_bubble.dart');
    expect(b, contains('openFileMsg(context, msg)'));
    expect(src('lib/features/media/save.dart'), contains("Ouvrir l\\'emplacement"));
    final k = src('android/app/src/main/kotlin/fr/louis/messagerie/MainActivity.kt');
    expect(k, contains('"openFile"'));
    expect(k, contains('"openFolder"'));
    expect(src('android/app/src/main/res/xml/fichiers.xml'), contains('fichiers/'));
  });

  test('Sélection de plusieurs messages : barre d\'actions, retour et Échap quittent la sélection', () {
    final c = src('lib/features/chat/conversation.dart');
    expect(c, contains('_selectionBar('));
    expect(c, contains('canPop: _sel.isEmpty'));
    expect(c, contains('LogicalKeyboardKey.escape'));
    expect(src('lib/features/chat/message_actions.dart'), contains('Sélectionner plusieurs'));
    expect(src('lib/features/share/share_in.dart'), contains('forwardMany'));
  });

  test('Ctrl+V (PC) : image ou fichiers du presse-papiers envoyés après confirmation', () {
    expect(src('lib/features/chat/composer.dart'), contains('pasteFilesInto('));
    final p = src('lib/features/media/clipboard_paste.dart');
    expect(p, contains('GetFileDropList'));
    expect(p, contains("'Annuler'"));
  });

  test('Position et sondage dans le « + » ; Android demande la position avant de la lire', () {
    final f = src('lib/features/media/files.dart');
    expect(f, contains("'Position'"));
    expect(f, contains("'Sondage'"));
    expect(f, contains('isScrollControlled: true'));
    expect(src('android/app/src/main/AndroidManifest.xml'), contains('ACCESS_FINE_LOCATION'));
    expect(src('android/app/src/main/kotlin/fr/louis/messagerie/MainActivity.kt'), contains('"position" -> Position.get(this, result)'));
    expect(src('android/app/src/main/kotlin/fr/louis/messagerie/Position.kt'), contains('requestPermissions'));
  });

  test('accueil : la touche retour efface d\'abord la recherche', () {
    final h = src('lib/features/contacts/home_page.dart');
    expect(h, contains('canPop: _sc.text.isEmpty && _query.isEmpty'));
  });

  test('mini-fenêtre : reste à l\'écran en quittant l\'appli (image dans l\'image, sans autorisation)', () {
    expect(src('android/app/src/main/AndroidManifest.xml'), contains('android:supportsPictureInPicture="true"'));
    final a = src('android/app/src/main/kotlin/fr/louis/messagerie/MainActivity.kt');
    expect(a, contains('setAutoEnterEnabled'));
    expect(a, contains('override fun onUserLeaveHint'));
    expect(src('lib/main.dart'), contains('FloatingPip.instance.init()'));
    expect(src('lib/features/chat/conversation.dart'), contains('FloatingNote.inPip.value'),
        reason: 'pas de « lu » pendant que seule la mini-fenêtre est à l\'écran');
  });

  test('non lus : lu jusqu\'au dernier évènement (réaction, vote…), pas seulement le dernier message', () {
    expect(src('lib/core/store.dart'), contains('_sendReceipt(r.id, tail, private: true)'));
  });

  test('conversation en mini-fenêtre par-dessus toutes les applis (bulle Android, utilisable)', () {
    final m = src('android/app/src/main/AndroidManifest.xml');
    expect(m, contains('android:name=".BubbleActivity"'));
    expect(m, contains('android:allowEmbedded="true"'));
    expect(m, contains('android:documentLaunchMode="always"'));
    final b = src('android/app/src/main/kotlin/fr/louis/messagerie/Bubble.kt');
    expect(b, contains('setAutoExpandBubble(true)'));
    expect(b, contains('FLAG_MUTABLE'), reason: 'Android 12+ refuse une bulle sans intention modifiable');
    expect(b, contains('setLongLived(true)'), reason: 'une bulle demande un raccourci de conversation');
    expect(src('android/app/src/main/kotlin/fr/louis/messagerie/BubbleActivity.kt'), contains('"bubbleMain"'));
    final main = src('lib/main.dart');
    expect(main, contains("@pragma('vm:entry-point')\nFuture<void> bubbleMain()"));
    expect(src('lib/features/chat/conversation.dart'), contains('Bubble.open(context, c)'));
  });

  test('notification : « Marquer comme lu » à gauche, « Répondre » à droite (sous le pouce)', () {
    final n = src('lib/features/notifications/notifications.dart');
    final read = n.indexOf("AndroidNotificationAction('read'");
    expect(read, greaterThan(0));
    expect(n.indexOf("'Répondre',"), greaterThan(read));
  });
}
