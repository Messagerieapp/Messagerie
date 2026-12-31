import 'dart:io';

import 'package:cross_file/cross_file.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;

import '../../core/app.dart';
import '../cloud/cloud_store.dart';

/// Fichier plus lourd que ce qu'un réseau accepte (Messenger et Instagram : 25 Mo, X : 5 Mo par photo…).
///
/// - Vidéo, sur téléphone : allégée juste sous la limite, comme le fait l'appli Messenger.
/// - Photo : ré-enregistrée en JPEG, un peu plus petite si besoin.
/// - Tout le reste (PC, navigateur, document, vidéo très longue) : l'original part en lien (Cloud, 30 jours).
class FitMedia {
  FitMedia._();

  static const _ch = MethodChannel('fr.louis.messagerie/video');
  static final _progress = <String, void Function(double)>{};
  static var _n = 0;

  static void install() {
    store.mediaFitter = fit;
    store.mediaDiscard = discard;
    store.bigFileLinker = cloud.linkForMessage;
  }

  /// Version plus légère que [max] octets, ou null si ce n'est pas possible ici.
  static Future<XFile?> fit(XFile file, String mime, int max, void Function(double) onProgress) async {
    if (mime.startsWith('video/')) return _video(file, max, onProgress);
    // un GIF animé perdrait son mouvement
    if (mime.startsWith('image/') && mime != 'image/gif') {
      final out = await compute(lighterPhoto, (await file.readAsBytes(), max));
      if (out != null) return XFile.fromData(out, name: 'photo.jpg', mimeType: 'image/jpeg');
    }
    return null;
  }

  static Future<XFile?> _video(XFile file, int max, void Function(double) onProgress) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android || file.path.isEmpty) return null;
    _ch.setMethodCallHandler((call) async {
      final a = call.arguments;
      if (call.method == 'progress' && a is Map) _progress['${a['id']}']?.call((a['p'] as num).toDouble());
    });
    final id = '${_n++}';
    _progress[id] = onProgress;
    try {
      final out = await _ch.invokeMethod<String>('shrink', {'id': id, 'path': file.path, 'max': max});
      return out == null ? null : XFile(out, mimeType: 'video/mp4');
    } finally {
      _progress.remove(id);
    }
  }

  static Future<void> discard(XFile f) async {
    if (kIsWeb || f.path.isEmpty) return;
    try {
      await File(f.path).delete();
    } catch (_) {}
  }
}

/// Photo ré-enregistrée sous [arg].$2 octets : d'abord à pleine définition, puis de plus en plus petite.
Uint8List? lighterPhoto((Uint8List, int) arg) {
  final (bytes, max) = arg;
  try {
    final decoded = img.decodeImage(bytes);
    if (decoded == null) return null;
    final photo = img.bakeOrientation(decoded);
    final side = photo.width > photo.height ? photo.width : photo.height;
    for (final (limit, quality) in const [(1 << 30, 90), (1 << 30, 80), (4096, 85), (2560, 85), (1600, 80)]) {
      if (limit < (1 << 30) && side <= limit) continue;
      final p = side > limit
          ? img.copyResize(photo,
              width: photo.width >= photo.height ? limit : null,
              height: photo.height > photo.width ? limit : null,
              interpolation: img.Interpolation.average)
          : photo;
      final out = img.encodeJpg(p, quality: quality);
      if (out.length <= max) return out;
    }
  } catch (_) {}
  return null;
}
