import 'package:enough_mail/enough_mail.dart' hide MailAccount;

import 'mail_models.dart';

/// Gmail en IMAP/SMTP avec un mot de passe d'application. Une connexion courte par action : simple et robuste.
class MailService {
  static const supported = true;
  static const _imapHost = 'imap.gmail.com';
  static const _smtpHost = 'smtp.gmail.com';

  static Future<T> _imap<T>(MailAccount a, Future<T> Function(ImapClient c) run) async {
    final c = ImapClient(defaultResponseTimeout: const Duration(seconds: 30));
    await c.connectToServer(_imapHost, 993, isSecure: true);
    try {
      await c.login(a.email, a.password.replaceAll(' ', ''));
      return await run(c);
    } finally {
      try {
        await c.logout();
      } catch (_) {}
      try {
        await c.disconnect();
      } catch (_) {}
    }
  }

  /// Vérifie l'adresse et le mot de passe (lève une exception sinon).
  static Future<void> check(MailAccount a) => _imap(a, (c) async => c.selectInbox());

  static String _q(String s) => '"${s.replaceAll('\\', '').replaceAll('"', '')}"';

  /// Derniers e-mails de la boîte de réception, ou résultat d'une recherche Gmail (« from:jean », « facture »…).
  static Future<List<MailItem>> inbox(MailAccount a, {int count = 40, String? query}) => _imap(a, (c) async {
        final box = query == null || query.trim().isEmpty
            ? await c.selectInbox()
            : await _selectAllMail(c);
        if (box.messagesExists == 0) return <MailItem>[];
        MessageSequence seq;
        if (query == null || query.trim().isEmpty) {
          final start = (box.messagesExists - count + 1).clamp(1, box.messagesExists);
          seq = MessageSequence.fromRange(start, box.messagesExists);
        } else {
          final r = await c.searchMessages(searchCriteria: 'X-GM-RAW ${_q(query)}');
          final ids = r.matchingSequence?.toList() ?? const <int>[];
          if (ids.isEmpty) return <MailItem>[];
          seq = MessageSequence.fromIds(ids.reversed.take(count).toList());
        }
        final res = await c.fetchMessages(seq, '(UID FLAGS ENVELOPE)');
        final out = <MailItem>[];
        for (final m in res.messages) {
          final e = m.envelope;
          final from = e?.from?.firstOrNull;
          out.add(MailItem(
            uid: m.uid ?? 0,
            fromName: (from?.personalName?.isNotEmpty ?? false) ? from!.personalName! : (from?.email ?? ''),
            fromEmail: from?.email ?? '',
            subject: e?.subject ?? '(sans objet)',
            date: e?.date ?? DateTime.now(),
            seen: m.isSeen,
            messageId: e?.messageId,
            inAll: !(query == null || query.trim().isEmpty),
            to: [for (final t in e?.to ?? const <MailAddress>[]) t.email],
          ));
        }
        out.sort((x, y) => y.date.compareTo(x.date));
        return out;
      });

  /// « Tous les messages » (nom traduit selon la langue du compte : on le repère par son drapeau \\All).
  static String? _allPath;
  static Future<Mailbox> _selectAllMail(ImapClient c) async {
    try {
      _allPath ??= (await c.listMailboxes(recursive: true)).where((b) => b.hasFlag(MailboxFlag.all)).firstOrNull?.path;
      if (_allPath != null) return await c.selectMailboxByPath(_allPath!);
    } catch (_) {}
    return c.selectInbox();
  }

  /// Charge le texte (et la liste des pièces jointes) d'un e-mail.
  static Future<MailItem> open(MailAccount a, MailItem m) => _imap(a, (c) async {
        // les UID diffèrent d'un dossier à l'autre : on ouvre dans le dossier où l'e-mail a été listé
        if (m.inAll) {
          await _selectAllMail(c);
        } else {
          await c.selectInbox();
        }
        final r = await c.uidFetchMessage(m.uid, 'BODY.PEEK[]');
        final mm = r.messages.firstOrNull;
        if (mm == null) return m..body = '';
        var text = mm.decodeTextPlainPart();
        if (text == null || text.trim().isEmpty) {
          final html = mm.decodeTextHtmlPart() ?? '';
          text = html
              .replaceAll(RegExp(r'<(style|script)[^>]*>[\s\S]*?</\1>', caseSensitive: false), '')
              .replaceAll(RegExp(r'<br\s*/?>|</p>|</div>|</tr>', caseSensitive: false), '\n')
              .replaceAll(RegExp(r'<[^>]+>'), '')
              .replaceAll('&nbsp;', ' ')
              .replaceAll('&amp;', '&')
              .replaceAll('&lt;', '<')
              .replaceAll('&gt;', '>')
              .replaceAll('&#39;', "'")
              .replaceAll('&quot;', '"')
              .replaceAll(RegExp(r'\n\s*\n\s*\n+'), '\n\n');
        }
        m.body = text.trim();
        m.attachments = [
          for (final info in mm.findContentInfo(disposition: ContentDisposition.attachment))
            (info.fileName ?? 'pièce jointe', info.size ?? 0),
        ];
        return m;
      });

  static Future<void> send(MailAccount a,
      {required List<String> to,
      required String subject,
      required String body,
      List<MailAttachment> files = const [],
      MailItem? replyTo}) async {
    final b = MessageBuilder()
      ..from = [MailAddress(null, a.email)]
      ..to = [for (final t in to) MailAddress(null, t.trim())]
      ..subject = subject
      ..text = body;
    if (replyTo?.messageId != null) {
      b.setHeader(MailConventions.headerInReplyTo, replyTo!.messageId!);
      b.setHeader(MailConventions.headerReferences, replyTo.messageId!);
    }
    for (final f in files) {
      b.addBinary(f.bytes, MediaType.fromText(f.mime), filename: f.name);
    }
    final msg = b.buildMimeMessage();
    final s = SmtpClient('messagerie.app');
    await s.connectToServer(_smtpHost, 465, isSecure: true);
    try {
      await s.ehlo();
      await s.authenticate(a.email, a.password.replaceAll(' ', ''), AuthMechanism.login);
      await s.sendMessage(msg);
    } finally {
      try {
        await s.quit();
      } catch (_) {}
    }
  }
}
