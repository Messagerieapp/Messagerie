import 'dart:typed_data';

import 'unsubscribe.dart';

/// Un e-mail, tel qu'affiché dans la liste.
class MailItem {
  final int uid;
  final String fromName;
  final String fromEmail;
  final String subject;
  final DateTime date;
  bool seen;
  final String? messageId;
  final List<String> to;
  final List<String> cc;

  /// fil Gmail (X-GM-THRID), sinon null : le regroupement se fait alors par sujet
  final int? thread;

  /// dossier IMAP d'où l'e-mail a été listé (les numéros [uid] n'ont de sens que dans ce dossier) ; null : boîte de réception
  final String? box;

  /// destinataires lisibles (« Jean, Marie ») : affichés à la place de l'expéditeur dans Envoyés et Brouillons
  final String toLabel;
  bool starred = false; // suivi (étoile)
  String folder = 'inbox'; // dossier affiché quand l'e-mail a été listé (id de [mailFolders])
  String account = ''; // adresse de la boîte d'où vient l'e-mail
  String? body; // chargé à l'ouverture
  String? html; // mise en page d'origine (images intégrées comprises), chargée à l'ouverture
  Unsubscribe? unsubscribe; // désabonnement proposé par l'expéditeur, connu à l'ouverture
  List<MailAttachment> attachments = []; // pièces jointes, chargées à l'ouverture
  MailItem({
    required this.uid,
    required this.fromName,
    required this.fromEmail,
    required this.subject,
    required this.date,
    required this.seen,
    this.messageId,
    this.to = const [],
    this.cc = const [],
    this.thread,
    this.box,
    this.toLabel = '',
  });
}

/// Sujet sans « Re: », « TR: », « Fwd: »… ni numéros changeants : clé de regroupement en conversation.
String mailSubjectKey(String subject) {
  var s = subject.trim().toLowerCase();
  final prefix = RegExp(r'^((re|tr|fw|fwd|réf|ref|aw|wg)\s*(\[\d+\])?\s*:\s*)+');
  s = s.replaceFirst(prefix, '');
  // identifiants techniques (numéros de build, de commande…) : même conversation
  s = s.replaceAll(RegExp(r'\(?#?\b(?=[0-9a-f]*\d)[0-9a-f]{7,40}\b\)?'), '').replaceAll(RegExp(r'\d+'), '#');
  return s.replaceAll(RegExp(r'\s+'), ' ').trim();
}

/// Une conversation : ses e-mails, le plus récent d'abord.
class MailThread {
  final List<MailItem> items;
  MailThread(this.items);
  MailItem get latest => items.first;
  bool get unread => items.any((m) => !m.seen);
  String get key => '${latest.account}|${latest.uid}|${latest.box}';
}

/// Regroupe les e-mails par conversation (fil Gmail, sinon même sujet), la plus récente en haut.
/// Même sujet mais expéditeurs différents (« Facture » d'EDF et d'Orange) : conversations séparées,
/// sauf pour un échange (« Re: », « TR: ») où chacun répond à l'autre.
List<MailThread> groupMailThreads(List<MailItem> items) {
  final sorted = [...items]..sort((x, y) => y.date.compareTo(x.date));
  final byThread = <String, MailThread>{};
  final bySender = <String, MailThread>{}; // compte | sujet | domaine de l'expéditeur
  final bySubject = <String, MailThread>{}; // compte | sujet (échanges seulement)
  final exchanges = <MailThread>{};
  final replyRe = RegExp(r'^\s*(re|tr|fw|fwd|réf|ref|aw|wg)\s*(\[\d+\])?\s*:', caseSensitive: false);
  final out = <MailThread>[];
  for (final m in sorted) {
    final subject = mailSubjectKey(m.subject);
    final domain = m.fromEmail.toLowerCase().split('@').last;
    final tk = m.thread == null ? null : '${m.account}|${m.thread}';
    final sk = '${m.account}|$subject';
    final dk = '$sk|$domain';
    final reply = replyRe.hasMatch(m.subject);
    MailThread? t = tk == null ? null : byThread[tk];
    if (t == null && subject.isNotEmpty) {
      t = bySender[dk];
      final any = bySubject[sk];
      if (t == null && any != null && (reply || exchanges.contains(any))) t = any;
    }
    if (t == null) {
      t = MailThread([m]);
      out.add(t);
    } else {
      t.items.add(m);
    }
    if (reply) exchanges.add(t);
    if (tk != null) byThread.putIfAbsent(tk, () => t!);
    if (subject.isNotEmpty) {
      bySender.putIfAbsent(dk, () => t!);
      bySubject.putIfAbsent(sk, () => t!);
    }
  }
  return out;
}

/// Les dossiers proposés, dans l'ordre de Gmail. [id] : repère interne, [label] : nom affiché.
class MailFolder {
  final String id;
  final String label;
  const MailFolder(this.id, this.label);
}

const mailFolders = [
  MailFolder('inbox', 'Réception'),
  MailFolder('starred', 'Suivis'),
  MailFolder('sent', 'Envoyés'),
  MailFolder('drafts', 'Brouillons'),
  MailFolder('all', 'Tous les e-mails'),
  MailFolder('spam', 'Spam'),
  MailFolder('trash', 'Corbeille'),
];

/// Un dossier tel que le serveur le décrit : chemin, nom, drapeaux (« sent », « junk »… en minuscules).
typedef ServerBox = ({String path, String name, Set<String> flags});

/// Trouve le dossier du serveur qui correspond à [id] : d'abord par son drapeau officiel (le nom change
/// avec la langue du compte : « Envoyés », « Sent Mail »…), sinon par son nom. null : pas de tel dossier.
String? pickMailFolder(List<ServerBox> boxes, String id) {
  const flag = {
    'sent': 'sent',
    'drafts': 'drafts',
    'spam': 'junk',
    'trash': 'trash',
    'all': 'all',
    'starred': 'flagged',
    'archive': 'archive',
  };
  final names = {
    'sent': RegExp(r'^(sent|envoy|[ée]l[ée]ments envoy|messages envoy|sent (mail|items|messages))', caseSensitive: false),
    'drafts': RegExp(r'^(drafts?|brouillons?)$', caseSensitive: false),
    'spam': RegExp(r'^(spam|junk|bulk|courrier ind[ée]sirable|ind[ée]sirables?|junk (e-?mail|mail))$', caseSensitive: false),
    'trash': RegExp(r'^(trash|corbeille|deleted( items| messages)?|[ée]l[ée]ments supprim[ée]s|bin)$', caseSensitive: false),
    'all': RegExp(r'^(all mail|tous les messages)$', caseSensitive: false),
    'archive': RegExp(r'^(archives?)$', caseSensitive: false),
  };
  if (id == 'inbox') return 'INBOX';
  final f = flag[id];
  if (f != null) {
    for (final b in boxes) {
      if (b.flags.contains(f)) return b.path;
    }
  }
  final re = names[id];
  if (re != null) {
    for (final b in boxes) {
      final leaf = b.name.isNotEmpty ? b.name : b.path.split(RegExp(r'[/.]')).last;
      if (re.hasMatch(leaf.trim())) return b.path;
    }
  }
  return null;
}

/// Une page d'e-mails, et où reprendre pour charger les plus anciens (null : il n'y en a plus).
class MailBatch {
  final List<MailItem> items;
  final int? next;
  const MailBatch(this.items, this.next);
}

/// Une pièce jointe : à l'envoi (choisie dans le téléphone) ou à la lecture (reçue, déjà en mémoire).
class MailAttachment {
  final String name;
  final Uint8List bytes;
  final String mime;
  final String? cid; // identifiant d'une image placée dans le texte (« cid: »)
  final bool logo; // petite image sans nom (logo de signature) : jamais montrée en pièce jointe
  MailAttachment(this.name, this.bytes, this.mime, {this.cid, this.logo = false});
  int get size => bytes.length;
  bool get isImage => mime.toLowerCase().startsWith('image/');
}

class MailAccount {
  final String email;
  final String password;
  final String imapHost;
  final int imapPort;
  final String smtpHost;
  final int smtpPort;
  final bool smtpSsl; // true : SSL direct (465), false : STARTTLS (587)
  final String label;

  const MailAccount(
    this.email,
    this.password, {
    this.imapHost = 'imap.gmail.com',
    this.imapPort = 993,
    this.smtpHost = 'smtp.gmail.com',
    this.smtpPort = 465,
    this.smtpSsl = true,
    this.label = 'Gmail',
  });

  Map<String, dynamic> toJson() => {
    'email': email,
    'password': password,
    'imapHost': imapHost,
    'imapPort': imapPort,
    'smtpHost': smtpHost,
    'smtpPort': smtpPort,
    'smtpSsl': smtpSsl,
    'label': label,
  };

  factory MailAccount.fromJson(Map m) {
    final email = '${m['email']}';
    final p = presetFor(email);
    return MailAccount(
      email,
      '${m['password'] ?? ''}',
      imapHost: m['imapHost'] as String? ?? p?.imapHost ?? 'imap.gmail.com',
      imapPort: (m['imapPort'] as num?)?.toInt() ?? p?.imapPort ?? 993,
      smtpHost: m['smtpHost'] as String? ?? p?.smtpHost ?? 'smtp.gmail.com',
      smtpPort: (m['smtpPort'] as num?)?.toInt() ?? p?.smtpPort ?? 465,
      smtpSsl: m['smtpSsl'] as bool? ?? p?.smtpSsl ?? true,
      label: m['label'] as String? ?? p?.label ?? 'E-mail',
    );
  }

  MailAccount withCredentials(String email, String password) => MailAccount(
    email,
    password,
    imapHost: imapHost,
    imapPort: imapPort,
    smtpHost: smtpHost,
    smtpPort: smtpPort,
    smtpSsl: smtpSsl,
    label: label,
  );
}

/// Fournisseurs connus : réglages remplis tout seuls. [help] : où créer un mot de passe d'application, si besoin.
class MailPreset {
  final String id;
  final String label;
  final List<String> domains;
  final String imapHost;
  final int imapPort;
  final String smtpHost;
  final int smtpPort;
  final bool smtpSsl;
  final String? appPasswordUrl;
  final String passwordLabel;
  const MailPreset(
    this.id,
    this.label,
    this.domains,
    this.imapHost,
    this.smtpHost, {
    this.imapPort = 993,
    this.smtpPort = 465,
    this.smtpSsl = true,
    this.appPasswordUrl,
    this.passwordLabel = 'Mot de passe',
  });

  MailAccount account(String email, String password) => MailAccount(
    email,
    password,
    imapHost: imapHost,
    imapPort: imapPort,
    smtpHost: smtpHost,
    smtpPort: smtpPort,
    smtpSsl: smtpSsl,
    label: label,
  );
}

const mailPresets = [
  MailPreset(
    'gmail',
    'Gmail',
    ['gmail.com', 'googlemail.com'],
    'imap.gmail.com',
    'smtp.gmail.com',
    appPasswordUrl: 'https://myaccount.google.com/apppasswords',
    passwordLabel: 'Code de 16 lettres',
  ),
  MailPreset('laposte', 'La Poste', ['laposte.net'], 'imap.laposte.net', 'smtp.laposte.net'),
  MailPreset('orange', 'Orange', ['orange.fr', 'wanadoo.fr'], 'imap.orange.fr', 'smtp.orange.fr'),
  MailPreset('free', 'Free', ['free.fr'], 'imap.free.fr', 'smtp.free.fr'),
  MailPreset('sfr', 'SFR', ['sfr.fr', 'neuf.fr'], 'imap.sfr.fr', 'smtp.sfr.fr'),
  MailPreset(
    'yahoo',
    'Yahoo',
    ['yahoo.fr', 'yahoo.com'],
    'imap.mail.yahoo.com',
    'smtp.mail.yahoo.com',
    appPasswordUrl: 'https://login.yahoo.com/account/security',
    passwordLabel: 'Mot de passe d\'application',
  ),
  MailPreset(
    'icloud',
    'iCloud',
    ['icloud.com', 'me.com', 'mac.com'],
    'imap.mail.me.com',
    'smtp.mail.me.com',
    smtpPort: 587,
    smtpSsl: false,
    appPasswordUrl: 'https://account.apple.com',
    passwordLabel: 'Mot de passe d\'application',
  ),
];

MailPreset? presetFor(String email) {
  final d = email.split('@').last.toLowerCase().trim();
  for (final p in mailPresets) {
    if (p.domains.contains(d)) return p;
  }
  return null;
}
