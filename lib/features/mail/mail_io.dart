import 'dart:convert';
import 'dart:typed_data';

import 'package:enough_mail/enough_mail.dart' hide MailAccount;

import 'mail_html.dart';
import 'mail_models.dart';

/// Gmail en IMAP/SMTP avec un mot de passe d'application. Une connexion courte par action : simple et robuste.
class MailService {
  static const supported = true;

  static Future<T> _imap<T>(MailAccount a, Future<T> Function(ImapClient c) run) async {
    final c = ImapClient(defaultResponseTimeout: const Duration(seconds: 30));
    await c.connectToServer(a.imapHost, a.imapPort, isSecure: true);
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

  /// Fournisseur inconnu : on cherche ses réglages tout seul (autoconfig, DNS).
  static Future<MailAccount?> discover(String email, String password) async {
    try {
      final cfg = await Discover.discover(email);
      final imap = cfg?.preferredIncomingImapServer;
      final smtp = cfg?.preferredOutgoingSmtpServer;
      if (imap == null || smtp == null) return null;
      return MailAccount(email, password,
          imapHost: imap.hostname,
          imapPort: imap.port,
          smtpHost: smtp.hostname,
          smtpPort: smtp.port,
          smtpSsl: smtp.socketType == SocketType.ssl,
          label: email.split('@').last);
    } catch (_) {
      return null;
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
          final gmail = a.imapHost.contains('gmail');
          final r = await c.searchMessages(searchCriteria: gmail ? 'X-GM-RAW ${_q(query)}' : _imapSearch(query));
          final ids = r.matchingSequence?.toList() ?? const <int>[];
          if (ids.isEmpty) return <MailItem>[];
          seq = MessageSequence.fromIds(ids.reversed.take(count).toList());
        }
        final gmail = a.imapHost.contains('gmail');
        final res = await c.fetchMessages(seq, gmail ? '(UID FLAGS ENVELOPE X-GM-THRID)' : '(UID FLAGS ENVELOPE)');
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
            cc: [for (final t in e?.cc ?? const <MailAddress>[]) t.email],
            thread: m.xGmThrid,
          )..account = a.email);
        }
        out.sort((x, y) => y.date.compareTo(x.date));
        return out;
      });

  /// Nouveaux e-mails non lus depuis [lastUid] (boîte de réception). Premier passage ([lastUid] null) :
  /// rien n'est renvoyé, on note seulement où on en est (pas d'avalanche à l'activation).
  static Future<(int, List<MailItem>)> newSince(MailAccount a, int? lastUid) => _imap(a, (c) async {
        final box = await c.selectInbox();
        final top = (box.uidNext ?? 1) - 1;
        if (lastUid == null || top <= lastUid) return (top, <MailItem>[]);
        final res = await c.uidFetchMessages(MessageSequence.fromRange(lastUid + 1, top, isUidSequence: true), '(UID FLAGS ENVELOPE)');
        final out = <MailItem>[];
        for (final m in res.messages) {
          if (m.isSeen || (m.uid ?? 0) <= lastUid) continue;
          final e = m.envelope;
          final from = e?.from?.firstOrNull;
          out.add(MailItem(
            uid: m.uid ?? 0,
            fromName: (from?.personalName?.isNotEmpty ?? false) ? from!.personalName! : (from?.email ?? ''),
            fromEmail: from?.email ?? '',
            subject: e?.subject ?? '(sans objet)',
            date: e?.date ?? DateTime.now(),
            seen: false,
            messageId: e?.messageId,
          )..account = a.email);
        }
        out.sort((x, y) => y.date.compareTo(x.date));
        return (top, out);
      });

  /// Personnes à qui on écrit le plus (derniers e-mails envoyés) : suggestions d'expéditeurs importants.
  static Future<List<(String, String, int)>> frequentRecipients(MailAccount a, {int scan = 150}) => _imap(a, (c) async {
        final boxes = await c.listMailboxes(recursive: true);
        final sent = boxes.where((b) => b.hasFlag(MailboxFlag.sent)).firstOrNull;
        if (sent == null) return <(String, String, int)>[];
        final box = await c.selectMailbox(sent);
        if (box.messagesExists == 0) return <(String, String, int)>[];
        final start = (box.messagesExists - scan + 1).clamp(1, box.messagesExists);
        final res = await c.fetchMessages(MessageSequence.fromRange(start, box.messagesExists), '(ENVELOPE)');
        final count = <String, int>{};
        final names = <String, String>{};
        final me = a.email.toLowerCase();
        for (final m in res.messages) {
          for (final t in [...?m.envelope?.to, ...?m.envelope?.cc]) {
            final e = t.email.toLowerCase();
            if (e.isEmpty || e == me || e.contains('noreply') || e.contains('no-reply')) continue;
            count[e] = (count[e] ?? 0) + 1;
            if ((t.personalName ?? '').isNotEmpty) names[e] = t.personalName!;
          }
        }
        final list = count.entries.where((e) => e.value >= 2).toList()..sort((x, y) => y.value.compareTo(x.value));
        return [for (final e in list.take(12)) (e.key, names[e.key] ?? e.key, e.value)];
      });

  /// « Tous les messages » (nom traduit selon la langue du compte : on le repère par son drapeau \\All).
  static final Map<String, String?> _allPath = {};
  static Future<Mailbox> _selectAllMail(ImapClient c) async {
    try {
      final key = c.serverInfo.host;
      if (!_allPath.containsKey(key)) {
        _allPath[key] = (await c.listMailboxes(recursive: true)).where((b) => b.hasFlag(MailboxFlag.all)).firstOrNull?.path;
      }
      final path = _allPath[key];
      if (path != null) return await c.selectMailboxByPath(path);
    } catch (_) {}
    return c.selectInbox();
  }

  /// Recherche IMAP standard (hors Gmail) : « from:x OR to:x » ou texte libre.
  static String _imapSearch(String q) {
    final m = RegExp(r'\(from:(\S+) OR to:(\S+)\)\s*(.*)').firstMatch(q);
    if (m != null) {
      final rest = m.group(3)!.trim();
      final base = 'OR FROM ${_q(m.group(1)!)} TO ${_q(m.group(2)!)}';
      return rest.isEmpty ? base : '$base TEXT ${_q(rest)}';
    }
    return 'TEXT ${_q(q)}';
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
        return applyContent(m, mm);
      });

  /// Toutes les pièces jointes d'un e-mail, déjà décodées : fichiers « joints », mais aussi images ou
  /// documents nommés placés dans le corps (Apple Mail, Outlook…) et e-mails transférés en pièce jointe.
  /// Les petites images sans nom (logos de signature) sont laissées de côté.
  static List<MailAttachment> attachmentsOf(MimePart root, {bool includeLogos = false}) {
    final out = <MailAttachment>[];
    void walk(MimePart p, {bool top = false}) {
      final children = p.parts;
      final type = p.mediaType;
      if (!top && type.top == MediaToptype.message && type.sub == MediaSubtype.messageRfc822) {
        try {
          final bytes = p.decodeContentBinary();
          if (bytes != null && bytes.isNotEmpty) {
            var name = p.decodeFileName() ?? p.decodeContentMessage()?.decodeSubject() ?? 'e-mail';
            if (!name.toLowerCase().endsWith('.eml')) name = '$name.eml';
            out.add(MailAttachment(name, bytes, 'message/rfc822'));
          }
        } catch (_) {} // un e-mail joint illisible n'empêche pas les autres pièces jointes
        return;
      }
      if (children != null && children.isNotEmpty) {
        for (final c in children) {
          walk(c);
        }
        return;
      }
      if (top) return; // e-mail d'un seul bloc : c'est le texte
      final disposition = p.getHeaderContentDisposition()?.disposition;
      var name = p.decodeFileName()?.trim();
      final isBodyText = type.top == MediaToptype.text && disposition != ContentDisposition.attachment && name == null;
      if (isBodyText || type.top == MediaToptype.multipart) return;
      Uint8List? bytes;
      try {
        bytes = p.decodeContentBinary();
      } catch (_) {}
      if (bytes == null || bytes.isEmpty) return;
      final cid = p.getHeaderValue('content-id')?.trim().replaceAll(RegExp(r'^<|>$'), '').toLowerCase();
      var logo = false;
      if (name == null || name.isEmpty) {
        // sans nom : on garde seulement ce qui est vraiment joint, ou une vraie photo (pas un logo)
        logo = disposition != ContentDisposition.attachment && !(type.top == MediaToptype.image && bytes.length > 30 * 1024);
        if (logo && !(includeLogos && cid != null && type.top == MediaToptype.image)) return;
        name = 'piece-jointe-${out.length + 1}';
      }
      out.add(MailAttachment(name, bytes, type.text, cid: (cid == null || cid.isEmpty) ? null : cid, logo: logo));
    }

    try {
      walk(root, top: true);
    } catch (_) {}
    return out;
  }

  /// Remplit un e-mail à partir de son contenu complet : texte, mise en page d'origine, pièces jointes.
  static MailItem applyContent(MailItem m, MimeMessage mm) {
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
    final all = attachmentsOf(mm, includeLogos: true);
    final rawHtml = mm.decodeTextHtmlPart();
    if (rawHtml != null && rawHtml.trim().isNotEmpty) {
      // images placées dans le texte (logos, photos collées) : affichées dedans, pas en pièce jointe (comme Gmail)
      final used = referencedCids(rawHtml);
      m.html = mailHtmlDocument(rawHtml, cids: {
        for (final f in all)
          if (f.cid != null && used.contains(f.cid)) f.cid!: 'data:${f.mime};base64,${base64Encode(f.bytes)}',
      });
      m.attachments = [for (final f in all) if (f.cid == null || !used.contains(f.cid)) if (!f.logo) f];
    } else {
      m.attachments = [for (final f in all) if (!f.logo) f];
    }
    return m;
  }

  /// Actions sur des e-mails d'une même boîte : « trash » (corbeille), « archive », « read », « unread ».
  static Future<void> act(MailAccount a, List<MailItem> items, String action) => _imap(a, (c) async {
        for (final inAll in {for (final m in items) m.inAll}) {
          final uids = [for (final m in items) if (m.inAll == inAll) m.uid];
          if (uids.isEmpty) continue;
          if (inAll) {
            await _selectAllMail(c);
          } else {
            await c.selectInbox();
          }
          final seq = MessageSequence.fromIds(uids, isUid: true);
          switch (action) {
            case 'read':
              await c.uidMarkSeen(seq);
            case 'unread':
              await c.uidMarkUnseen(seq);
            case 'trash':
            case 'archive':
              final boxes = await c.listMailboxes(recursive: true);
              final target = boxes
                  .where((b) => action == 'trash' ? b.isTrash : (b.hasFlag(MailboxFlag.archive) || b.hasFlag(MailboxFlag.all)))
                  .firstOrNull;
              if (target != null && !(action == 'archive' && inAll)) {
                await c.uidMove(seq, targetMailbox: target);
              } else if (action == 'trash') {
                await c.uidMarkDeleted(seq);
                await c.uidExpunge(seq);
              } else if (target == null) {
                throw UnsupportedError('archive');
              }
          }
        }
        for (final m in items) {
          if (action == 'read') m.seen = true;
          if (action == 'unread') m.seen = false;
        }
      });

  static Future<void> send(MailAccount a,
      {required List<String> to,
      List<String> cc = const [],
      required String subject,
      required String body,
      List<MailAttachment> files = const [],
      MailItem? replyTo}) async {
    final b = MessageBuilder()
      ..from = [MailAddress(null, a.email)]
      ..to = [for (final t in to) MailAddress(null, t.trim())]
      ..cc = cc.isEmpty ? null : [for (final t in cc) MailAddress(null, t.trim())]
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
    await s.connectToServer(a.smtpHost, a.smtpPort, isSecure: a.smtpSsl);
    try {
      await s.ehlo();
      if (!a.smtpSsl) {
        await s.startTls();
      }
      await s.authenticate(a.email, a.password.replaceAll(' ', ''), AuthMechanism.login);
      await s.sendMessage(msg);
    } finally {
      try {
        await s.quit();
      } catch (_) {}
    }
  }
}
