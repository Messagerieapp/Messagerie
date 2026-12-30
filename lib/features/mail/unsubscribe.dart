import 'package:http/http.dart' as http;

/// Désabonnement annoncé par l'expéditeur dans l'en-tête de l'e-mail (List-Unsubscribe, RFC 2369 et 8058).
/// On n'invente rien : sans cet en-tête, pas de bouton.
class Unsubscribe {
  final Uri? web;
  final Uri? mailto;
  /// Le site accepte la demande directement, sans page à ouvrir.
  final bool oneClick;
  const Unsubscribe({this.web, this.mailto, this.oneClick = false});

  static Unsubscribe? parse(String? header, String? post) {
    if (header == null) return null;
    Uri? web, mailto;
    final flat = header.replaceAll(RegExp(r'[\r\n\t]'), '');
    for (final m in RegExp(r'<([^>]+)>').allMatches(flat)) {
      final u = Uri.tryParse(m.group(1)!.replaceAll(' ', ''));
      if (u == null) continue;
      if (u.scheme == 'https' && _publicHost(u.host)) web ??= u;
      if (u.scheme == 'mailto' && u.path.contains('@')) mailto ??= u;
    }
    if (web == null && mailto == null) return null;
    final one = web != null && (post ?? '').replaceAll(' ', '').toLowerCase().contains('list-unsubscribe=one-click');
    return Unsubscribe(web: web, mailto: mailto, oneClick: one);
  }

  /// Un e-mail ne doit jamais faire contacter un appareil de la maison.
  static bool _publicHost(String h) =>
      h.contains('.') &&
      !h.contains(':') &&
      !RegExp(r'^[\d.]+$').hasMatch(h) &&
      !RegExp(r'\.(local|lan|home|internal|localhost|box)$', caseSensitive: false).hasMatch(h);

  /// Demande directe. Vrai seulement si le site a accepté.
  Future<bool> send({http.Client? client}) async {
    if (!oneClick) return false;
    final c = client ?? http.Client();
    try {
      final req = http.Request('POST', web!)
        ..followRedirects = false
        ..headers['Content-Type'] = 'application/x-www-form-urlencoded'
        ..body = 'List-Unsubscribe=One-Click';
      final r = await c.send(req).timeout(const Duration(seconds: 20));
      return r.statusCode >= 200 && r.statusCode < 300;
    } catch (_) {
      return false;
    } finally {
      if (client == null) c.close();
    }
  }
}
