import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/app.dart';
import '../common/widgets.dart';
import 'file_download.dart';

/// Où enregistrer photos et vocaux (Réglages → Stockage).
const mediaFolders = {
  'downloads': 'Téléchargements / Messagerie',
  'pictures': 'Images / Messagerie',
};

Future<Directory?> mediaDirectory() async {
  if (kIsWeb) return null;
  final sub = store.settings.mediaFolder == 'pictures' ? 'Pictures' : 'Download';
  if (Platform.isAndroid) return Directory('/storage/emulated/0/$sub/Messagerie');
  if (Platform.isWindows) {
    final home = Platform.environment['USERPROFILE'];
    if (home != null) return Directory('$home\\${sub == 'Pictures' ? 'Pictures' : 'Downloads'}\\Messagerie');
  }
  final d = await getDownloadsDirectory();
  return d == null ? null : Directory('${d.path}/Messagerie');
}

/// Enregistre un média dans le dossier choisi ; en cas d'échec, dans le dossier de l'appli.
/// [bytes] : fichier déjà en mémoire (pièce jointe d'e-mail) au lieu d'un fichier du serveur.
Future<void> saveMedia(BuildContext context, String mxc, String filename, {Uint8List? bytes}) async {
  try {
    var dir = await mediaDirectory();
    try {
      await dir!.create(recursive: true);
    } catch (_) {
      dir = Directory('${(await getApplicationDocumentsDirectory()).path}/Messagerie');
      await dir.create(recursive: true);
    }
    // jamais d'écrasement (« image.jpg » de WhatsApp…) ; gros fichier lu par morceaux
    final f = bytes != null ? await freeFile(dir, filename).writeAsBytes(bytes) : await downloadToFile(mxc, freeFile(dir, filename));
    if (context.mounted) {
      final where = dir.path.split(Platform.pathSeparator).reversed.take(2).toList().reversed.join('/');
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('Enregistré dans $where'),
        action: SnackBarAction(label: 'Ouvrir l\'emplacement', onPressed: () => showInFolder(f.path)),
      ));
    }
  } catch (_) {
    if (context.mounted) toast(context, 'Enregistrement impossible');
  }
}

/// Plusieurs fichiers en mémoire (pièces jointes d'un e-mail) enregistrés d'un coup, un seul message à la fin.
Future<void> saveAllBytes(BuildContext context, List<(String, Uint8List)> files) async {
  try {
    var dir = await mediaDirectory();
    try {
      await dir!.create(recursive: true);
    } catch (_) {
      dir = Directory('${(await getApplicationDocumentsDirectory()).path}/Messagerie');
      await dir.create(recursive: true);
    }
    File? last;
    for (final (name, bytes) in files) {
      last = await freeFile(dir, name).writeAsBytes(bytes);
    }
    if (context.mounted && last != null) {
      final where = dir.path.split(Platform.pathSeparator).reversed.take(2).toList().reversed.join('/');
      final f = last;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('${files.length} fichiers enregistrés dans $where'),
        action: SnackBarAction(label: 'Ouvrir l\'emplacement', onPressed: () => showInFolder(f.path)),
      ));
    }
  } catch (_) {
    if (context.mounted) toast(context, 'Enregistrement impossible');
  }
}

/// « Ouvrir l'emplacement du fichier » : l'explorateur sur le fichier (PC), l'appli Fichiers (téléphone).
Future<void> showInFolder(String path) async {
  if (kIsWeb) return;
  try {
    if (Platform.isWindows) {
      await Process.run('explorer.exe', ['/select,', path]);
    } else if (Platform.isAndroid) {
      await const MethodChannel('fr.louis.messagerie/snap').invokeMethod('openFolder', {'path': path});
    } else if (Platform.isMacOS) {
      await Process.run('open', ['-R', path]);
    } else {
      await Process.run('xdg-open', [File(path).parent.path]);
    }
  } catch (_) {}
}

/// « Enregistrer sous… » : on choisit vraiment le dossier (et le nom) ; sur le web, le navigateur demande.
Future<void> saveAs(BuildContext context, String mxc, String filename, String mime, {Uint8List? bytes}) async {
  try {
    bytes ??= await store.api!.download(mxc);
    final uri = await FilePicker.saveFile(
      dialogTitle: 'Enregistrer sous',
      fileName: filename,
      bytes: bytes,
      mimeType: mime,
    );
    if (uri == null || !context.mounted) return; // annulé
    final local = uri.scheme == 'file' ? uri.toFilePath() : null;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text('Enregistré${local != null ? ' : ${local.split(Platform.pathSeparator).last}' : ''}'),
      action: local == null && !(!kIsWeb && Platform.isAndroid)
          ? null
          : SnackBarAction(label: 'Ouvrir l\'emplacement', onPressed: () => showInFolder(local ?? uri.toString())),
    ));
  } catch (_) {
    if (context.mounted) toast(context, 'Enregistrement impossible');
  }
}
