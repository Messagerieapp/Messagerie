import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../core/app.dart';
import 'open_file.dart';
import '../location/location.dart';
import '../location/poll.dart';
import '../chat/checklist.dart';
import '../contacts/share_contact.dart';
import '../common/widgets.dart';
import 'images.dart';


/// Le « + » de la zone de saisie : photo, ou n'importe quel fichier.
/// Le sélecteur du système montre Google Drive (Android), et Drive pour ordinateur apparaît comme un lecteur (Windows).
Future<void> showAttachMenu(BuildContext context, RoomInfo room,
    {String? replyTo, VoidCallback? onGif, VoidCallback? onEmoji}) async {
  final choice = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true, // beaucoup de choix : la liste défile sur un petit écran
    builder: (ctx) => SafeArea(
      child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(
          leading: const Icon(Icons.add_photo_alternate_outlined),
          title: const Text('Photo'),
          onTap: () => Navigator.pop(ctx, 'photo'),
        ),
        ListTile(
          leading: const Icon(Icons.add_to_drive_outlined),
          title: const Text('Fichier'),
          subtitle: const Text('Google Drive, téléphone, ordinateur'),
          onTap: () => Navigator.pop(ctx, 'file'),
        ),
        ListTile(
          leading: const Icon(Icons.person_outline),
          title: const Text('Contact'),
          subtitle: const Text('Envoyer la fiche d\'un contact'),
          onTap: () => Navigator.pop(ctx, 'contact'),
        ),
        ListTile(
          leading: const Icon(Icons.place_outlined),
          title: const Text('Position'),
          subtitle: const Text('Envoyer l\'endroit où tu es'),
          onTap: () => Navigator.pop(ctx, 'position'),
        ),
        ListTile(
          leading: const Icon(Icons.checklist_rounded),
          title: const Text('Liste'),
          subtitle: const Text('Courses, choses à faire… à cocher'),
          onTap: () => Navigator.pop(ctx, 'list'),
        ),
        if (!(store.networkOf(room)?.viaPhone ?? false))
          ListTile(
            leading: const Icon(Icons.poll_outlined),
            title: const Text('Sondage'),
            onTap: () => Navigator.pop(ctx, 'poll'),
          ),
        if (onGif != null)
          ListTile(
            leading: const Icon(Icons.gif_box_outlined),
            title: const Text('GIF'),
            onTap: () => Navigator.pop(ctx, 'gif'),
          ),
        if (onEmoji != null)
          ListTile(
            leading: const Icon(Icons.emoji_emotions_outlined),
            title: const Text('Emojis'),
            onTap: () => Navigator.pop(ctx, 'emoji'),
          ),
      ])),
    ),
  );
  if (!context.mounted || choice == null) return;
  if (choice == 'gif') return onGif?.call();
  if (choice == 'emoji') return onEmoji?.call();
  if (choice == 'photo') return pickAndSendImage(context, room, replyTo: replyTo);
  if (choice == 'position') return shareMyPosition(context, room, replyTo: replyTo);
  if (choice == 'poll') return createPoll(context, room);
  if (choice == 'list') return createChecklist(context, room, replyTo: replyTo);
  if (choice == 'contact') {
    final c = await pickContact(context);
    if (c == null || !context.mounted) return;
    final card = SharedCard.of(c);
    if (card.isEmpty) {
      toast(context, 'Aucun numéro ni e-mail à partager pour ${c.name}');
      return;
    }
    await sendContactCard(room, card, replyTo: replyTo);
    return;
  }
  await pickAndSendFile(context, room, replyTo: replyTo);
}

Future<void> pickAndSendFile(BuildContext context, RoomInfo room, {String? replyTo}) async {
  List<PlatformFile> files;
  try {
    files = await FilePicker.pickFiles(dialogTitle: 'Choisir un fichier');
  } catch (_) {
    if (context.mounted) toast(context, 'Impossible d\'ouvrir le sélecteur de fichiers');
    return;
  }
  for (final f in files) {
    try {
      final ext = (f.extension ?? '').replaceAll('.', '').toLowerCase();
      final mime = mimeForName(f.name, fileMimes[ext]);
      // aucune limite de taille : le fichier part par morceaux, avec l'avancement dans la bulle
      await store.sendMedia(room, f.xFile, mime: mime, name: f.name, replyTo: replyTo);
    } catch (_) {
      if (context.mounted) toast(context, 'Envoi de ${f.name} impossible');
    }
  }
}
