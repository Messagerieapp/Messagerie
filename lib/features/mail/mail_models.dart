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
  const MailAccount(this.email, this.password);
}
