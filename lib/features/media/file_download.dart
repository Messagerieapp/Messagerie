import 'dart:io';

import '../../core/app.dart';

/// Télécharge un média dans un fichier, par morceaux (jamais en entier en mémoire), d'abord dans un
/// fichier « .part » renommé à la fin : un téléchargement coupé ne laisse jamais un fichier abîmé.
Future<File> downloadToFile(String mxc, File dest) async {
  final (stream, length) = await store.api!.downloadStream(mxc);
  final part = File('${dest.path}.part');
  final sink = part.openWrite();
  var got = 0;
  try {
    await for (final chunk in stream) {
      sink.add(chunk);
      got += chunk.length;
    }
    await sink.flush();
  } finally {
    await sink.close();
  }
  if (length != null && length > 0 && got != length) {
    try {
      await part.delete();
    } catch (_) {}
    throw const FileSystemException('Téléchargement incomplet');
  }
  if (await dest.exists()) await dest.delete();
  return part.rename(dest.path);
}

/// Nom libre dans un dossier : « photo.jpg » existe déjà → « photo (2).jpg » (jamais d'écrasement).
File freeFile(Directory dir, String filename) {
  final sep = Platform.pathSeparator;
  final safe = filename.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
  final dot = safe.lastIndexOf('.');
  final base = dot > 0 ? safe.substring(0, dot) : safe;
  final ext = dot > 0 ? safe.substring(dot) : '';
  var f = File('${dir.path}$sep$safe');
  for (var i = 2; f.existsSync() && i < 1000; i++) {
    f = File('${dir.path}$sep$base ($i)$ext');
  }
  return f;
}
