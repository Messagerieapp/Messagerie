/// Invitation : un QR code (ou un code de 8 caractères) qui permet de créer un compte
/// sur ton serveur sans e-mail, sans numéro et sans compte Google.
class Invite {
  final String homeserver;
  final String token;
  final String? gifKey;
  const Invite(this.homeserver, this.token, {this.gifKey});

  String encode() => Uri(scheme: 'messagerie', host: 'invite', queryParameters: {
        'hs': homeserver,
        't': token,
        if (gifKey != null && gifKey!.isNotEmpty) 'g': gifKey!,
      }).toString();

  /// Accepte le contenu du QR code ou un code tapé à la main.
  static Invite? parse(String raw, {required String defaultHomeserver}) {
    final s = raw.trim();
    if (s.isEmpty) return null;
    if (s.startsWith('messagerie:')) {
      final u = Uri.tryParse(s);
      final hs = u?.queryParameters['hs'];
      final t = u?.queryParameters['t'];
      if (hs == null || t == null) return null;
      return Invite(hs, t, gifKey: u!.queryParameters['g']);
    }
    final code = s.replaceAll(RegExp(r'[\s-]'), '');
    if (!RegExp(r'^[A-Za-z0-9._~]{4,64}$').hasMatch(code)) return null;
    return Invite(defaultHomeserver, code);
  }
}

/// « Léa » → « lea » : un identifiant simple à partir du prénom.
String usernameFromName(String name) {
  const from = 'àâäáãåçéèêëíìîïñóòôöõúùûüýÿœæ';
  const to = 'aaaaaaceeeeiiiinooooouuuuyyoa';
  final b = StringBuffer();
  for (final ch in name.trim().toLowerCase().split('')) {
    final i = from.indexOf(ch);
    final c = i >= 0 ? to[i] : ch;
    if (RegExp(r'[a-z0-9]').hasMatch(c)) {
      b.write(c);
    } else if (c == ' ' || c == '-' || c == '_' || c == '.') {
      b.write('.');
    }
  }
  return b.toString().replaceAll(RegExp(r'\.+'), '.').replaceAll(RegExp(r'^\.|\.$'), '');
}
