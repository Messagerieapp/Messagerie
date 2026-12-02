import '../../core/app.dart';
import '../../core/settings.dart';

// ---------------------------------------------------------------------------
// Détecteurs simples, sans réseau : tout se calcule sur l'appareil.
// ---------------------------------------------------------------------------

/// Nom de l'alphabet non latin dominant d'un texte, ou null s'il est écrit en a-z.
String? nonLatinScript(String text) {
  var latin = 0;
  final other = <String, int>{};
  for (final r in text.runes) {
    if ((r >= 0x41 && r <= 0x5A) || (r >= 0x61 && r <= 0x7A) || (r >= 0xC0 && r <= 0x24F)) {
      latin++;
      continue;
    }
    final s = _script(r);
    if (s != null) other[s] = (other[s] ?? 0) + 1;
  }
  if (other.isEmpty) return null;
  final best = other.entries.reduce((a, b) => a.value >= b.value ? a : b);
  if (best.value < 3 || best.value < (latin + best.value) * 0.3) return null;
  return best.key;
}

String? _script(int r) {
  if (r >= 0x370 && r <= 0x3FF) return 'grec';
  if (r >= 0x400 && r <= 0x52F) return 'cyrillique';
  if (r >= 0x530 && r <= 0x58F) return 'arménien';
  if (r >= 0x590 && r <= 0x5FF) return 'hébreu';
  if ((r >= 0x600 && r <= 0x6FF) || (r >= 0x750 && r <= 0x77F) || (r >= 0xFB50 && r <= 0xFEFF)) return 'arabe';
  if (r >= 0x900 && r <= 0xDFF) return 'indien';
  if (r >= 0xE00 && r <= 0xE7F) return 'thaï';
  if (r >= 0x10A0 && r <= 0x10FF) return 'géorgien';
  if ((r >= 0x1100 && r <= 0x11FF) || (r >= 0xAC00 && r <= 0xD7AF)) return 'coréen';
  if (r >= 0x3040 && r <= 0x30FF) return 'japonais';
  if (r >= 0x4E00 && r <= 0x9FFF) return 'chinois';
  return null;
}

const _stop = <String, Set<String>>{
  'français': {
    'le', 'la', 'les', 'des', 'est', 'et', 'je', 'tu', 'il', 'elle', 'nous', 'vous', 'pas', 'qui', 'une', 'un', 'du',
    'au', 'aux', 'ce', 'cette', 'ça', 'ca', 'mais', 'ou', 'donc', 'pour', 'avec', 'sur', 'dans', 'mon', 'ma', 'mes',
    'ton', 'ta', 'tes', 'suis', 'es', 'sont', 'ai', 'as', 'avez', 'fait', "c'est", "j'ai", 'oui', 'merci', 'bien',
    'très', 'tres', 'trop', 'aussi', 'quoi', 'quand', 'alors', 'bon', 'bonjour', 'salut', 'demain', 'soir', 'rien',
    'tout', 'moi', 'toi', 'ok', 'cool', 'bisous', 'stp', 'vais', 'va', 'peux', 'veux', 'faut', 'ya', 'été',
  },
  'anglais': {
    'the', 'and', 'is', 'are', 'you', 'it', 'to', 'of', 'that', 'this', 'was', 'for', 'with', 'have', 'not', 'be',
    'at', 'my', 'your', 'what', 'just', 'yes', 'thanks', 'please', 'can', 'will', "don't", "i'm", "it's", 'we',
    'they', 'he', 'she', 'how', 'hello', 'hi', 'good', 'thank', 'see', 'there', 'about', 'would', 'should',
  },
  'espagnol': {
    'el', 'los', 'las', 'y', 'yo', 'pero', 'por', 'una', 'muy', 'gracias', 'hola', 'sí', 'qué', 'como', 'está',
    'estoy', 'hay', 'del', 'al', 'bueno', 'también', 'tengo', 'eso', 'esta', 'para', 'con',
  },
  'allemand': {
    'der', 'die', 'das', 'und', 'ist', 'ich', 'du', 'nicht', 'ein', 'eine', 'zu', 'mit', 'auf', 'für', 'ja', 'nein',
    'danke', 'bitte', 'was', 'wie', 'auch', 'noch', 'hallo', 'sie', 'wir', 'aber',
  },
  'italien': {
    'il', 'che', 'è', 'io', 'non', 'per', 'con', 'sono', 'ciao', 'grazie', 'anche', 'come', 'cosa', 'questo', 'molto',
    'bene', 'della', 'ho', 'gli', 'perché',
  },
  'portugais': {
    'o', 'os', 'eu', 'você', 'não', 'uma', 'muito', 'obrigado', 'obrigada', 'olá', 'sim', 'tudo', 'bem', 'também',
    'isso', 'tá', 'com', 'para', 'meu',
  },
  'néerlandais': {'het', 'een', 'ik', 'je', 'niet', 'van', 'dat', 'op', 'met', 'voor', 'nee', 'hoi', 'wat', 'ook', 'maar'},
};

/// Langue probable d'un texte (« français », « anglais »…), ou null si trop court pour savoir.
String? guessLanguage(String text) {
  final words = text
      .toLowerCase()
      .replaceAll(RegExp(r'https?://\S+'), ' ')
      .split(RegExp(r"[^a-zà-ÿœæ']+"))
      .where((w) => w.isNotEmpty)
      .toList();
  if (words.length < 12) return null;
  final score = <String, int>{};
  for (final w in words) {
    for (final e in _stop.entries) {
      if (e.value.contains(w)) score[e.key] = (score[e.key] ?? 0) + 1;
    }
  }
  if (score.isEmpty) return null;
  final best = score.entries.reduce((a, b) => a.value >= b.value ? a : b);
  if (best.value < 3) return null;
  // Conversation mixte : dès qu'il y a une vraie part de français, on la garde en français.
  final fr = score['français'] ?? 0;
  if (best.key != 'français' && fr >= best.value * 0.6) return 'français';
  return best.key;
}

/// Texte écrit (sans pièces jointes) d'une conversation, pour les détecteurs.
String textOf(Contact c, {int max = 60}) {
  final msgs = store.mergedTimeline(c).where((m) => m.msgtype == 'm.text' && !m.deleted).toList();
  return msgs.reversed.take(max).map((m) => m.body).join('\n');
}

const _frenchPrefixes = ['33', '262', '590', '594', '596', '687', '689', '508', '681'];

/// Pourquoi un numéro a l'air bizarre (pub, service, étranger…), sinon null.
String? weirdNumberReason(Contact c) {
  if (c.rooms.any(store.isGroup)) return null;
  // un numéro enregistré dans le téléphone a été voulu : on n'y touche pas
  if (store.cardOf(c.key)['deviceId'] != null) return null;
  final name = c.name.trim();
  final compact = name.replaceAll(RegExp(r'[\s.\-()\u200e\u200f\u202a-\u202e\u2066-\u2069]'), '');
  if (RegExp(r'^\d{3,6}$').hasMatch(compact)) return 'Numéro court (service, publicité)';
  if (RegExp(r'^(\+33|0033|0)8\d{8}$').hasMatch(compact)) return 'Numéro spécial (08…)';
  if (RegExp(r'^(\+|00)\d{8,15}$').hasMatch(compact)) {
    final d = compact.replaceFirst(RegExp(r'^(\+|00)'), '');
    if (!_frenchPrefixes.any(d.startsWith)) return 'Numéro étranger';
  }
  // numéro sans nom : pas dans tes contacts
  if (RegExp(r'^(\+|00)?\d{8,15}$').hasMatch(compact)) return 'Numéro inconnu (pas dans tes contacts)';
  final sms = c.rooms.every((r) => store.networkOf(r) == Network.sms);
  if (sms && RegExp(r'^[A-Z0-9\-_]{3,11}$').hasMatch(compact) && RegExp(r'[A-Z]').hasMatch(compact)) {
    return 'Expéditeur automatique';
  }
  return null;
}

String ago(int ts) {
  final days = DateTime.now().difference(DateTime.fromMillisecondsSinceEpoch(ts)).inDays;
  if (days < 60) return 'il y a $days jours';
  if (days < 365) return 'il y a ${days ~/ 30} mois';
  final y = days ~/ 365;
  return 'il y a $y an${y > 1 ? 's' : ''}';
}

// ---------------------------------------------------------------------------
// Regroupement : qui est la même personne sur plusieurs messageries ?
// ---------------------------------------------------------------------------

class GroupProposal {
  final List<Contact> contacts;
  final String reason;
  GroupProposal(this.contacts, this.reason);
  String get id => 'group:${(contacts.map((c) => c.key).toList()..sort()).join('|')}';
}

List<GroupProposal> groupProposals() {
  final list = store
      .contacts(focus: false)
      .where((c) => c.rooms.isNotEmpty && !c.rooms.any(store.isGroup))
      .toList();
  final parent = List<int>.generate(list.length, (i) => i);
  int find(int i) => parent[i] == i ? i : parent[i] = find(parent[i]);
  final reasons = <int, String>{};
  void join(int a, int b, String why) {
    final ra = find(a), rb = find(b);
    if (ra == rb) return;
    // une proposition refusée ne revient pas
    final pair = ([list[a].key, list[b].key]..sort()).join('|');
    if (store.isDismissed(pair) || store.isDismissed('group:$pair')) return;
    parent[rb] = ra;
    final prev = reasons[ra] ?? reasons[rb];
    reasons[ra] = prev == null || why == 'Même numéro de téléphone' ? why : prev;
  }

  // 1. même numéro (SMS ↔ WhatsApp ↔ fiche du téléphone)
  final byPhone = <String, int>{};
  for (var i = 0; i < list.length; i++) {
    for (final p in store.phonesOf(list[i])) {
      final k = ContactsData.cardValueKey('phones', p);
      final j = byPhone[k];
      if (j == null) {
        byPhone[k] = i;
      } else {
        join(j, i, 'Même numéro de téléphone');
      }
    }
  }

  // 2. même nom complet, ou un nom inclus dans l'autre (« Benoit Guerard » / « Benoit Antoine Guerard »)
  final tokens = [for (final c in list) AppStore.normalize(c.name).split(' ').where((w) => w.isNotEmpty).toList()];
  final firstCount = <String, int>{};
  for (final t in tokens) {
    if (t.isNotEmpty) firstCount[t.first] = (firstCount[t.first] ?? 0) + 1;
  }
  for (var i = 0; i < list.length; i++) {
    for (var j = i + 1; j < list.length; j++) {
      final a = tokens[i], b = tokens[j];
      if (a.isEmpty || b.isEmpty || a.first.length < 3 || a.first != b.first) continue;
      if (AppStore.looksLikePhone(list[i].name) || AppStore.looksLikePhone(list[j].name)) continue;
      final netsA = store.networksOf(list[i]), netsB = store.networksOf(list[j]);
      final sameNet = netsA.intersection(netsB).isNotEmpty;
      final full = a.length >= 2 && b.length >= 2;
      if (full && (a.join(' ') == b.join(' ') || a.toSet().containsAll(b) || b.toSet().containsAll(a))) {
        if (!sameNet) join(i, j, 'Même nom sur des réseaux différents');
        continue;
      }
      // prénom seul d'un côté (« Julie » / « Julie Bernard ») : seulement si ce prénom est rare chez toi
      if (sameNet || (firstCount[a.first] ?? 0) > 2) continue;
      if (a.length >= 2 && b.length >= 2) {
        if (a[1].isNotEmpty && b[1].isNotEmpty && a[1][0] == b[1][0]) join(i, j, 'Même prénom, même initiale');
      } else {
        join(i, j, 'Même prénom sur des réseaux différents');
      }
    }
  }

  final clusters = <int, List<int>>{};
  for (var i = 0; i < list.length; i++) {
    clusters.putIfAbsent(find(i), () => []).add(i);
  }
  final out = <GroupProposal>[];
  for (final e in clusters.entries) {
    if (e.value.length < 2 || e.value.length > 6) continue;
    final p = GroupProposal([for (final i in e.value) list[i]], reasons[e.key] ?? 'Même personne ?');
    if (!store.isDismissed(p.id)) out.add(p);
  }
  // les numéros identiques d'abord (les plus sûrs)
  out.sort((a, b) => (a.reason.startsWith('Même numéro') ? 0 : 1) - (b.reason.startsWith('Même numéro') ? 0 : 1));
  return out;
}

// ---------------------------------------------------------------------------
// Faire le tri
// ---------------------------------------------------------------------------

class TidyItem {
  final Contact contact;
  final String detail;
  TidyItem(this.contact, this.detail);
}

class TidyReport {
  final List<TidyItem> weird = [];
  final List<TidyItem> script = [];
  final List<TidyItem> language = [];
  final List<TidyItem> old = [];
  int analysed = 0;
}

TidyReport analyseForTidy({required int oldMonths}) {
  final r = TidyReport();
  final limit = DateTime.now().subtract(Duration(days: oldMonths * 30)).millisecondsSinceEpoch;
  for (final c in store.contacts(focus: false)) {
    if (store.isFavorite(c.key) || store.data.exceptions.contains(c.key)) continue;
    r.analysed++;
    bool ignored(String cat) => store.isDismissed('tidy:$cat:${c.key}');
    final w = weirdNumberReason(c);
    if (w != null && !ignored('weird')) {
      r.weird.add(TidyItem(c, w));
      continue;
    }
    final text = '${c.name}\n${textOf(c)}';
    final s = nonLatinScript(text);
    if (s != null && !ignored('script')) {
      r.script.add(TidyItem(c, 'Écrit en alphabet $s'));
      continue;
    }
    final lang = guessLanguage(textOf(c));
    if (lang != null && lang != 'français' && !ignored('lang')) {
      r.language.add(TidyItem(c, 'Plutôt en $lang'));
      continue;
    }
    if (c.lastTs > 0 && c.lastTs < limit && !ignored('old')) {
      r.old.add(TidyItem(c, 'Dernier message ${ago(c.lastTs)}'));
    }
  }
  r.old.sort((a, b) => a.contact.lastTs.compareTo(b.contact.lastTs));
  return r;
}
