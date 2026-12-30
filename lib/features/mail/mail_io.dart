import 'dart:convert';
import 'dart:typed_data';

import 'package:enough_mail/enough_mail.dart' hide MailAccount;

import 'mail_html.dart';
import 'mail_models.dart';
import 'unsubscribe.dart';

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
      return MailAccount(
        email,
        password,
        imapHost: imap.hostname,
        imapPort: imap.port,
        smtpHost: smtp.hostname,
        smtpPort: smtp.port,
        smtpSsl: smtp.socketType == SocketType.ssl,
        label: email.split('@').last,
      );
    } catch (_) {
      return null;
    }
  }

  /// Vérifie l'adresse et le mot de passe (lève une exception sinon).
  static Future<void> check(MailAccount a) => _imap(a, (c) async => c.selectInbox());

  static String _q(String s) => '"${s.replaceAll('\\', '').replaceAll('"', '')}"';

  /// Derniers e-mails de la boîte de réception, ou résultat d'une recherche Gmail (« from:jean », « facture »…).
  static Future<List<MailItem>> inbox(MailAccount a, {int count = 40, String? query}) async =>
      (await list(a, count: count, query: query)).items;

  /// Une page d'e-mails d'un dossier ([folder] : un id de [mailFolders]), du plus récent au plus ancien.
  /// [before] : reprendre sous ce numéro (valeur [MailBatch.next] de la page précédente) pour les plus anciens.
  /// Avec [query] : recherche (dans « Tous les e-mails » depuis Réception, comme Gmail ; sinon dans le dossier).
  static Future<MailBatch> list(MailAccount a, {String folder = 'inbox', int count = 40, String? query, int? before}) => _imap(a, (
    c,
  ) async {
    final q = query?.trim() ?? '';
    final gmail = a.imapHost.contains('gmail');
    var id = folder;
    if (q.isNotEmpty && id == 'inbox') id = 'all';
    var path = await _folderPath(c, a, id);
    var criteria = <String>[];
    if (path == null && id == 'starred') {
      // pas de dossier « Suivis » : les e-mails marqués d'une étoile, dans la boîte de réception
      path = 'INBOX';
      criteria.add('FLAGGED');
    }
    if (path == null && id == 'all') path = 'INBOX';
    if (path == null) throw StateError('dossier $folder absent');
    final box = await c.selectMailboxByPath(path);
    final boxKey = path.toUpperCase() == 'INBOX' ? null : path;
    if (box.messagesExists == 0) return const MailBatch(<MailItem>[], null);
    if (q.isNotEmpty) criteria.add(gmail ? 'X-GM-RAW ${_q(q)}' : _imapSearch(q));
    MessageSequence seq;
    int? next;
    if (criteria.isEmpty) {
      final top = (before ?? box.messagesExists).clamp(0, box.messagesExists);
      if (top < 1) return const MailBatch(<MailItem>[], null);
      final start = (top - count + 1).clamp(1, top);
      seq = MessageSequence.fromRange(start, top);
      next = start > 1 ? start - 1 : null;
    } else {
      final r = await c.searchMessages(searchCriteria: criteria.join(' '));
      final ids = [...?r.matchingSequence?.toList()]..sort();
      final older = before == null ? ids : ids.where((i) => i <= before).toList();
      if (older.isEmpty) return const MailBatch(<MailItem>[], null);
      final page = older.reversed.take(count).toList();
      seq = MessageSequence.fromIds(page);
      next = older.length > page.length ? page.last - 1 : null;
    }
    final res = await c.fetchMessages(seq, gmail ? '(UID FLAGS ENVELOPE X-GM-THRID)' : '(UID FLAGS ENVELOPE)');
    final out = <MailItem>[];
    for (final m in res.messages) {
      final e = m.envelope;
      final from = e?.from?.firstOrNull;
      final to = [...?e?.to, ...?e?.cc];
      out.add(
        MailItem(
            uid: m.uid ?? 0,
            fromName: (from?.personalName?.isNotEmpty ?? false) ? from!.personalName! : (from?.email ?? ''),
            fromEmail: from?.email ?? '',
            subject: (e?.subject ?? '').trim().isEmpty ? '(sans objet)' : e!.subject!,
            date: e?.date ?? DateTime.now(),
            seen: m.isSeen,
            messageId: e?.messageId,
            box: boxKey,
            to: [for (final t in e?.to ?? const <MailAddress>[]) t.email],
            cc: [for (final t in e?.cc ?? const <MailAddress>[]) t.email],
            toLabel: {for (final t in to) (t.personalName?.trim().isNotEmpty ?? false) ? t.personalName!.trim().split(' ').first : t.email}
                .join(', '),
            thread: m.xGmThrid,
          )
          ..account = a.email
          ..folder = id
          ..starred = m.isFlagged,
      );
    }
    out.sort((x, y) => y.date.compareTo(x.date));
    return MailBatch(out, next);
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
      out.add(
        MailItem(
          uid: m.uid ?? 0,
          fromName: (from?.personalName?.isNotEmpty ?? false) ? from!.personalName! : (from?.email ?? ''),
          fromEmail: from?.email ?? '',
          subject: e?.subject ?? '(sans objet)',
          date: e?.date ?? DateTime.now(),
          seen: false,
          messageId: e?.messageId,
        )..account = a.email,
      );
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

  /// Chemins des dossiers de chaque boîte (« [Gmail]/Messages envoyés »…), trouvés une fois puis gardés.
  static final Map<String, List<ServerBox>> _boxes = {};
  static Future<String?> _folderPath(ImapClient c, MailAccount a, String id) async {
    if (id == 'inbox') return 'INBOX';
    try {
      final key = '${a.email}|${a.imapHost}';
      _boxes[key] ??= [
        for (final b in await c.listMailboxes(recursive: true))
          if (!b.hasFlag(MailboxFlag.noSelect) && !b.hasFlag(MailboxFlag.nonExistent))
            (path: b.path, name: b.name, flags: {for (final f in b.flags) f.name.toLowerCase()}),
      ];
      return pickMailFolder(_boxes[key]!, id);
    } catch (_) {
      return null;
    }
  }

  /// Dossiers présents dans cette boîte (ids de [mailFolders]) : on ne montre que ceux-là.
  static Future<Set<String>> folders(MailAccount a) => _imap(a, (c) async {
    final out = <String>{'inbox'};
    for (final f in mailFolders) {
      if (f.id == 'starred' || await _folderPath(c, a, f.id) != null) out.add(f.id);
    }
    return out;
  });

  static Future<void> _select(ImapClient c, MailItem m) async {
    if (m.box == null) {
      await c.selectInbox();
    } else {
      await c.selectMailboxByPath(m.box!);
    }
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
    await _select(c, m);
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
    m.unsubscribe = Unsubscribe.parse(
        mm.decodeHeaderValue('list-unsubscribe') ?? mm.getHeaderValue('list-unsubscribe'), mm.getHeaderValue('list-unsubscribe-post'));
    final all = attachmentsOf(mm, includeLogos: true);
    final rawHtml = mm.decodeTextHtmlPart();
    if (rawHtml != null && rawHtml.trim().isNotEmpty) {
      // images placées dans le texte (logos, photos collées) : affichées dedans, pas en pièce jointe (comme Gmail)
      final used = referencedCids(rawHtml);
      m.html = mailHtmlDocument(
        rawHtml,
        cids: {
          for (final f in all)
            if (f.cid != null && used.contains(f.cid)) f.cid!: 'data:${f.mime};base64,${base64Encode(f.bytes)}',
        },
      );
      m.attachments = [
        for (final f in all)
          if (f.cid == null || !used.contains(f.cid))
            if (!f.logo) f,
      ];
    } else {
      m.attachments = [
        for (final f in all)
          if (!f.logo) f,
      ];
    }
    return m;
  }

  /// Actions sur des e-mails d'une même boîte : « trash » (corbeille), « archive », « read », « unread »,
  /// « star » / « unstar » (suivi), « spam », « inbox » (remettre dans la boîte de réception),
  /// « delete » (supprimer pour de bon : depuis la corbeille, le spam ou un brouillon envoyé).
  static Future<void> act(MailAccount a, List<MailItem> items, String action) => _imap(a, (c) async {
    for (final box in {for (final m in items) m.box}) {
      final uids = [
        for (final m in items)
          if (m.box == box) m.uid,
      ];
      if (uids.isEmpty) continue;
      final first = items.firstWhere((m) => m.box == box);
      await _select(c, first);
      final seq = MessageSequence.fromIds(uids, isUid: true);
      final here = box ?? 'INBOX';
      Future<void> moveTo(String id) async {
        final target = await _folderPath(c, a, id);
        if (target == null) throw UnsupportedError(id);
        if (target == here) return;
        await c.uidMove(seq, targetMailboxPath: target);
      }

      switch (action) {
        case 'read':
          await c.uidMarkSeen(seq);
        case 'unread':
          await c.uidMarkUnseen(seq);
        case 'star':
          await c.uidMarkFlagged(seq);
        case 'unstar':
          await c.uidMarkUnflagged(seq);
        case 'delete':
          await c.uidMarkDeleted(seq);
          await c.uidExpunge(seq);
        case 'trash':
          final trash = await _folderPath(c, a, 'trash');
          if (trash == null || trash == here) {
            await c.uidMarkDeleted(seq);
            await c.uidExpunge(seq);
          } else {
            await c.uidMove(seq, targetMailboxPath: trash);
          }
        case 'spam':
          await moveTo('spam');
        case 'inbox':
          await c.uidMove(seq, targetMailboxPath: 'INBOX');
        case 'archive':
          final all = await _folderPath(c, a, 'all');
          final arch = await _folderPath(c, a, 'archive');
          final target = box == null ? (all ?? arch) : (arch ?? all);
          if (target == null) throw UnsupportedError('archive');
          if (target != here) await c.uidMove(seq, targetMailboxPath: target);
      }
    }
    for (final m in items) {
      if (action == 'read') m.seen = true;
      if (action == 'unread') m.seen = false;
      if (action == 'star') m.starred = true;
      if (action == 'unstar') m.starred = false;
    }
  });

  static Future<void> send(
    MailAccount a, {
    required List<String> to,
    List<String> cc = const [],
    required String subject,
    required String body,
    List<MailAttachment> files = const [],
    MailItem? replyTo,
  }) async {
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
