import 'dart:typed_data';

/// Un e-mail, tel qu'affiché dans la liste.
class MailItem {
  final int uid;
  final String fromName;
  final String fromEmail;
  final String subject;
  final DateTime date;
  final bool seen;
  final String? messageId;
  final List<String> to;
  final bool inAll; // listé depuis « Tous les messages » (recherche)
  String account = ''; // adresse de la boîte d'où vient l'e-mail
  String? body; // chargé à l'ouverture
  List<(String, int)> attachments = []; // nom, taille
  MailItem({
    required this.uid,
    required this.fromName,
    required this.fromEmail,
    required this.subject,
    required this.date,
    required this.seen,
    this.messageId,
    this.to = const [],
    this.inAll = false,
  });
}

class MailAttachment {
  final String name;
  final Uint8List bytes;
  final String mime;
  MailAttachment(this.name, this.bytes, this.mime);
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

  MailAccount withCredentials(String email, String password) => MailAccount(email, password,
      imapHost: imapHost, imapPort: imapPort, smtpHost: smtpHost, smtpPort: smtpPort, smtpSsl: smtpSsl, label: label);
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
  const MailPreset(this.id, this.label, this.domains, this.imapHost, this.smtpHost,
      {this.imapPort = 993, this.smtpPort = 465, this.smtpSsl = true, this.appPasswordUrl, this.passwordLabel = 'Mot de passe'});

  MailAccount account(String email, String password) => MailAccount(email, password,
      imapHost: imapHost, imapPort: imapPort, smtpHost: smtpHost, smtpPort: smtpPort, smtpSsl: smtpSsl, label: label);
}

const mailPresets = [
  MailPreset('gmail', 'Gmail', ['gmail.com', 'googlemail.com'], 'imap.gmail.com', 'smtp.gmail.com',
      appPasswordUrl: 'https://myaccount.google.com/apppasswords', passwordLabel: 'Code de 16 lettres'),
  MailPreset('laposte', 'La Poste', ['laposte.net'], 'imap.laposte.net', 'smtp.laposte.net'),
  MailPreset('orange', 'Orange', ['orange.fr', 'wanadoo.fr'], 'imap.orange.fr', 'smtp.orange.fr'),
  MailPreset('free', 'Free', ['free.fr'], 'imap.free.fr', 'smtp.free.fr'),
  MailPreset('sfr', 'SFR', ['sfr.fr', 'neuf.fr'], 'imap.sfr.fr', 'smtp.sfr.fr'),
  MailPreset('yahoo', 'Yahoo', ['yahoo.fr', 'yahoo.com'], 'imap.mail.yahoo.com', 'smtp.mail.yahoo.com',
      appPasswordUrl: 'https://login.yahoo.com/account/security', passwordLabel: 'Mot de passe d\'application'),
  MailPreset('icloud', 'iCloud', ['icloud.com', 'me.com', 'mac.com'], 'imap.mail.me.com', 'smtp.mail.me.com',
      smtpPort: 587, smtpSsl: false, appPasswordUrl: 'https://account.apple.com', passwordLabel: 'Mot de passe d\'application'),
];

MailPreset? presetFor(String email) {
  final d = email.split('@').last.toLowerCase().trim();
  for (final p in mailPresets) {
    if (p.domains.contains(d)) return p;
  }
  return null;
}
