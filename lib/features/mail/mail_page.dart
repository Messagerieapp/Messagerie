import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../core/app.dart';
import '../common/widgets.dart';
import '../contacts/reach.dart';
import '../media/open_file.dart';
import '../media/save.dart';
import 'mail_html_view.dart';
import 'mail_notify.dart';
import 'mail_service.dart';

/// Recherche dans toutes les boîtes reliées (pour la recherche unique de l'accueil).
Future<List<MailItem>> searchAllMail(String query, {int perBox = 15}) async {
  if (!MailService.supported) return const [];
  final results = await Future.wait(_accounts().map((a) async {
    try {
      return await MailService.inbox(a, query: query, count: perBox);
    } catch (_) {
      return <MailItem>[];
    }
  }));
  return [for (final r in results) ...r]..sort((x, y) => y.date.compareTo(x.date));
}

List<MailAccount> _accounts() => [for (final m in store.mailAccounts) MailAccount.fromJson(m)];

MailAccount? _account([String? email]) {
  final all = _accounts();
  if (all.isEmpty) return null;
  return all.where((a) => a.email == email).firstOrNull ?? all.first;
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
  final PreferredSizeWidget? selector; // accueil : sélecteur Messages / E-mails sous le titre
  final Widget? leading;
  final List<Widget> extraActions;
  final TextEditingController? searchController; // recherche partagée avec l'onglet Messages
  final FocusNode? searchFocus;
  /// Onglet de l'accueil réglé sur une seule boîte (adresse), et son nom.
  final String? onlyAccount;
  final String? tabTitle;
  const MailPage(
      {super.key,
      this.onlyAccount,
      this.tabTitle,
      this.withEmail,
      this.name,
      this.selector,
      this.leading,
      this.extraActions = const [],
      this.searchController,
      this.searchFocus});
  @override
  State<MailPage> createState() => _MailPageState();
}

class _MailPageState extends State<MailPage> {
  List<MailItem>? _items;
  String? _error;
  /// conversations choisies (appui long) : supprimer, archiver, lu / non lu en une fois
  final Set<String> _picked = {};

  Widget _threadTile(MailThread t, ColorScheme scheme) {
    final m = t.latest;
    final n = t.items.length;
    final names = <String>[];
    for (final x in t.items.reversed) {
      final who = _accounts().any((a) => a.email == x.fromEmail) ? 'Moi' : x.fromName.split(' ').first;
      if (!names.contains(who)) names.add(who);
    }
    final picked = _picked.contains(t.key);
    return ListTile(
      selected: picked,
      leading: _picked.isNotEmpty
          ? SizedBox(width: 40, child: Checkbox(value: picked, onChanged: (_) => _togglePick(t)))
          : PlainAvatar(name: m.fromName, radius: 20),
      title: Row(children: [
        Expanded(
          child: Text(n > 1 && names.length > 1 ? names.join(', ') : m.fromName,
              maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: t.unread ? FontWeight.w700 : FontWeight.normal)),
        ),
        if (n > 1)
          Padding(
            padding: const EdgeInsets.only(left: 6, right: 8),
            child: Text('$n', style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant, fontWeight: FontWeight.w600)),
          ),
        Text(_date(m.date), style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
      ]),
      subtitle: Text(_accounts().length > 1 ? '${m.subject} · ${_account(m.account)?.label ?? ''}' : m.subject,
          maxLines: 1, overflow: TextOverflow.ellipsis),
      onLongPress: () => _togglePick(t),
      onTap: () {
        if (_picked.isNotEmpty) return _togglePick(t);
        Navigator.of(context)
            .push(MaterialPageRoute(
                builder: (_) => n == 1 ? MailReadPage(item: m) : MailThreadPage(thread: t)))
            .then((_) {
          if (mounted) setState(() {});
        });
      },
    );
  }

  void _togglePick(MailThread t) => setState(() => _picked.contains(t.key) ? _picked.remove(t.key) : _picked.add(t.key));

  Future<void> _actOnPicked(String action) async {
    final threads = groupMailThreads(_items ?? const []).where((t) => _picked.contains(t.key)).toList();
    final mails = [for (final t in threads) ...t.items];
    setState(_picked.clear);
    final ok = await mailAct(context, mails, action);
    if (ok && (action == 'trash' || action == 'archive') && mounted) {
      if (mounted) setState(() => _items?.removeWhere(mails.contains));
    } else if (mounted) {
      if (mounted) setState(() {});
    }
  }
  bool _ready = false;
  late final TextEditingController _search = widget.searchController ?? TextEditingController();
  Timer? _debounce;

  @override
  void dispose() {
    _debounce?.cancel();
    if (widget.searchController == null) _search.dispose();
    super.dispose();
  }

  void _typed(String _) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 600), () {
      if (!mounted) return;
      setState(() => _items = null);
      _load();
    });
  }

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
    var all = _accounts();
    // onglet réglé sur une boîte : seulement elle (boîte retirée depuis = toutes, plutôt qu'un onglet vide)
    final only = all.where((a) => a.email == widget.onlyAccount).toList();
    if (only.isNotEmpty) all = only;
    if (all.isEmpty) return;
    setState(() => _error = null);
    final failed = <String>[];
    final results = await Future.wait(all.map((a) async {
      try {
        return await MailService.inbox(a, query: _query);
      } catch (_) {
        failed.add(a.label);
        return <MailItem>[];
      }
    }));
    if (!mounted) return;
    final items = [for (final r in results) ...r]..sort((x, y) => y.date.compareTo(x.date));
    if (mounted) setState(() {
      _items = items;
      // « tout marche sauf X » : on affiche ce qui a répondu, et on dit ce qui manque
      _error = failed.isEmpty
          ? null
          : failed.length == all.length
              ? 'Connexion impossible. Vérifie ta connexion, ou relie de nouveau ta boîte (Réglages → E-mail).'
              : 'Boîte ${failed.join(', ')} injoignable pour l\'instant.';
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final title = widget.name != null ? 'E-mails · ${widget.name}' : (widget.tabTitle ?? 'E-mails');
    Widget body;
    if (!MailService.supported) {
      body = const _Info(
          icon: Icons.desktop_windows_outlined,
          text: 'Les e-mails sont disponibles dans l\'appli Android et l\'appli PC. Un navigateur ne peut pas se connecter directement à Gmail.');
    } else if (!_ready) {
      body = const Center(child: CircularProgressIndicator());
    } else if (_account() == null) {
      body = MailSetup(onDone: () {
        if (mounted) setState(() {});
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
              focusNode: widget.searchFocus,
              onChanged: _typed,
              textInputAction: TextInputAction.search,
              onSubmitted: (_) {
                if (mounted) setState(() => _items = null);
                _load();
              },
              decoration: InputDecoration(
                hintText: 'Rechercher dans mes e-mails',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: clearSearch(_search, onCleared: () => _typed('')),
                isDense: true,
                filled: true,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide.none),
              ),
            ),
          ),
          if (_error != null && (_items?.isEmpty ?? true))
            _Info(icon: Icons.cloud_off, text: _error!)
          else if (_items == null)
            const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator()))
          else if (_items!.isEmpty)
            const _Info(icon: Icons.inbox_outlined, text: 'Aucun e-mail.')
          else ...[
            if (_error != null)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                child: Text(_error!, style: TextStyle(color: scheme.error, fontSize: 13)),
              ),
            for (final t in groupMailThreads(_items!)) _threadTile(t, scheme),
          ],
        ]),
      );
    }
    if (_picked.isNotEmpty) {
      final allRead = groupMailThreads(_items ?? const []).where((t) => _picked.contains(t.key)).every((t) => !t.unread);
      return Scaffold(
        appBar: AppBar(
          leading: IconButton(icon: const Icon(Icons.close), onPressed: () => setState(_picked.clear)),
          title: Text('${_picked.length}'),
          actions: [
            IconButton(
                tooltip: allRead ? 'Marquer non lu' : 'Marquer lu',
                icon: Icon(allRead ? Icons.mark_email_unread_outlined : Icons.mark_email_read_outlined),
                onPressed: () => _actOnPicked(allRead ? 'unread' : 'read')),
            IconButton(tooltip: 'Archiver', icon: const Icon(Icons.archive_outlined), onPressed: () => _actOnPicked('archive')),
            IconButton(tooltip: 'Supprimer', icon: const Icon(Icons.delete_outline), onPressed: () => _actOnPicked('trash')),
          ],
        ),
        body: body,
      );
    }
    return Scaffold(
      appBar: AppBar(leading: widget.leading, title: Text(title), bottom: widget.selector, actions: [
        ...widget.extraActions,
        if (MailService.supported && _account() != null)
          IconButton(
            tooltip: 'Mes boîtes mail',
            icon: const Icon(Icons.manage_accounts_outlined),
            onPressed: () => Navigator.of(context)
                .push(MaterialPageRoute(builder: (_) => const MailAccountsPage()))
                .then((_) {
              if (mounted) {
                if (mounted) setState(() => _items = null);
                _load();
              }
            }),
          ),
      ]),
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

/// Relier une boîte mail : Gmail, La Poste, Orange, Free, SFR, Yahoo, iCloud… ou n'importe quelle autre.
class MailSetup extends StatefulWidget {
  final VoidCallback onDone;
  const MailSetup({super.key, required this.onDone});
  @override
  State<MailSetup> createState() => _MailSetupState();
}

class _MailSetupState extends State<MailSetup> {
  final _email = TextEditingController();
  final _pw = TextEditingController();
  String _provider = 'gmail';
  bool _busy = false;
  String? _error;

  MailPreset? get _preset => mailPresets.where((p) => p.id == _provider).firstOrNull;

  @override
  void initState() {
    super.initState();
    _email.addListener(() {
      final p = presetFor(_email.text);
      if (p != null && p.id != _provider) setState(() => _provider = p.id);
    });
  }

  Future<void> _connect() async {
    final email = _email.text.trim();
    final pw = _provider == 'gmail' ? _pw.text.replaceAll(' ', '') : _pw.text;
    if (!email.contains('@') || pw.isEmpty) {
      setState(() => _error = 'Saisis ton adresse et ton mot de passe.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final preset = presetFor(email) ?? _preset;
      final a = preset != null && _provider != 'other' ? preset.account(email, pw) : await MailService.discover(email, pw);
      if (a == null) throw Exception('réglages introuvables');
      await MailService.check(a);
      final list = store.mailAccounts.where((m) => m['email'] != email).toList()..add(a.toJson());
      await store.setMailAccounts(list);
      widget.onDone();
    } catch (_) {
      if (mounted) {
        if (mounted) setState(() => _error = _preset?.appPasswordUrl != null
            ? 'Connexion refusée. Vérifie l\'adresse et recopie le code d\'application.'
            : 'Connexion refusée. Vérifie l\'adresse et le mot de passe.');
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
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    final p = _preset;
    final outlook = _provider == 'outlook';
    return ListView(padding: const EdgeInsets.all(20), children: [
      const Text('Relier une boîte mail', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
      const SizedBox(height: 12),
      Wrap(spacing: 6, runSpacing: 6, children: [
        for (final x in mailPresets)
          ChoiceChip(label: Text(x.label), selected: _provider == x.id, onSelected: (_) => setState(() => _provider = x.id)),
        ChoiceChip(label: const Text('Outlook / Hotmail'), selected: outlook, onSelected: (_) => setState(() => _provider = 'outlook')),
        ChoiceChip(label: const Text('Autre'), selected: _provider == 'other', onSelected: (_) => setState(() => _provider = 'other')),
      ]),
      const SizedBox(height: 18),
      if (outlook) ...[
        const Text(
            'Microsoft n\'autorise plus les applis comme Messagerie à lire Outlook avec un simple mot de passe. '
            'Le plus simple : faire suivre tes e-mails Outlook vers ta boîte Gmail. Ils arrivent alors ici, avec les autres.',
            style: TextStyle(fontSize: 15, height: 1.35)),
        const SizedBox(height: 14),
        _step(1, 'Ouvre les réglages de transfert d\'Outlook (connecte-toi si besoin).',
            FilledButton.tonalIcon(
              onPressed: () => openUrl(context, Uri.parse('https://outlook.live.com/mail/0/options/mail/forwarding')),
              icon: const Icon(Icons.open_in_new, size: 18),
              label: const Text('Ouvrir Outlook'),
            )),
        _step(2, 'Active « Activer le transfert », écris ton adresse Gmail, coche « Conserver une copie », puis Enregistrer.'),
      ] else ...[
        if (p?.appPasswordUrl != null) ...[
          _step(
            1,
            p!.id == 'gmail'
                ? 'Ouvre la page Google « Mots de passe des applications » (active la validation en deux étapes si Google le demande).'
                : 'Ouvre la page sécurité de ${p.label} et crée un « mot de passe d\'application ».',
            FilledButton.tonalIcon(
              onPressed: () => openUrl(context, Uri.parse(p.appPasswordUrl!)),
              icon: const Icon(Icons.open_in_new, size: 18),
              label: Text('Ouvrir la page ${p.label}'),
            ),
          ),
          _step(2, 'Nomme-le « Messagerie », copie le code, puis reviens ici et colle-le.'),
        ] else
          Text(
              _provider == 'other'
                  ? 'Ton adresse et ton mot de passe : l\'appli trouve les réglages toute seule.'
                  : 'Ton adresse ${p?.label ?? ''} et ton mot de passe habituel, c\'est tout.',
              style: TextStyle(color: muted)),
        const SizedBox(height: 12),
        TextField(
          controller: _email,
          keyboardType: TextInputType.emailAddress,
          autofillHints: const [AutofillHints.email],
          decoration: const InputDecoration(labelText: 'Adresse e-mail', border: OutlineInputBorder()),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _pw,
          obscureText: p?.appPasswordUrl == null,
          decoration: InputDecoration(labelText: p?.passwordLabel ?? 'Mot de passe', border: const OutlineInputBorder()),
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
        Text('Tu peux délier une boîte à tout moment dans Réglages → E-mail.', style: TextStyle(fontSize: 13, color: muted)),
      ],
    ]);
  }
}

/// Mes boîtes mail : la liste, en ajouter une, en délier une.
class MailAccountsPage extends StatefulWidget {
  final bool embedded; // sans barre de titre (onglet E-mails de Mes réseaux)
  const MailAccountsPage({super.key, this.embedded = false});
  @override
  State<MailAccountsPage> createState() => _MailAccountsPageState();
}

class _MailAccountsPageState extends State<MailAccountsPage> {
  bool _adding = false;

  @override
  void initState() {
    super.initState();
    store.loadMailConfig().then((_) {
      if (mounted) setState(() => _adding = store.mailAccounts.isEmpty);
    });
  }

  @override
  Widget build(BuildContext context) {
    final accounts = _accounts();
    final Widget body = !MailService.supported
          ? const _Info(
              icon: Icons.desktop_windows_outlined,
              text: 'Les e-mails se relient depuis l\'appli Android ou PC.')
          : _adding
              ? MailSetup(onDone: () => setState(() => _adding = false))
              : ListView(children: [
                  for (final a in accounts)
                    ListTile(
                      leading: const Icon(Icons.mail_outline),
                      title: Text(a.email),
                      subtitle: Text(a.label),
                      trailing: TextButton(
                        onPressed: () async {
                          final ok = await confirm(context, 'Délier ${a.email} ?',
                              'Ses e-mails ne s\'afficheront plus dans Messagerie. Rien n\'est supprimé de ta boîte.',
                              ok: 'Délier', danger: true);
                          if (!ok) return;
                          await store.setMailAccounts(store.mailAccounts.where((m) => m['email'] != a.email).toList());
                          if (mounted) setState(() {});
                        },
                        child: const Text('Délier'),
                      ),
                    ),
                  ListTile(
                    leading: const Icon(Icons.add_circle_outline),
                    title: const Text('Ajouter une boîte mail'),
                    onTap: () => setState(() => _adding = true),
                  ),
                ]);
    if (widget.embedded) return body;
    return Scaffold(appBar: AppBar(title: const Text('Mes boîtes mail')), body: body);
  }
}

/// Supprimer (corbeille), archiver, lu / non lu : chaque e-mail dans sa propre boîte.
Future<bool> mailAct(BuildContext context, List<MailItem> mails, String action) async {
  final byAccount = <String, List<MailItem>>{};
  for (final m in mails) {
    byAccount.putIfAbsent(m.account, () => []).add(m);
  }
  try {
    for (final e in byAccount.entries) {
      final a = _account(e.key);
      if (a != null) await MailService.act(a, e.value, action);
    }
    if (context.mounted) {
      final n = mails.length;
      final what = n > 1 ? '$n e-mails' : 'E-mail';
      switch (action) {
        case 'trash':
          toast(context, '$what dans la corbeille');
        case 'archive':
          toast(context, '$what archivé${n > 1 ? 's' : ''}');
      }
    }
    return true;
  } catch (_) {
    if (context.mounted) {
      toast(context, action == 'archive' ? 'Cette boîte ne permet pas d\'archiver' : 'Action impossible pour l\'instant, réessaie');
    }
    return false;
  }
}

String _quote(MailItem r) =>
    '\n\nLe ${_date(r.date)}, ${r.fromName} a écrit :\n${(r.body ?? '').split('\n').map((l) => '> $l').join('\n')}';

/// Répondre, répondre à tous, transférer : la page d'écriture pré-remplie, envoi depuis la bonne boîte.
void composeFrom(BuildContext context, MailItem m, String kind) {
  final mine = {for (final a in _accounts()) a.email.toLowerCase()};
  final subject = m.subject;
  String pre(String p) => subject.toLowerCase().startsWith('${p.toLowerCase()}:') ? subject : '$p: $subject';
  Widget page;
  if (kind == 'forward') {
    final header = '\n\n---------- E-mail transféré ----------\nDe : ${m.fromName} <${m.fromEmail}>\n'
        'Date : ${_date(m.date)}\nObjet : ${m.subject}\n\n${m.body ?? ''}';
    // un transfert garde les pièces jointes (comme Gmail) ; on peut en retirer avant l'envoi
    page = ComposeMailPage(subject: pre('TR'), body: header, from: m.account, title: 'Transférer', files: m.attachments);
  } else {
    final cc = kind == 'all'
        ? {...m.to, ...m.cc}.where((e) => !mine.contains(e.toLowerCase()) && e.toLowerCase() != m.fromEmail.toLowerCase()).toList()
        : const <String>[];
    page = ComposeMailPage(to: m.fromEmail, cc: cc, subject: pre('Re'), replyTo: m, title: kind == 'all' ? 'Répondre à tous' : null);
  }
  Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
}

/// Une conversation de plusieurs e-mails, du plus ancien au plus récent.
class MailThreadPage extends StatefulWidget {
  final MailThread thread;
  const MailThreadPage({super.key, required this.thread});
  @override
  State<MailThreadPage> createState() => _MailThreadPageState();
}

class _MailThreadPageState extends State<MailThreadPage> {
  @override
  Widget build(BuildContext context) {
    final t = widget.thread;
    final scheme = Theme.of(context).colorScheme;
    final list = t.items.reversed.toList();
    return Scaffold(
      appBar: AppBar(
        title: Text(t.latest.subject, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            tooltip: t.unread ? 'Marquer lu' : 'Marquer non lu',
            icon: Icon(t.unread ? Icons.mark_email_read_outlined : Icons.mark_email_unread_outlined),
            onPressed: () async {
              await mailAct(context, t.items, t.unread ? 'read' : 'unread');
              if (mounted) setState(() {});
            },
          ),
          IconButton(
            tooltip: 'Archiver la conversation',
            icon: const Icon(Icons.archive_outlined),
            onPressed: () async {
              if (await mailAct(context, t.items, 'archive') && context.mounted) Navigator.pop(context);
            },
          ),
          IconButton(
            tooltip: 'Supprimer la conversation',
            icon: const Icon(Icons.delete_outline),
            onPressed: () async {
              if (await mailAct(context, t.items, 'trash') && context.mounted) Navigator.pop(context);
            },
          ),
        ],
      ),
      body: ListView(children: [
        for (final m in list)
          ListTile(
            leading: PlainAvatar(name: m.fromName, radius: 18),
            title: Row(children: [
              Expanded(
                child: Text(m.fromName,
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: m.seen ? FontWeight.normal : FontWeight.w700)),
              ),
              Text(_date(m.date), style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
            ]),
            subtitle: Text(m.subject, maxLines: 1, overflow: TextOverflow.ellipsis),
            onTap: () => Navigator.of(context)
                .push(MaterialPageRoute(builder: (_) => MailReadPage(item: m)))
                .then((_) => mounted ? setState(() {}) : null),
          ),
      ]),
    );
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
  bool _plain = false; // texte simple demandé, ou mise en page impossible à afficher

  @override
  void initState() {
    super.initState();
    final a = _account(widget.item.account);
    if (a != null && !widget.item.seen) {
      // ouvert = lu (comme dans Gmail)
      MailService.act(a, [widget.item], 'read').catchError((_) {});
    }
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
          tooltip: 'Supprimer',
          icon: const Icon(Icons.delete_outline),
          onPressed: () async {
            if (await mailAct(context, [m], 'trash') && context.mounted) Navigator.pop(context);
          },
        ),
        IconButton(
          tooltip: 'Archiver',
          icon: const Icon(Icons.archive_outlined),
          onPressed: () async {
            if (await mailAct(context, [m], 'archive') && context.mounted) Navigator.pop(context);
          },
        ),
        PopupMenuButton<String>(
          onSelected: (v) async {
            if (v == 'unread') {
              if (await mailAct(context, [m], 'unread') && context.mounted) Navigator.pop(context);
            } else if (v == 'plain') {
              setState(() => _plain = !_plain);
            } else if (v == 'important') {
              final on = !store.settings.isImportantSender(m.fromEmail);
              await setImportantSender(m.fromEmail, on);
              if (context.mounted) {
                toast(context, on ? '⭐ ${m.fromName} : expéditeur important' : '${m.fromName} retiré des importants');
                setState(() {});
              }
            } else {
              composeFrom(context, m, v);
            }
          },
          itemBuilder: (_) => [
            PopupMenuItem(
                value: 'important',
                child: ListTile(
                    leading: Icon(store.settings.isImportantSender(m.fromEmail) ? Icons.star_rounded : Icons.star_border_rounded),
                    title: Text(store.settings.isImportantSender(m.fromEmail) ? 'Retirer des importants' : 'Expéditeur important'))),
            const PopupMenuItem(value: 'all', child: ListTile(leading: Icon(Icons.reply_all), title: Text('Répondre à tous'))),
            const PopupMenuItem(value: 'forward', child: ListTile(leading: Icon(Icons.forward_outlined), title: Text('Transférer'))),
            const PopupMenuItem(value: 'unread', child: ListTile(leading: Icon(Icons.mark_email_unread_outlined), title: Text('Marquer non lu'))),
            if (m.html != null && mailHtmlSupported)
              PopupMenuItem(
                  value: 'plain',
                  child: ListTile(
                      leading: Icon(_plain ? Icons.web_outlined : Icons.notes_rounded),
                      title: Text(_plain ? 'Mise en page d\'origine' : 'Texte simple'))),
          ],
        ),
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
        else if (m.html != null && mailHtmlSupported && !_plain)
          MailHtmlView(
            key: ValueKey('${m.account}|${m.uid}'),
            html: m.html!,
            onMailto: (to) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ComposeMailPage(to: to, from: m.account))),
            onFailed: () {
              if (mounted && !_plain) setState(() => _plain = true);
            },
          )
        else
          SelectableText(m.body!.isEmpty ? '(message vide)' : m.body!, style: const TextStyle(fontSize: 15.5, height: 1.4)),
        if (m.attachments.isNotEmpty) ...[
          const SizedBox(height: 20),
          Row(children: [
            Icon(Icons.attach_file, size: 18, color: muted),
            const SizedBox(width: 6),
            Expanded(
              child: Text(m.attachments.length > 1 ? '${m.attachments.length} pièces jointes' : '1 pièce jointe',
                  style: TextStyle(fontWeight: FontWeight.w600, color: muted)),
            ),
            if (m.attachments.length > 1 && !kIsWeb)
              TextButton.icon(
                onPressed: () => saveAllBytes(context, [for (final f in m.attachments) (f.name, f.bytes)]),
                icon: const Icon(Icons.download_rounded, size: 18),
                label: const Text('Tout enregistrer'),
              ),
          ]),
          const SizedBox(height: 6),
          for (final f in m.attachments) _AttachmentTile(file: f),
        ],
      ]),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => composeFrom(context, m, 'reply'),
        icon: const Icon(Icons.reply),
        label: const Text('Répondre'),
      ),
    );
  }
}

/// Une pièce jointe reçue : aperçu (photo) ou icône du type, nom, taille. Toucher = l'ouvrir
/// (PDF, photo, texte lus dans l'appli ; le reste avec l'appli de ton choix), ⋮ = enregistrer, partager.
class _AttachmentTile extends StatelessWidget {
  final MailAttachment file;
  const _AttachmentTile({required this.file});

  IconData get _icon {
    final mime = mimeForName(file.name, file.mime);
    if (mime == 'application/pdf') return Icons.picture_as_pdf_outlined;
    if (mime.startsWith('image/')) return Icons.image_outlined;
    if (mime.startsWith('video/')) return Icons.movie_outlined;
    if (mime.startsWith('audio/')) return Icons.audiotrack_outlined;
    if (mime.contains('sheet') || mime.contains('excel') || mime == 'text/csv') return Icons.table_chart_outlined;
    if (mime.contains('presentation') || mime.contains('powerpoint')) return Icons.slideshow_outlined;
    if (mime.contains('zip') || mime.contains('rar') || mime.contains('7z') || mime.contains('tar')) return Icons.folder_zip_outlined;
    if (mime == 'message/rfc822') return Icons.mail_outline;
    if (mime == 'text/calendar') return Icons.event_outlined;
    return Icons.description_outlined;
  }

  static String _size(int b) =>
      b >= 1000 * 1000 ? '${(b / 1000 / 1000).toStringAsFixed(1).replaceAll('.', ',')} Mo' : '${(b / 1000).ceil()} Ko';

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final mime = mimeForName(file.name, file.mime);
    final preview = openKind(file.name, mime) == 'image';
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      elevation: 0,
      color: scheme.surfaceContainerHighest.withValues(alpha: 0.6),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        onTap: () => openBytes(context, file.bytes, file.name, mime),
        leading: SizedBox(
          width: 44,
          height: 44,
          child: preview
              ? ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Image.memory(file.bytes,
                      fit: BoxFit.cover, cacheWidth: 132, errorBuilder: (_, _, _) => Icon(_icon, color: scheme.primary)),
                )
              : Icon(_icon, color: scheme.primary, size: 30),
        ),
        title: Text(file.name, maxLines: 2, overflow: TextOverflow.ellipsis),
        subtitle: Text(_size(file.size)),
        trailing: IconButton(
          tooltip: 'Enregistrer, partager…',
          icon: const Icon(Icons.more_vert),
          onPressed: () => openElsewhere(context, '', file.name, mime, bytes: file.bytes),
        ),
      ),
    );
  }
}

class ComposeMailPage extends StatefulWidget {
  final String? to;
  final List<String> cc;
  final String? subject;
  final String? body;
  final String? from;
  final String? title;
  final MailItem? replyTo;
  final List<MailAttachment> files; // déjà jointes (transfert : celles de l'e-mail d'origine)
  const ComposeMailPage(
      {super.key, this.to, this.cc = const [], this.subject, this.body, this.from, this.title, this.replyTo, this.files = const []});
  @override
  State<ComposeMailPage> createState() => _ComposeMailPageState();
}

class _ComposeMailPageState extends State<ComposeMailPage> {
  late final _to = TextEditingController(text: widget.to ?? '');
  late final _subject = TextEditingController(text: widget.subject ?? '');
  late final _cc = TextEditingController(text: widget.cc.join(', '));
  late final _body = TextEditingController(text: widget.body ?? '');
  late final List<MailAttachment> _files = [...widget.files];
  bool _sending = false;
  late String? _from = _account(widget.from ?? widget.replyTo?.account)?.email;

  Future<void> _attach() async {
    try {
      final files = await FilePicker.pickFiles(dialogTitle: 'Joindre un fichier');
      for (final f in files) {
        final bytes = await f.xFile.readAsBytes();
        _files.add(MailAttachment(f.name, bytes, f.xFile.mimeType ?? 'application/octet-stream'));
      }
      if (mounted) setState(() {});
    } catch (_) {
      if (mounted) toast(context, 'Impossible de joindre ce fichier');
    }
  }

  Future<void> _send() async {
    final a = _account(_from);
    final to = _to.text.split(RegExp(r'[,;\s]+')).where((s) => s.contains('@')).toList();
    if (a == null || to.isEmpty) return toast(context, 'Indique au moins une adresse');
    setState(() => _sending = true);
    try {
      var body = _body.text;
      final r = widget.replyTo;
      if (r?.body != null) body += _quote(r!);
      final cc = _cc.text.split(RegExp(r'[,;\s]+')).where((s) => s.contains('@')).toList();
      await MailService.send(a, to: to, cc: cc, subject: _subject.text, body: body, files: _files, replyTo: widget.replyTo);
      if (!mounted) return;
      toast(context, 'E-mail envoyé');
      Navigator.pop(context);
    } catch (_) {
      if (mounted) {
        if (mounted) setState(() => _sending = false);
        toast(context, 'Envoi impossible, réessaie dans un instant');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title ?? (widget.replyTo != null ? 'Répondre' : 'Nouvel e-mail')),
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
        if (_accounts().length > 1)
          DropdownButtonFormField<String>(
            initialValue: _from,
            decoration: const InputDecoration(labelText: 'De'),
            items: [for (final a in _accounts()) DropdownMenuItem(value: a.email, child: Text(a.email))],
            onChanged: (v) => setState(() => _from = v),
          ),
        TextField(controller: _to, decoration: const InputDecoration(labelText: 'À'), keyboardType: TextInputType.emailAddress),
        if (widget.cc.isNotEmpty)
          TextField(controller: _cc, decoration: const InputDecoration(labelText: 'Cc'), keyboardType: TextInputType.emailAddress),
        TextField(controller: _subject, decoration: const InputDecoration(labelText: 'Objet')),
        for (final f in _files)
          Chip(
            avatar: const Icon(Icons.insert_drive_file_outlined, size: 18),
            label: Text(f.name),
            onDeleted: () => setState(() => _files.remove(f)),
          ),
        TextField(
          controller: _body,
          autofocus: widget.to != null || widget.body != null,
          minLines: 10,
          maxLines: null,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(hintText: 'Ton message', border: InputBorder.none),
        ),
      ]),
    );
  }
}
