import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// Copie locale des conversations : l'appli s'ouvre instantanément et reste lisible hors ligne.
/// Le serveur (VPS) reste la référence ; ce fichier n'est qu'une copie.
class LocalCache {
  static Future<File?> _file() async {
    if (kIsWeb) return null;
    final dir = await getApplicationSupportDirectory();
    return File('${dir.path}/messagerie-cache.json');
  }

  static Future<Map<String, dynamic>?> load() async {
    try {
      final f = await _file();
      if (f == null || !await f.exists()) return null;
      final s = await f.readAsString();
      return await compute(_decode, s);
    } catch (_) {
      return null;
    }
  }

  static Map<String, dynamic> _decode(String s) => Map<String, dynamic>.from(jsonDecode(s));

  static Future<void> save(Map<String, dynamic> data) async {
    File? tmp;
    try {
      final f = await _file();
      if (f == null) return;
      // fichier temporaire propre à chaque écriture : l'appli et le réveil par push peuvent écrire en même temps
      tmp = File('${f.path}.${pid}_${DateTime.now().microsecondsSinceEpoch}.tmp');
      // mise en texte hors de l'écran (pas de saccade avec beaucoup de conversations)
      final text = await compute(jsonEncode, data);
      await tmp.writeAsString(text, flush: true);
      await tmp.rename(f.path);
    } catch (_) {
      try {
        if (tmp != null && await tmp.exists()) await tmp.delete();
      } catch (_) {}
    }
  }

  static Future<void> clear() async {
    try {
      final f = await _file();
      if (f != null && await f.exists()) await f.delete();
    } catch (_) {}
  }
}
