import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../core/app.dart';
import '../contacts/share_contact.dart';
import '../common/widgets.dart';
import 'images.dart';

const _mimes = {
  'pdf': 'application/pdf',
  'doc': 'application/msword',
  'docx': 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  'xls': 'application/vnd.ms-excel',
  'xlsx': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
  'ppt': 'application/vnd.ms-powerpoint',
  'pptx': 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
  'txt': 'text/plain',
  'csv': 'text/csv',
  'zip': 'application/zip',
  'jpg': 'image/jpeg',
  'jpeg': 'image/jpeg',
  'png': 'image/png',
  'gif': 'image/gif',
  'webp': 'image/webp',
  'heic': 'image/heic',
  'mp4': 'video/mp4',
  'mov': 'video/quicktime',
  'mp3': 'audio/mpeg',
  'm4a': 'audio/mp4',
};

/// Le « + » de la zone de saisie : photo, ou n'importe quel fichier.
/// Le sélecteur du système montre Google Drive (Android), et Drive pour ordinateur apparaît comme un lecteur (Windows).
Future<void> showAttachMenu(BuildContext context, RoomInfo room,
    {String? replyTo, VoidCallback? onGif, VoidCallback? onEmoji}) async {
  final choice = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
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
      ]),
    ),
  );
  if (!context.mounted || choice == null) return;
  if (choice == 'gif') return onGif?.call();
  if (choice == 'emoji') return onEmoji?.call();
  if (choice == 'photo') return pickAndSendImage(context, room, replyTo: replyTo);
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
      final bytes = await f.xFile.readAsBytes();
      if (bytes.length > 100 * 1024 * 1024) {
        if (context.mounted) toast(context, '${f.name} est trop lourd (100 Mo maximum)');
        continue;
      }
      final ext = (f.extension ?? '').replaceAll('.', '').toLowerCase();
      final mime = _mimes[ext] ?? 'application/octet-stream';
      if (mime.startsWith('image/') && mime != 'image/heic') {
        await store.sendImage(room, bytes, mime, f.name, replyTo: replyTo);
      } else {
        await store.sendFile(room, bytes, mime, f.name, replyTo: replyTo);
      }
    } catch (_) {
      if (context.mounted) toast(context, 'Envoi de ${f.name} impossible');
    }
  }
}
