import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

/// Image du serveur gardée sur le téléphone : chaque photo, avatar ou GIF n'est téléchargé qu'une fois
/// (moins de réseau = moins de batterie). Sur le web : image réseau classique.
ImageProvider cachedNetworkImage(String url, Map<String, String> headers) {
  if (kIsWeb) return NetworkImage(url, headers: headers);
  return DiskCachedImage(url, headers);
}

class DiskCachedImage extends ImageProvider<DiskCachedImage> {
  final String url;
  final Map<String, String> headers;
  const DiskCachedImage(this.url, this.headers);

  static Directory? _dir;
  static final _client = http.Client();

  static Future<Directory> _cacheDir() async {
    if (_dir != null) return _dir!;
    final base = await getApplicationCacheDirectory();
    final d = Directory('${base.path}/images');
    if (!d.existsSync()) d.createSync(recursive: true);
    _prune(d);
    return _dir = d;
  }

  /// Au-delà de 400 Mo, les images les plus anciennes sont effacées (elles se retéléchargent au besoin).
  static void _prune(Directory d) {
    Future(() {
      final files = d.listSync().whereType<File>().toList();
      var total = files.fold<int>(0, (s, f) => s + f.lengthSync());
      if (total < 400 * 1024 * 1024) return;
      files.sort((a, b) => a.statSync().modified.compareTo(b.statSync().modified));
      for (final f in files) {
        if (total < 300 * 1024 * 1024) break;
        total -= f.lengthSync();
        f.deleteSync();
      }
    }).catchError((_) {});
  }

  // nom de fichier stable à partir de l'adresse (deux empreintes FNV-1a 32 bits), sans le jeton de connexion
  static String _name(String url) {
    int fnv(int seed) {
      var h = seed;
      for (final c in url.codeUnits) {
        h = ((h ^ c) * 16777619) & 0xFFFFFFFF;
      }
      return h;
    }

    return '${fnv(2166136261).toRadixString(16)}${fnv(84696351).toRadixString(16)}_${url.length}';
  }

  @override
  Future<DiskCachedImage> obtainKey(ImageConfiguration configuration) => SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(DiskCachedImage key, ImageDecoderCallback decode) =>
      MultiFrameImageStreamCompleter(codec: _load(decode), scale: 1.0, debugLabel: url);

  Future<ui.Codec> _load(ImageDecoderCallback decode) async {
    Uint8List? bytes;
    File? f;
    try {
      f = File('${(await _cacheDir()).path}/${_name(url)}');
      if (f.existsSync()) bytes = await f.readAsBytes();
    } catch (_) {}
    if (bytes == null || bytes.isEmpty) {
      final res = await _client.get(Uri.parse(url), headers: headers).timeout(const Duration(seconds: 60));
      if (res.statusCode >= 400 || res.bodyBytes.isEmpty) throw Exception('HTTP ${res.statusCode}');
      bytes = res.bodyBytes;
      try {
        await f?.writeAsBytes(bytes, flush: false);
      } catch (_) {}
    }
    return decode(await ui.ImmutableBuffer.fromUint8List(bytes));
  }

  @override
  bool operator ==(Object other) => other is DiskCachedImage && other.url == url;

  @override
  int get hashCode => url.hashCode;
}
