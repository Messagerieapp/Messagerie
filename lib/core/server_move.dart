import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'matrix_api.dart';

/// Déménagement du serveur, sans rien demander à l'utilisateur.
///
/// Le serveur annonce son adresse officielle dans `/.well-known/matrix/client`
/// (`m.homeserver.base_url`). Si elle diffère de celle que l'appli utilise, l'appli
/// vérifie que la nouvelle adresse répond en HTTPS et reconnaît le même compte
/// (même jeton, même identifiant), puis l'adopte. Au moindre doute, rien ne change :
/// l'ancienne adresse continue d'être utilisée et on réessaie plus tard.
class ServerMove {
  static const _checkEvery = Duration(hours: 6);
  static bool _busy = false;

  /// Renvoie la nouvelle adresse adoptée, ou null si rien n'a changé.
  static Future<String?> checkAndApply(MatrixApi api, {bool force = false}) async {
    if (_busy || api.accessToken == null || api.userId == null) return null;
    _busy = true;
    try {
      final p = await SharedPreferences.getInstance();
      final now = DateTime.now().millisecondsSinceEpoch;
      final last = p.getInt('hsMoveCheckAt') ?? 0;
      if (!force && now - last < _checkEvery.inMilliseconds) return null;
      await p.setInt('hsMoveCheckAt', now);

      final next = await _announced(api.homeserver);
      if (next == null) return null;
      if (!await _sameAccount(next, api.accessToken!, api.userId!)) return null;

      await p.setString('hsMovedFrom', _clean(api.homeserver));
      api.homeserver = next;
      await p.setString('hs', next);
      // le push doit être réinscrit avec la nouvelle adresse au prochain démarrage du push
      await p.remove('pushDay');
      return next;
    } catch (_) {
      return null;
    } finally {
      _busy = false;
    }
  }

  static String _clean(String s) => s.trim().replaceFirst(RegExp(r'/+$'), '');

  static Future<String?> _announced(String current) async {
    final base = _clean(current);
    if (base.isEmpty) return null;
    final r = await http.get(Uri.parse('$base/.well-known/matrix/client')).timeout(const Duration(seconds: 15));
    if (r.statusCode != 200) return null;
    final j = jsonDecode(utf8.decode(r.bodyBytes));
    if (j is! Map) return null;
    final hs = j['m.homeserver'];
    if (hs is! Map || hs['base_url'] is! String) return null;
    final next = _clean(hs['base_url'] as String);
    if (next.isEmpty || next == base) return null;
    final u = Uri.tryParse(next);
    if (u == null || u.scheme != 'https' || u.host.isEmpty || u.hasQuery || u.hasFragment) return null;
    return next;
  }

  static Future<bool> _sameAccount(String next, String token, String userId) async {
    final v = await http.get(Uri.parse('$next/_matrix/client/versions')).timeout(const Duration(seconds: 15));
    if (v.statusCode != 200) return false;
    final w = await http.get(Uri.parse('$next/_matrix/client/v3/account/whoami'),
        headers: {'Authorization': 'Bearer $token'}).timeout(const Duration(seconds: 15));
    if (w.statusCode != 200) return false;
    final j = jsonDecode(utf8.decode(w.bodyBytes));
    return j is Map && j['user_id'] == userId;
  }
}
