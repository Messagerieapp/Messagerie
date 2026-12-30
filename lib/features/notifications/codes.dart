/// Code de vérification dans un message (« Votre code est 482 913 »), pour le bouton « Copier le code ».

final _word = RegExp(
    r'\b(codes?|otp|pin|passcode|mot de passe|password|v[ée]rification|authentification|digicode)(?![\wéè])',
    caseSensitive: false);
final _notACode = RegExp(
    r'code\s*(promo|postal|avantage|r[ée]duc|barre|parrain|cadeau|de la route)|promo\s*code',
    caseSensitive: false);

/// 4 à 8 chiffres, « 123 456 », « 123-456 » ou « G-123456 ». Jamais un morceau de numéro de téléphone,
/// un montant, une date ou une heure.
final _digits = RegExp(
    r'(?<![\d.,/:+*€$-])(?<!\d )(?:\d{3}[ \u00a0-]\d{3}|\d{4,8})(?![\d*]|[ \u00a0.-]\d|[.,/:]\d|[ \u00a0]?(?:€|\$|eur\b|euros?\b|%))|(?<=\bG-)\d{6}(?!\d)',
    caseSensitive: false);

String? codeIn(String text) {
  if (text.length > 600 || _notACode.hasMatch(text)) return null;
  final clean = text.replaceAll(RegExp(r'https?://\S+'), ' ');
  final words = _word.allMatches(clean).toList();
  if (words.isEmpty) return null;
  // le nombre le plus proche du mot « code », de préférence juste après
  String? best;
  var bestDistance = 1 << 30;
  for (final d in _digits.allMatches(clean)) {
    for (final w in words) {
      final dist = d.start >= w.end ? d.start - w.end : (w.start - d.end) * 2 + 4;
      if (dist < bestDistance) {
        bestDistance = dist;
        best = d.group(0);
      }
    }
  }
  if (best == null || bestDistance > 120) return null;
  return best.replaceAll(RegExp(r'\D'), '');
}
