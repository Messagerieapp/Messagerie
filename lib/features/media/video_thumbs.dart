import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:fc_native_video_thumbnail/fc_native_video_thumbnail.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/app.dart';
import 'video_page.dart';

/// Vignettes des vidéos.
///
/// - Vidéo envoyée d'ici : une image de la vidéo est jointe au message (vue par tous, sur tous les appareils).
/// - Vidéo reçue sans vignette (Messenger, Instagram…) : l'appareil en fabrique une, une seule fois, et la garde.
///
/// Chaque étape peut échouer sans gêner le reste : on garde alors le fond sombre avec ▶ et la vidéo se lit pareil.
class VideoThumbs {
  VideoThumbs._();

  /// Téléphone, PC (le navigateur ne sait pas lire l'intérieur d'une vidéo).
  static bool get supported => !kIsWeb;

  static bool get _phone => defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS;

  /// Au-delà, on ne télécharge pas juste pour une vignette (données mobiles sur téléphone).
  static int get _maxBytes => _phone ? 40 * 1024 * 1024 : 250 * 1024 * 1024;

  static final _mem = <String, Future<String?>>{};
  static final _done = <String, String>{};

  /// Vignette déjà prête (sans attendre), sinon null.
  static String? ready(String mxc) => _done[mxc];

  /// Chemin d'une image de la vidéo [mxc] (fabriquée au besoin), ou null si impossible.
  static Future<String?> forVideo(String mxc, String? mime) =>
      _mem.putIfAbsent(mxc, () async {
        final p = await _make(mxc, mime);
        if (p != null) _done[mxc] = p;
        return p;
      });

  // au plus deux vidéos en même temps : la conversation reste fluide
  static int _running = 0;
  static final _waiting = <Completer<void>>[];

  static Future<void> _slot() async {
    if (_running < 2) {
      _running++;
      return;
    }
    final c = Completer<void>();
    _waiting.add(c);
    await c.future;
  }

  static void _release() {
    if (_waiting.isNotEmpty) {
      _waiting.removeAt(0).complete();
    } else {
      _running--;
    }
  }

  /// Nom de fichier stable (le même d'un lancement à l'autre).
  static String _key(String mxc) {
    // deux empreintes 32 bits (FNV-1a), calculables aussi dans la version web
    var a = 0x811c9dc5, b = 0x01000193;
    for (final c in mxc.codeUnits) {
      a = ((a ^ c) * 0x01000193) & 0xffffffff;
      b = ((b ^ c) * 0x0100019d) & 0xffffffff;
    }
    return '${a.toRadixString(36)}${b.toRadixString(36)}';
  }

  static String _ext(String? mime) {
    final m = (mime ?? '').toLowerCase();
    if (m.contains('quicktime')) return 'mov';
    if (m.contains('webm')) return 'webm';
    if (m.contains('3gpp')) return '3gp';
    return 'mp4';
  }

  static Future<String?> _make(String mxc, String? mime) async {
    if (!supported || store.api == null) return null;
    File? fail;
    try {
      final dir = Directory('${(await getApplicationSupportDirectory()).path}${Platform.pathSeparator}vignettes');
      await dir.create(recursive: true);
      final key = _key(mxc);
      final out = File('${dir.path}${Platform.pathSeparator}$key.jpg');
      if (await out.exists() && await out.length() > 0) return out.path;
      // déjà essayé sans succès (format rare, trop grosse) : on ne retélécharge pas à chaque affichage
      fail = File('${dir.path}${Platform.pathSeparator}$key.echec');
      if (await fail.exists() && DateTime.now().difference(await fail.lastModified()).inDays < 7) return null;
      await _slot();
      try {
        // PC : la copie sert aussi à la lecture (pas de second téléchargement) ; téléphone : copie jetée après
        final video = _phone
            ? File('${(await getTemporaryDirectory()).path}${Platform.pathSeparator}vignette-$key.${_ext(mime)}')
            : await videoCacheFile(mxc, _ext(mime));
        if (!await video.exists() || await video.length() == 0) {
          if (!await _download(mxc, video)) {
            await fail.writeAsString('');
            return null;
          }
        }
        bool ok;
        try {
          ok = await FcNativeVideoThumbnail().saveThumbnailToFile(
              srcFile: video.path, destFile: out.path, width: 640, height: 640, format: 'jpeg', quality: 80);
        } finally {
          if (_phone) {
            try {
              await video.delete();
            } catch (_) {}
          }
        }
        if (ok && await out.exists() && await out.length() > 0) return out.path;
      } finally {
        _release();
      }
      await fail.writeAsString('');
    } catch (_) {
      try {
        await fail?.writeAsString('');
      } catch (_) {}
    }
    return null;
  }

  /// Téléchargement complet (jamais tout en mémoire), abandonné si la vidéo est trop grosse.
  static Future<bool> _download(String mxc, File dest) async {
    final (stream, length) = await store.api!.downloadStream(mxc);
    if (length != null && length > _maxBytes) {
      await stream.listen(null).cancel();
      return false;
    }
    final part = File('${dest.path}.part');
    final sink = part.openWrite();
    var got = 0;
    var tooBig = false;
    try {
      await for (final chunk in stream) {
        got += chunk.length;
        if (got > _maxBytes) {
          tooBig = true;
          break;
        }
        sink.add(chunk);
      }
      await sink.flush();
    } finally {
      await sink.close();
    }
    if (tooBig || got == 0 || (length != null && length > 0 && got != length)) {
      try {
        await part.delete();
      } catch (_) {}
      return false;
    }
    if (await dest.exists()) await dest.delete();
    await part.rename(dest.path);
    return true;
  }

  /// Image d'une vidéo sur l'appareil (au moment de l'envoyer) : JPEG, largeur, hauteur.
  static Future<(Uint8List, int, int)?> ofLocalFile(String path) async {
    if (!supported || path.isEmpty) return null;
    try {
      final bytes = await FcNativeVideoThumbnail()
          .saveThumbnailToBytes(srcFile: path, width: 640, height: 640, format: 'jpeg', quality: 80)
          .timeout(const Duration(seconds: 20));
      if (bytes == null || bytes.isEmpty) return null;
      final codec = await ui.instantiateImageCodec(bytes);
      final f = await codec.getNextFrame();
      final r = (bytes, f.image.width, f.image.height);
      f.image.dispose();
      return r;
    } catch (_) {
      return null;
    }
  }
}

/// Image d'une vidéo reçue sans vignette : fond sombre ([fallback]) tant qu'elle n'est pas prête.
class VideoThumbImage extends StatefulWidget {
  final String mxc;
  final String? mime;
  final double? width;
  final double? height;
  final Widget fallback;
  const VideoThumbImage({super.key, required this.mxc, this.mime, this.width, this.height, required this.fallback});

  @override
  State<VideoThumbImage> createState() => _VideoThumbImageState();
}

class _VideoThumbImageState extends State<VideoThumbImage> {
  String? _path;

  @override
  void initState() {
    super.initState();
    _path = VideoThumbs.ready(widget.mxc);
    if (_path == null && VideoThumbs.supported) {
      VideoThumbs.forVideo(widget.mxc, widget.mime).then((p) {
        if (mounted && p != null) setState(() => _path = p);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = _path;
    if (p == null) return widget.fallback;
    return Image.file(
      File(p),
      width: widget.width,
      height: widget.height,
      fit: BoxFit.cover,
      gaplessPlayback: true,
      errorBuilder: (_, _, _) => widget.fallback,
    );
  }
}
