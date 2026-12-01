import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/app.dart';
import '../common/widgets.dart';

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
Future<void> saveMedia(BuildContext context, String mxc, String filename) async {
  try {
    final bytes = await store.api!.download(mxc);
    var dir = await mediaDirectory();
    try {
      await dir!.create(recursive: true);
    } catch (_) {
      dir = Directory('${(await getApplicationDocumentsDirectory()).path}/Messagerie');
      await dir.create(recursive: true);
    }
    final f = File('${dir.path}${Platform.pathSeparator}$filename');
    await f.writeAsBytes(bytes);
    if (context.mounted) toast(context, 'Enregistré dans ${dir.path.split(Platform.pathSeparator).reversed.take(2).toList().reversed.join('/')}');
  } catch (_) {
    if (context.mounted) toast(context, 'Enregistrement impossible');
  }
}
