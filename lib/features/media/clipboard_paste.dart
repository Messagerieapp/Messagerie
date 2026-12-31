import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/app.dart';
import '../common/widgets.dart';
import 'open_file.dart';

/// Ce que Windows a dans le presse-papiers : fichiers copiés dans l'Explorateur, ou une image
/// (capture d'écran, image copiée depuis le navigateur). Vide ailleurs ou s'il n'y a que du texte.
Future<List<(String, Uint8List)>> clipboardFiles() async {
  if (kIsWeb || !Platform.isWindows) return const [];
  try {
    final dir = await getTemporaryDirectory();
    final png = '${dir.path}${Platform.pathSeparator}presse-papiers.png';
    final script =
        '''
[Console]::OutputEncoding = [Text.Encoding]::UTF8
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
\$f = [Windows.Forms.Clipboard]::GetFileDropList()
if (\$f.Count -gt 0) { foreach (\$x in \$f) { 'F:' + \$x }; exit }
\$i = [Windows.Forms.Clipboard]::GetImage()
if (\$i) { \$i.Save('${png.replaceAll("'", "''")}', [Drawing.Imaging.ImageFormat]::Png); 'I' }
''';
    final r = await Process.run('powershell', [
      '-NoProfile',
      '-NonInteractive',
      '-STA',
      '-Command',
      script,
    ], stdoutEncoding: utf8).timeout(const Duration(seconds: 10));
    final out = <(String, Uint8List)>[];
    for (final line in const LineSplitter().convert('${r.stdout}')) {
      final l = line.trim();
      if (l.startsWith('F:')) {
        final f = File(l.substring(2));
        if (await f.exists() && await f.length() <= 8 * 1024 * 1024 * 1024) {
          out.add((f.uri.pathSegments.last, await f.readAsBytes()));
        }
      } else if (l == 'I') {
        final f = File(png);
        if (await f.exists()) out.add(('image.png', await f.readAsBytes()));
      }
    }
    return out;
  } catch (_) {
    return const [];
  }
}

/// « Envoyer cette image ? » : Entrée envoie, Échap annule.
Future<bool?> confirmPaste(BuildContext context, List<(String, Uint8List)> files, {String? to}) {
  final images = files.where((f) => mimeForName(f.$1).startsWith('image/')).toList();
  return showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(
        files.length == 1
            ? images.length == 1
                  ? 'Envoyer cette image ?'
                  : 'Envoyer ce fichier ?'
            : 'Envoyer ces ${files.length} fichiers ?',
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420, maxHeight: 360),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (images.length == 1 && files.length == 1)
                ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: Image.memory(images.first.$2, fit: BoxFit.contain, height: 260),
                )
              else
                for (final f in files)
                  ListTile(
                    dense: true,
                    leading: Icon(
                      mimeForName(f.$1).startsWith('image/') ? Icons.image_outlined : Icons.insert_drive_file_outlined,
                    ),
                    title: Text(f.$1, maxLines: 1, overflow: TextOverflow.ellipsis),
                  ),
              if (to != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text('À $to', style: Theme.of(ctx).textTheme.bodySmall),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
        // Entrée = Envoyer (Échap = Annuler)
        FilledButton(autofocus: true, onPressed: () => Navigator.pop(ctx, true), child: const Text('Envoyer')),
      ],
    ),
  );
}

/// Ctrl+V dans la zone d'écriture (PC) : s'il n'y a pas de texte à coller mais une image ou des
/// fichiers, on les montre et on les envoie après « Envoyer ». Renvoie true si quelque chose est parti.
Future<bool> pasteFilesInto(BuildContext context, RoomInfo room, {String? replyTo, String? to}) async {
  final text = await Clipboard.getData(Clipboard.kTextPlain);
  if ((text?.text ?? '').isNotEmpty) return false; // du texte : le collage normal s'en occupe
  final files = await clipboardFiles();
  if (files.isEmpty || !context.mounted) return false;
  final ok = await confirmPaste(context, files, to: to);
  if (ok != true) return false;
  for (final (name, bytes) in files) {
    try {
      final mime = mimeForName(name);
      if (mime.startsWith('image/') && mime != 'image/heic') {
        await store.sendImage(room, bytes, mime, name, replyTo: replyTo);
      } else {
        await store.sendFile(room, bytes, mime, name, replyTo: replyTo);
      }
    } catch (_) {
      if (context.mounted) toast(context, 'Envoi de $name impossible');
    }
  }
  return true;
}
