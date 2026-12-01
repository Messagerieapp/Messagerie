import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../core/app.dart';
import '../common/widgets.dart';
import '../contacts/reach.dart';
import 'mail_service.dart';

MailAccount? _account() {
  final m = store.mailConfig;
  if (m == null) return null;
  return MailAccount('${m['email']}', '${m['password'] ?? ''}');
}

String _date(DateTime d) {
  final l = d.toLocal();
  final now = DateTime.now();
  if (l.year == now.year && l.month == now.month && l.day == now.day) {
    return '${l.hour}h${l.minute.toString().padLeft(2, '0')}';
  }
  const m = ['janv.', 'févr.', 'mars', 'avr.', 'mai', 'juin', 'juil.', 'août', 'sept.', 'oct.', 'nov.', 'déc.'];
  return '${l.day} ${m[l.month - 1]}${l.year == now.year ? '' : ' ${l.year}'}';
}

/// Ouvre les e-mails : la boîte de réception, ou ceux échangés avec une adresse.
void openMail(BuildContext context, {String? withEmail, String? name}) {
  Navigator.of(context).push(MaterialPageRoute(builder: (_) => MailPage(withEmail: withEmail, name: name)));
}

/// E-mail depuis une fiche : dans l'appli si Gmail est relié, sinon l'appli de messagerie du téléphone.
Future<void> writeMail(BuildContext context, String to) async {
  await store.loadMailConfig();
  if (!context.mounted) return;
  if (MailService.supported && store.mailConfig != null) {
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => ComposeMailPage(to: to)));
  } else {
    openUrl(context, Uri.parse('mailto:$to'));
  }
}

class MailPage extends StatefulWidget {
  final String? withEmail;
  final String? name;
  const MailPage({super.key, this.withEmail, this.name});
  @override
  State<MailPage> createState() => _MailPageState();
}

class _MailPageState extends State<MailPage> {
  List<MailItem>? _items;
  String? _error;
  bool _ready = false;
  final _search = TextEditingController();

  @override
  void initState() {
    super.initState();
    store.loadMailConfig().then((_) {
      if (!mounted) return;
      setState(() => _ready = true);
      if (_account() != null) _load();
    });
  }

  String? get _query {
    final parts = <String>[
      if (widget.withEmail != null) '(from:${widget.withEmail} OR to:${widget.withEmail})',
      if (_search.text.trim().isNotEmpty) _search.text.trim(),
    ];
    return parts.isEmpty ? null : parts.join(' ');
  }

  Future<void> _load() async {
    final a = _account();
    if (a == null) return;
    setState(() => _error = null);
    try {
      final items = await MailService.inbox(a, query: _query);
      if (mounted) setState(() => _items = items);
    } catch (e) {
      if (mounted) {
        setState(() => _error = 'Connexion à Gmail impossible. Vérifie ta connexion, ou relie de nouveau ta boîte (Réglages → E-mail).');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final title = widget.name != null ? 'E-mails · ${widget.name}' : 'E-mails';
    Widget body;
    if (!MailService.supported) {
      body = const _Info(
          icon: Icons.desktop_windows_outlined,
          text: 'Les e-mails sont disponibles dans l\'appli Android et l\'appli PC. Un navigateur ne peut pas se connecter directement à Gmail.');
    } else if (!_ready) {
      body = const Center(child: CircularProgressIndicator());
    } else if (_account() == null) {
      body = MailSetup(onDone: () {
        setState(() {});
        _load();
      });
    } else {
      body = RefreshIndicator(
        onRefresh: _load,
        child: ListView(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: TextField(
              controller: _search,
              textInputAction: TextInputAction.search,
              onSubmitted: (_) {
                setState(() => _items = null);
                _load();
              },
              decoration: InputDecoration(
                hintText: 'Rechercher dans Gmail',
                prefixIcon: const Icon(Icons.search),
                isDense: true,
                filled: true,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide.none),
              ),
            ),
          ),
          if (_error != null)
            _Info(icon: Icons.cloud_off, text: _error!)
          else if (_items == null)
            const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator()))
          else if (_items!.isEmpty)
            const _Info(icon: Icons.inbox_outlined, text: 'Aucun e-mail.')
          else
            for (final m in _items!)
              ListTile(
                leading: PlainAvatar(name: m.fromName, radius: 20),
                title: Row(children: [
                  Expanded(
                    child: Text(m.fromName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontWeight: m.seen ? FontWeight.normal : FontWeight.w700)),
                  ),
                  Text(_date(m.date), style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
                ]),
                subtitle: Text(m.subject, maxLines: 1, overflow: TextOverflow.ellipsis),
                onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => MailReadPage(item: m))),
              ),
        ]),
      );
    }
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: body,
      floatingActionButton: MailService.supported && _account() != null
          ? FloatingActionButton.extended(
              onPressed: () =>
                  Navigator.of(context).push(MaterialPageRoute(builder: (_) => ComposeMailPage(to: widget.withEmail))),
              icon: const Icon(Icons.edit_outlined),
              label: const Text('Écrire'),
            )
          : null,
    );
  }
}

class _Info extends StatelessWidget {
  final IconData icon;
  final String text;
  const _Info({required this.icon, required this.text});
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.all(32),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 56, color: Theme.of(context).colorScheme.outline),
          const SizedBox(height: 12),
          Text(text, textAlign: TextAlign.center, style: const TextStyle(fontSize: 15)),
        ]),
      );
}

/// Relier Gmail en 3 étapes, sans quitter l'appli plus que nécessaire.
class MailSetup extends StatefulWidget {
  final VoidCallback onDone;
  const MailSetup({super.key, required this.onDone});
  @override
  State<MailSetup> createState() => _MailSetupState();
}

class _MailSetupState extends State<MailSetup> {
  final _email = TextEditingController();
  final _pw = TextEditingController();
  bool _busy = false;
  String? _error;

  Future<void> _connect() async {
    final email = _email.text.trim();
    final pw = _pw.text.replaceAll(' ', '');
    if (!email.contains('@') || pw.length < 16) {
      setState(() => _error = 'Saisis ton adresse Gmail et le code de 16 lettres.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await MailService.check(MailAccount(email, pw));
      await store.setMailConfig(email, pw);
      widget.onDone();
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Google a refusé. Vérifie l\'adresse et recopie le code (sans les espaces).');
      }
    }
    if (mounted) setState(() => _busy = false);
  }

  Widget _step(int n, String text, [Widget? action]) => Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          CircleAvatar(radius: 13, child: Text('$n', style: const TextStyle(fontSize: 13))),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(text, style: const TextStyle(fontSize: 15, height: 1.35)),
              if (action != null) Padding(padding: const EdgeInsets.only(top: 6), child: action),
            ]),
          ),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    return ListView(padding: const EdgeInsets.all(20), children: [
      const Text('Relier ta boîte Gmail', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
      const SizedBox(height: 6),
      Text('Une seule fois, en 2 minutes. Ton vrai mot de passe Google n\'est jamais demandé.',
          style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
      const SizedBox(height: 20),
      _step(
        1,
        'Ouvre la page Google « Mots de passe des applications ». Si Google le demande, active d\'abord la validation en deux étapes.',
        FilledButton.tonalIcon(
          onPressed: () => openUrl(context, Uri.parse('https://myaccount.google.com/apppasswords')),
          icon: const Icon(Icons.open_in_new, size: 18),
          label: const Text('Ouvrir la page Google'),
        ),
      ),
      _step(2, 'Donne-lui le nom « Messagerie », touche « Créer », puis copie le code de 16 lettres.'),
      _step(3, 'Reviens ici, colle le code et touche « Relier ».'),
      TextField(
        controller: _email,
        keyboardType: TextInputType.emailAddress,
        autofillHints: const [AutofillHints.email],
        decoration: const InputDecoration(labelText: 'Adresse Gmail', border: OutlineInputBorder()),
      ),
      const SizedBox(height: 12),
      TextField(
        controller: _pw,
        decoration: const InputDecoration(labelText: 'Code de 16 lettres', border: OutlineInputBorder()),
      ),
      if (_error != null) ...[
        const SizedBox(height: 10),
        Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
      ],
      const SizedBox(height: 16),
      FilledButton(
        style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50)),
        onPressed: _busy ? null : _connect,
        child: _busy
            ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
            : const Text('Relier'),
      ),
      const SizedBox(height: 12),
      Text('Tu peux couper l\'accès à tout moment sur la même page Google, ou dans Réglages → E-mail.',
          style: TextStyle(fontSize: 13, color: Theme.of(context).colorScheme.onSurfaceVariant)),
    ]);
  }
}

class MailReadPage extends StatefulWidget {
  final MailItem item;
  const MailReadPage({super.key, required this.item});
  @override
  State<MailReadPage> createState() => _MailReadPageState();
}

class _MailReadPageState extends State<MailReadPage> {
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    final a = _account();
    if (a != null && widget.item.body == null) {
      MailService.open(a, widget.item).then((_) {
        if (mounted) setState(() {});
      }, onError: (_) {
        if (mounted) setState(() => _failed = true);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.item;
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return Scaffold(
      appBar: AppBar(actions: [
        IconButton(
          tooltip: 'Ouvrir dans Gmail',
          icon: const Icon(Icons.open_in_new),
          onPressed: () => openUrl(context, Uri.parse('https://mail.google.com/mail/u/0/#search/rfc822msgid:${Uri.encodeComponent(m.messageId ?? '')}')),
        ),
      ]),
      body: ListView(padding: const EdgeInsets.fromLTRB(20, 4, 20, 100), children: [
        SelectableText(m.subject, style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w700)),
        const SizedBox(height: 12),
        Row(children: [
          PlainAvatar(name: m.fromName, radius: 18),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(m.fromName, style: const TextStyle(fontWeight: FontWeight.w600)),
              Text(m.fromEmail, style: TextStyle(fontSize: 12, color: muted)),
            ]),
          ),
          Text(_date(m.date), style: TextStyle(fontSize: 12, color: muted)),
        ]),
        const Divider(height: 28),
        if (_failed)
          const Text('Impossible de charger cet e-mail. Ouvre-le dans Gmail avec le bouton en haut.')
        else if (m.body == null)
          const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()))
        else
          SelectableText(m.body!.isEmpty ? '(message vide)' : m.body!, style: const TextStyle(fontSize: 15.5, height: 1.4)),
        if (m.attachments.isNotEmpty) ...[
          const SizedBox(height: 16),
          for (final (name, _) in m.attachments)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.attach_file),
              title: Text(name),
              subtitle: const Text('À ouvrir dans Gmail'),
            ),
        ],
      ]),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => Navigator.of(context).push(MaterialPageRoute(
            builder: (_) => ComposeMailPage(
                  to: m.fromEmail,
                  subject: m.subject.toLowerCase().startsWith('re:') ? m.subject : 'Re: ${m.subject}',
                  replyTo: m,
                ))),
        icon: const Icon(Icons.reply),
        label: const Text('Répondre'),
      ),
    );
  }
}

class ComposeMailPage extends StatefulWidget {
  final String? to;
  final String? subject;
  final MailItem? replyTo;
  const ComposeMailPage({super.key, this.to, this.subject, this.replyTo});
  @override
  State<ComposeMailPage> createState() => _ComposeMailPageState();
}

class _ComposeMailPageState extends State<ComposeMailPage> {
  late final _to = TextEditingController(text: widget.to ?? '');
  late final _subject = TextEditingController(text: widget.subject ?? '');
  final _body = TextEditingController();
  final List<MailAttachment> _files = [];
  bool _sending = false;

  Future<void> _attach() async {
    try {
      final files = await FilePicker.pickFiles(dialogTitle: 'Joindre un fichier');
      for (final f in files) {
        final bytes = await f.xFile.readAsBytes();
        _files.add(MailAttachment(f.name, bytes, f.xFile.mimeType ?? 'application/octet-stream'));
      }
      setState(() {});
    } catch (_) {
      if (mounted) toast(context, 'Impossible de joindre ce fichier');
    }
  }

  Future<void> _send() async {
    final a = _account();
    final to = _to.text.split(RegExp(r'[,;\s]+')).where((s) => s.contains('@')).toList();
    if (a == null || to.isEmpty) return toast(context, 'Indique au moins une adresse');
    setState(() => _sending = true);
    try {
      var body = _body.text;
      final r = widget.replyTo;
      if (r?.body != null) {
        body += '\n\nLe ${_date(r!.date)}, ${r.fromName} a écrit :\n${r.body!.split('\n').map((l) => '> $l').join('\n')}';
      }
      await MailService.send(a, to: to, subject: _subject.text, body: body, files: _files, replyTo: widget.replyTo);
      if (!mounted) return;
      toast(context, 'E-mail envoyé');
      Navigator.pop(context);
    } catch (_) {
      if (mounted) {
        setState(() => _sending = false);
        toast(context, 'Envoi impossible, réessaie dans un instant');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.replyTo != null ? 'Répondre' : 'Nouvel e-mail'),
        actions: [
          IconButton(tooltip: 'Joindre (Drive, téléphone…)', onPressed: _attach, icon: const Icon(Icons.attach_file)),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: FilledButton(
              onPressed: _sending ? null : _send,
              child: _sending
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Text('Envoyer'),
            ),
          ),
        ],
      ),
      body: ListView(padding: const EdgeInsets.symmetric(horizontal: 16), children: [
        TextField(controller: _to, decoration: const InputDecoration(labelText: 'À'), keyboardType: TextInputType.emailAddress),
        TextField(controller: _subject, decoration: const InputDecoration(labelText: 'Objet')),
        for (final f in _files)
          Chip(
            avatar: const Icon(Icons.insert_drive_file_outlined, size: 18),
            label: Text(f.name),
            onDeleted: () => setState(() => _files.remove(f)),
          ),
        TextField(
          controller: _body,
          autofocus: widget.to != null,
          minLines: 10,
          maxLines: null,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(hintText: 'Ton message', border: InputBorder.none),
        ),
      ]),
    );
  }
}
