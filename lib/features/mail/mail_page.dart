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
  final results = await Future.wait(
    _accounts().map((a) async {
      try {
        return await MailService.inbox(a, query: query, count: perBox);
      } catch (_) {
        return <MailItem>[];
      }
    }),
  );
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
  Navigator.of(context).push(
    MaterialPageRoute(
      builder: (_) => MailPage(withEmail: withEmail, name: name),
    ),
  );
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
  const MailPage({
    super.key,
    this.onlyAccount,
    this.tabTitle,
    this.withEmail,
    this.name,
    this.selector,
    this.leading,
    this.extraActions = const [],
    this.searchController,
    this.searchFocus,
  });
  @override
  State<MailPage> createState() => _MailPageState();
}

class _MailPageState extends State<MailPage> {
  List<MailItem>? _items;
  String? _error;

  /// conversations choisies (appui long) : supprimer, archiver, lu / non lu en une fois
  final Set<String> _picked = {};
  String _folder = 'inbox';

  /// boîte affichée (adresse) ; null : toutes les boîtes ensemble
  late String? _box = widget.onlyAccount;

  /// où reprendre, pour chaque boîte, pour charger les e-mails plus anciens (absent ou null : plus rien)
  final Map<String, int?> _next = {};
  bool _loadingMore = false;
  int _gen = 0; // un chargement lancé avant un changement de dossier ou de recherche est ignoré

  bool get _mine => _folder == 'sent' || _folder == 'drafts';

  Widget _threadTile(MailThread t, ColorScheme scheme) {
    final m = t.latest;
    final n = t.items.length;
    final names = <String>[];
    for (final x in t.items.reversed) {
      final who = _accounts().any((a) => a.email == x.fromEmail) ? 'Moi' : x.fromName.split(' ').first;
      if (!names.contains(who)) names.add(who);
    }
    final picked = _picked.contains(t.key);
    final who = _mine ? 'À : ${m.toLabel.isEmpty ? '(personne)' : m.toLabel}' : (n > 1 && names.length > 1 ? names.join(', ') : m.fromName);
    return ListTile(
      selected: picked,
      leading: _picked.isNotEmpty
          ? SizedBox(
              width: 40,
              child: Checkbox(value: picked, onChanged: (_) => _togglePick(t)),
            )
          : PlainAvatar(name: _mine ? (m.toLabel.isEmpty ? '?' : m.toLabel) : m.fromName, radius: 20),
      title: Row(
        children: [
          Expanded(
            child: Text(
              who,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontWeight: t.unread ? FontWeight.w700 : FontWeight.normal),
            ),
          ),
          if (n > 1)
            Padding(
              padding: const EdgeInsets.only(left: 6, right: 8),
              child: Text(
                '$n',
                style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant, fontWeight: FontWeight.w600),
              ),
            ),
          if (t.items.any((x) => x.starred))
            const Padding(
              padding: EdgeInsets.only(right: 4),
              child: Icon(Icons.star_rounded, size: 16, color: Color(0xFFF4B400)),
            ),
          Text(_date(m.date), style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
        ],
      ),
      subtitle: Text(
        _accounts().length > 1 && _box == null ? '${m.subject} · ${_account(m.account)?.label ?? ''}' : m.subject,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      onLongPress: () => _togglePick(t),
      onTap: () {
        if (_picked.isNotEmpty) return _togglePick(t);
        if (_folder == 'drafts' && n == 1) {
          openDraft(context, m).then((sent) {
            if (sent && mounted) setState(() => _items?.remove(m));
          });
          return;
        }
        Navigator.of(context)
            .push(
              MaterialPageRoute(
                builder: (_) => n == 1 ? MailReadPage(item: m) : MailThreadPage(thread: t),
              ),
            )
            .then((_) {
              if (!mounted) return;
              // e-mail sorti du dossier pendant la lecture (corbeille, archive, spam…) : il disparaît de la liste
              setState(() => _items?.removeWhere((x) => x.folder != _effectiveFolder));
            });
      },
    );
  }

  /// dossier réellement lu : une recherche depuis Réception cherche dans tous les e-mails (comme Gmail)
  String get _effectiveFolder => _folder == 'inbox' && (_query ?? '').isNotEmpty ? 'all' : _folder;

  void _togglePick(MailThread t) => setState(() => _picked.contains(t.key) ? _picked.remove(t.key) : _picked.add(t.key));

  Future<void> _actOnPicked(String action) async {
    final threads = groupMailThreads(_items ?? const []).where((t) => _picked.contains(t.key)).toList();
    final mails = [for (final t in threads) ...t.items];
    if (action == 'delete') {
      final ok = await confirm(
        context,
        'Supprimer définitivement ?',
        '${mails.length > 1 ? '${mails.length} e-mails seront effacés' : 'Cet e-mail sera effacé'} pour de bon, sans retour possible.',
        ok: 'Supprimer',
        danger: true,
      );
      if (!ok || !mounted) return;
    }
    setState(_picked.clear);
    final ok = await mailAct(context, mails, action);
    if (!mounted) return;
    final leaves = const {'trash', 'archive', 'spam', 'inbox', 'delete'}.contains(action) || (action == 'unstar' && _folder == 'starred');
    if (ok && leaves) {
      setState(() => _items?.removeWhere(mails.contains));
    } else {
      setState(() {});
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

  /// boîtes affichées : celle choisie, sinon toutes (boîte retirée depuis = toutes, plutôt qu'une liste vide)
  List<MailAccount> _shown() {
    final all = _accounts();
    final only = all.where((a) => a.email == _box).toList();
    return only.isNotEmpty ? only : all;
  }

  /// Une page d'une boîte. Dossier absent de cette boîte : vide, sans erreur. Boîte injoignable : null.
  Future<MailBatch?> _page(MailAccount a, {int? before}) async {
    try {
      return await MailService.list(a, folder: _folder, query: _query, before: before);
    } on StateError {
      return const MailBatch(<MailItem>[], null);
    } catch (_) {
      return null;
    }
  }

  Future<void> _load() async {
    final all = _shown();
    if (all.isEmpty) return;
    final gen = ++_gen;
    setState(() {
      _error = null;
      _loadingMore = false;
    });
    final results = await Future.wait(all.map((a) => _page(a)));
    if (!mounted || gen != _gen) return;
    final failed = [
      for (var i = 0; i < all.length; i++)
        if (results[i] == null) all[i].label,
    ];
    final items = [for (final r in results) ...?r?.items]..sort((x, y) => y.date.compareTo(x.date));
    setState(() {
      _items = items;
      _next
        ..clear()
        ..addAll({for (var i = 0; i < all.length; i++) all[i].email: results[i]?.next});
      // « tout marche sauf X » : on affiche ce qui a répondu, et on dit ce qui manque
      _error = failed.isEmpty
          ? null
          : failed.length == all.length
          ? 'Connexion impossible. Vérifie ta connexion, ou relie de nouveau ta boîte (Réglages → E-mail).'
          : 'Boîte ${failed.join(', ')} injoignable pour l\'instant.';
    });
  }

  bool get _hasMore => _next.values.any((v) => v != null);

  /// E-mails plus anciens : la page suivante de chaque boîte, ajoutée sous les autres.
  Future<void> _more() async {
    if (_loadingMore || _items == null || !_hasMore) return;
    final gen = _gen;
    final todo = [
      for (final a in _shown())
        if (_next[a.email] != null) a,
    ];
    setState(() => _loadingMore = true);
    final results = await Future.wait(todo.map((a) => _page(a, before: _next[a.email])));
    if (!mounted || gen != _gen) return;
    setState(() {
      _loadingMore = false;
      final known = {for (final m in _items!) '${m.account}|${m.box}|${m.uid}'};
      for (var i = 0; i < todo.length; i++) {
        final r = results[i];
        if (r == null) continue; // boîte injoignable : on garde son repère, on réessaiera
        _next[todo[i].email] = r.next;
        for (final m in r.items) {
          if (known.add('${m.account}|${m.box}|${m.uid}')) _items!.add(m);
        }
      }
      _items!.sort((x, y) => y.date.compareTo(x.date));
    });
  }

  void _openFolder(String id) {
    if (id == _folder) return;
    setState(() {
      _folder = id;
      _items = null;
      _picked.clear();
    });
    _load();
  }

  Future<void> _boxPicked(String? v) async {
    if (v == null || !mounted) return;
    if (v == '+' || v == '=') {
      await Navigator.of(context).push(MaterialPageRoute(builder: (_) => MailAccountsPage(startAdding: v == '+')));
      if (!mounted) return;
      setState(() => _items = null);
      _load();
      return;
    }
    final box = v == '*' ? null : v;
    if (box == _box) return;
    setState(() {
      _box = box;
      _items = null;
      _picked.clear();
    });
    _load();
  }

  Widget _chips(ColorScheme scheme) {
    final accounts = _accounts();
    final boxLabel = _box == null || accounts.length == 1
        ? (accounts.length > 1 ? 'Toutes les boîtes' : accounts.first.email.split('@').first)
        : _box!.split('@').first;
    // une rangée horizontale dans une liste verticale doit avoir une hauteur fixe (sinon rien ne s'affiche)
    return SizedBox(
      height: 48,
      child: ChipCarousel(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        children: [
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: ActionChip(
              avatar: const Icon(Icons.alternate_email, size: 18),
              label: Row(mainAxisSize: MainAxisSize.min, children: [Text(boxLabel), const Icon(Icons.arrow_drop_down, size: 18)]),
              onPressed: () async {
                final accounts = _accounts();
                final v = await showModalBottomSheet<String>(
                  context: context,
                  showDragHandle: true,
                  builder: (ctx) => SafeArea(
                    child: SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (accounts.length > 1)
                            ListTile(
                              leading: const Icon(Icons.all_inbox_outlined),
                              title: const Text('Toutes les boîtes'),
                              trailing: _box == null ? const Icon(Icons.check) : null,
                              onTap: () => Navigator.pop(ctx, '*'),
                            ),
                          for (final a in accounts)
                            ListTile(
                              leading: const Icon(Icons.mail_outline),
                              title: Text(a.email),
                              subtitle: Text(a.label),
                              trailing: _box == a.email || accounts.length == 1 ? const Icon(Icons.check) : null,
                              onTap: () => Navigator.pop(ctx, a.email),
                            ),
                          const Divider(height: 1),
                          ListTile(
                            leading: const Icon(Icons.add_circle_outline),
                            title: const Text('Ajouter une boîte mail'),
                            onTap: () => Navigator.pop(ctx, '+'),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
                await _boxPicked(v);
              },
            ),
          ),
          for (final f in mailFolders)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: ChoiceChip(
                avatar: Icon(_folderIcon(f.id), size: 18),
                label: Text(f.label),
                selected: _folder == f.id,
                showCheckmark: false,
                onSelected: (_) => _openFolder(f.id),
              ),
            ),
        ],
      ),
    );
  }

  /// Retour (bouton de la souris, geste du téléphone) : quitte d'abord la sélection, puis revient
  /// à la boîte de réception depuis un autre dossier, comme Gmail ; seulement ensuite il quitte la page.
  @override
  Widget build(BuildContext context) => PopScope(
    canPop: _picked.isEmpty && (_folder == 'inbox' || widget.withEmail != null),
    onPopInvokedWithResult: (didPop, _) {
      if (didPop) return;
      if (_picked.isNotEmpty) return setState(_picked.clear);
      _openFolder('inbox');
    },
    child: _screen(context),
  );

  Widget _screen(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final folderName = mailFolders.firstWhere((f) => f.id == _folder).label;
    final title = widget.name != null
        ? 'E-mails · ${widget.name}'
        : _folder == 'inbox'
        ? (widget.tabTitle ?? 'E-mails')
        : folderName;
    Widget body;
    if (!MailService.supported) {
      body = const _Info(
        icon: Icons.desktop_windows_outlined,
        text: 'Les e-mails sont disponibles dans l\'appli Android et l\'appli PC. Un navigateur ne peut pas se connecter directement à Gmail.',
      );
    } else if (!_ready) {
      body = const Center(child: CircularProgressIndicator());
    } else if (_account() == null) {
      body = MailSetup(
        onDone: () {
          if (mounted) setState(() {});
          _load();
        },
      );
    } else {
      final threads = _items == null ? const <MailThread>[] : groupMailThreads(_items!);
      body = RefreshIndicator(
        onRefresh: _load,
        child: NotificationListener<ScrollNotification>(
          onNotification: (n) {
            if (n.metrics.axis == Axis.vertical && n.metrics.extentAfter < 800) _more();
            return false;
          },
          child: ListView(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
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
                    hintText: _folder == 'inbox' ? 'Rechercher dans mes e-mails' : 'Rechercher dans $folderName',
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: clearSearch(_search, onCleared: () => _typed('')),
                    isDense: true,
                    filled: true,
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide.none),
                  ),
                ),
              ),
              if (widget.withEmail == null) Padding(padding: const EdgeInsets.only(bottom: 4), child: _chips(scheme)),
              if (_error != null && (_items?.isEmpty ?? true))
                _Info(icon: Icons.cloud_off, text: _error!)
              else if (_items == null)
                const Padding(
                  padding: EdgeInsets.all(40),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (_items!.isEmpty)
                _Info(icon: _folderIcon(_folder), text: _folder == 'inbox' ? 'Aucun e-mail.' : '$folderName : aucun e-mail.')
              else ...[
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                    child: Text(_error!, style: TextStyle(color: scheme.error, fontSize: 13)),
                  ),
                if (_folder == 'trash' || _folder == 'spam')
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 2, 16, 6),
                    child: Text(
                      _folder == 'trash'
                          ? 'Les e-mails restent ici 30 jours environ, puis ta boîte les efface. Appui long : restaurer ou supprimer.'
                          : 'Appui long sur un e-mail : « Pas un spam » le remet dans ta boîte de réception.',
                      style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
                    ),
                  ),
                for (final t in threads) _threadTile(t, scheme),
                if (_loadingMore)
                  const Padding(
                    padding: EdgeInsets.all(20),
                    child: Center(child: CircularProgressIndicator()),
                  )
                else if (_hasMore)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
                    child: Center(
                      child: TextButton.icon(
                        onPressed: _more,
                        icon: const Icon(Icons.expand_more),
                        label: const Text('Charger les e-mails plus anciens'),
                      ),
                    ),
                  )
                else
                  const SizedBox(height: 96),
              ],
            ],
          ),
        ),
      );
    }
    if (_picked.isNotEmpty) {
      final sel = groupMailThreads(_items ?? const []).where((t) => _picked.contains(t.key)).toList();
      final allRead = sel.every((t) => !t.unread);
      final allStarred = sel.every((t) => t.items.any((m) => m.starred));
      final bin = _folder == 'trash' || _folder == 'spam';
      return Scaffold(
        appBar: AppBar(
          leading: IconButton(icon: const Icon(Icons.close), onPressed: () => setState(_picked.clear)),
          title: Text('${_picked.length}'),
          actions: [
            if (bin) ...[
              TextButton.icon(
                onPressed: () => _actOnPicked('inbox'),
                icon: const Icon(Icons.restore_from_trash_outlined),
                label: Text(_folder == 'spam' ? 'Pas un spam' : 'Restaurer'),
              ),
              IconButton(
                tooltip: 'Supprimer définitivement',
                icon: const Icon(Icons.delete_forever_outlined),
                onPressed: () => _actOnPicked('delete'),
              ),
            ] else ...[
              IconButton(
                tooltip: allRead ? 'Marquer non lu' : 'Marquer lu',
                icon: Icon(allRead ? Icons.mark_email_unread_outlined : Icons.mark_email_read_outlined),
                onPressed: () => _actOnPicked(allRead ? 'unread' : 'read'),
              ),
              IconButton(
                tooltip: allStarred ? 'Retirer l\'étoile' : 'Suivre (étoile)',
                icon: Icon(allStarred ? Icons.star_rounded : Icons.star_border_rounded),
                onPressed: () => _actOnPicked(allStarred ? 'unstar' : 'star'),
              ),
              if (_folder == 'inbox' || _folder == 'starred')
                IconButton(tooltip: 'Archiver', icon: const Icon(Icons.archive_outlined), onPressed: () => _actOnPicked('archive')),
              if (_folder == 'inbox' || _folder == 'all')
                IconButton(tooltip: 'Signaler comme spam', icon: const Icon(Icons.report_outlined), onPressed: () => _actOnPicked('spam')),
              IconButton(tooltip: 'Supprimer', icon: const Icon(Icons.delete_outline), onPressed: () => _actOnPicked('trash')),
            ],
          ],
        ),
        body: body,
      );
    }
    return Scaffold(
      appBar: AppBar(
        leading: widget.leading,
        title: Text(title),
        bottom: widget.selector,
        actions: [
          ...widget.extraActions,
          if (MailService.supported && _account() != null)
            IconButton(tooltip: 'Mes boîtes mail', icon: const Icon(Icons.manage_accounts_outlined), onPressed: () => _boxPicked('=')),
        ],
      ),
      body: body,
      floatingActionButton: MailService.supported && _account() != null
          ? FloatingActionButton.extended(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => ComposeMailPage(to: widget.withEmail, from: _box),
                ),
              ),
              icon: const Icon(Icons.edit_outlined),
              label: const Text('Écrire'),
            )
          : null,
    );
  }
}

IconData _folderIcon(String id) => switch (id) {
  'starred' => Icons.star_border_rounded,
  'sent' => Icons.send_outlined,
  'drafts' => Icons.drafts_outlined,
  'all' => Icons.all_inbox_outlined,
  'spam' => Icons.report_outlined,
  'trash' => Icons.delete_outline,
  _ => Icons.inbox_outlined,
};

class _Info extends StatelessWidget {
  final IconData icon;
  final String text;
  const _Info({required this.icon, required this.text});
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(32),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 56, color: Theme.of(context).colorScheme.outline),
        const SizedBox(height: 12),
        Text(text, textAlign: TextAlign.center, style: const TextStyle(fontSize: 15)),
      ],
    ),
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
        setState(
          () => _error = _preset?.appPasswordUrl != null
              ? 'Connexion refusée. Vérifie l\'adresse et recopie le code d\'application.'
              : 'Connexion refusée. Vérifie l\'adresse et le mot de passe.',
        );
      }
    }
    if (mounted) setState(() => _busy = false);
  }

  Widget _step(int n, String text, [Widget? action]) => Padding(
    padding: const EdgeInsets.only(bottom: 14),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        CircleAvatar(radius: 13, child: Text('$n', style: const TextStyle(fontSize: 13))),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(text, style: const TextStyle(fontSize: 15, height: 1.35)),
              if (action != null) Padding(padding: const EdgeInsets.only(top: 6), child: action),
            ],
          ),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    final p = _preset;
    final outlook = _provider == 'outlook';
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        const Text('Relier une boîte mail', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
        const SizedBox(height: 12),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final x in mailPresets)
              ChoiceChip(label: Text(x.label), selected: _provider == x.id, onSelected: (_) => setState(() => _provider = x.id)),
            ChoiceChip(label: const Text('Outlook / Hotmail'), selected: outlook, onSelected: (_) => setState(() => _provider = 'outlook')),
            ChoiceChip(label: const Text('Autre'), selected: _provider == 'other', onSelected: (_) => setState(() => _provider = 'other')),
          ],
        ),
        const SizedBox(height: 18),
        if (outlook) ...[
          const Text(
            'Microsoft n\'autorise plus les applis comme Messagerie à lire Outlook avec un simple mot de passe. '
            'Le plus simple : faire suivre tes e-mails Outlook vers ta boîte Gmail. Ils arrivent alors ici, avec les autres.',
            style: TextStyle(fontSize: 15, height: 1.35),
          ),
          const SizedBox(height: 14),
          _step(
            1,
            'Ouvre les réglages de transfert d\'Outlook (connecte-toi si besoin).',
            FilledButton.tonalIcon(
              onPressed: () => openUrl(context, Uri.parse('https://outlook.live.com/mail/0/options/mail/forwarding')),
              icon: const Icon(Icons.open_in_new, size: 18),
              label: const Text('Ouvrir Outlook'),
            ),
          ),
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
              style: TextStyle(color: muted),
            ),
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
          if (_error != null) ...[const SizedBox(height: 10), Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error))],
          const SizedBox(height: 16),
          FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50)),
            onPressed: _busy ? null : _connect,
            child: _busy ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)) : const Text('Relier'),
          ),
          const SizedBox(height: 12),
          Text('Tu peux délier une boîte à tout moment dans Réglages → E-mail.', style: TextStyle(fontSize: 13, color: muted)),
        ],
      ],
    );
  }
}

/// Mes boîtes mail : la liste, en ajouter une, en délier une.
class MailAccountsPage extends StatefulWidget {
  final bool embedded; // sans barre de titre (onglet E-mails de Mes réseaux)
  final bool startAdding; // ouvrir directement sur « Ajouter une boîte mail »
  const MailAccountsPage({super.key, this.embedded = false, this.startAdding = false});
  @override
  State<MailAccountsPage> createState() => _MailAccountsPageState();
}

class _MailAccountsPageState extends State<MailAccountsPage> {
  bool _adding = false;

  @override
  void initState() {
    super.initState();
    store.loadMailConfig().then((_) {
      if (mounted) setState(() => _adding = widget.startAdding || store.mailAccounts.isEmpty);
    });
  }

  @override
  Widget build(BuildContext context) {
    final accounts = _accounts();
    final Widget body = !MailService.supported
        ? const _Info(icon: Icons.desktop_windows_outlined, text: 'Les e-mails se relient depuis l\'appli Android ou PC.')
        : _adding
        ? MailSetup(
            onDone: () {
              // ajoutée depuis la liste des e-mails : on y retourne tout de suite, la nouvelle boîte y est
              if (widget.startAdding && !widget.embedded) return Navigator.pop(context);
              setState(() => _adding = false);
            },
          )
        : ListView(
            children: [
              for (final a in accounts)
                ListTile(
                  leading: const Icon(Icons.mail_outline),
                  title: Text(a.email),
                  subtitle: Text(a.label),
                  trailing: TextButton(
                    onPressed: () async {
                      final ok = await confirm(
                        context,
                        'Délier ${a.email} ?',
                        'Ses e-mails ne s\'afficheront plus dans Messagerie. Rien n\'est supprimé de ta boîte.',
                        ok: 'Délier',
                        danger: true,
                      );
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
            ],
          );
    if (widget.embedded) return body;
    return Scaffold(
      appBar: AppBar(title: const Text('Mes boîtes mail')),
      body: body,
    );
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
        case 'spam':
          toast(context, '$what dans le spam');
        case 'inbox':
          toast(context, '$what remis dans la boîte de réception');
        case 'delete':
          toast(context, '$what supprimé${n > 1 ? 's' : ''} définitivement');
      }
    }
    return true;
  } catch (_) {
    if (context.mounted) {
      toast(context, switch (action) {
        'archive' => 'Cette boîte ne permet pas d\'archiver',
        'spam' => 'Cette boîte n\'a pas de dossier spam',
        _ => 'Action impossible pour l\'instant, réessaie',
      });
    }
    return false;
  }
}

/// Brouillon : rouvert dans la page d'écriture, prêt à finir et envoyer (comme Gmail). Une fois envoyé, il
/// est effacé des brouillons. Renvoie true s'il a été envoyé.
Future<bool> openDraft(BuildContext context, MailItem m) async {
  final a = _account(m.account);
  if (a == null) return false;
  if (m.body == null) {
    toast(context, 'Ouverture du brouillon…');
    try {
      await MailService.open(a, m);
    } catch (_) {
      if (context.mounted) toast(context, 'Impossible d\'ouvrir ce brouillon, réessaie');
      return false;
    }
  }
  if (!context.mounted) return false;
  final sent = await Navigator.of(context).push<bool>(
    MaterialPageRoute(
      builder: (_) => ComposeMailPage(
        to: m.to.join(', '),
        cc: m.cc,
        subject: m.subject == '(sans objet)' ? '' : m.subject,
        body: m.body,
        from: m.account,
        files: m.attachments,
        title: 'Brouillon',
      ),
    ),
  );
  if (sent != true) return false;
  try {
    await MailService.act(a, [m], 'delete');
  } catch (_) {} // brouillon resté en place : sans gravité, l'e-mail est bien parti
  return true;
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
    final header =
        '\n\n---------- E-mail transféré ----------\nDe : ${m.fromName} <${m.fromEmail}>\n'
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
      body: ListView(
        children: [
          for (final m in list)
            ListTile(
              leading: PlainAvatar(name: m.fromName, radius: 18),
              title: Row(
                children: [
                  Expanded(
                    child: Text(
                      m.fromName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontWeight: m.seen ? FontWeight.normal : FontWeight.w700),
                    ),
                  ),
                  Text(_date(m.date), style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
                ],
              ),
              subtitle: Text(m.subject, maxLines: 1, overflow: TextOverflow.ellipsis),
              onTap: () =>
                  Navigator.of(context)
                      .push(MaterialPageRoute(builder: (_) => MailReadPage(item: m)))
                      .then((_) => mounted ? setState(() {}) : null),
            ),
        ],
      ),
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
      MailService.open(a, widget.item).then(
        (_) {
          if (mounted) setState(() {});
        },
        onError: (_) {
          if (mounted) setState(() => _failed = true);
        },
      );
    }
  }

  Future<void> _move(String action) async {
    final m = widget.item;
    if (action == 'delete') {
      final ok = await confirm(
        context,
        'Supprimer définitivement ?',
        'Cet e-mail sera effacé pour de bon, sans retour possible.',
        ok: 'Supprimer',
        danger: true,
      );
      if (!ok || !mounted) return;
    }
    if (await mailAct(context, [m], action) && mounted) {
      // sorti du dossier affiché : la liste le retire à notre retour
      m.folder = switch (action) {
        'trash' => 'trash',
        'spam' => 'spam',
        'archive' => 'all',
        'inbox' => 'inbox',
        _ => '-',
      };
      Navigator.pop(context);
    }
  }

  bool _leaving = false;

  /// « Se désabonner » : demande directe si le site l'accepte, sinon e-mail de désabonnement, sinon sa page.
  Future<void> _unsubscribe() async {
    final m = widget.item;
    final u = m.unsubscribe!;
    final ok = await confirm(
      context,
      'Se désabonner ?',
      'Tu ne recevras plus les e-mails de cette liste (${m.fromName}).',
      ok: 'Se désabonner',
    );
    if (!ok || !mounted) return;
    setState(() => _leaving = true);
    var done = await u.send();
    final a = _account(m.account);
    if (!done && u.web == null && u.mailto != null && a != null) {
      try {
        final q = u.mailto!.queryParameters;
        await MailService.send(a, to: [Uri.decodeComponent(u.mailto!.path)], subject: q['subject'] ?? 'unsubscribe', body: q['body'] ?? 'unsubscribe');
        done = true;
      } catch (_) {}
    }
    if (!mounted) return;
    setState(() {
      _leaving = false;
      if (done) m.unsubscribe = null;
    });
    if (done) {
      toast(context, 'Désabonnement demandé à ${m.fromName}');
    } else if (u.web != null) {
      toast(context, 'Termine sur la page de ${m.fromName}');
      openUrl(context, u.web!);
    } else {
      toast(context, 'Désabonnement impossible pour l\'instant, réessaie plus tard');
    }
  }

  void _attachmentsSheet() {
    final m = widget.item;
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.7),
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            children: [
              if (m.attachments.length > 1 && !kIsWeb)
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton.icon(
                    onPressed: () => saveAllBytes(context, [for (final f in m.attachments) (f.name, f.bytes)]),
                    icon: const Icon(Icons.download_rounded, size: 18),
                    label: const Text('Tout enregistrer'),
                  ),
                ),
              for (final f in m.attachments) _AttachmentTile(file: f),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.item;
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    final bin = m.folder == 'trash' || m.folder == 'spam';
    final web = !_failed && m.body != null && m.html != null && mailHtmlSupported && !_plain;
    final header = <Widget>[
      SelectableText(
        m.subject,
        maxLines: web ? 3 : null,
        style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w700),
      ),
      const SizedBox(height: 12),
      Row(
        children: [
          PlainAvatar(name: m.fromName, radius: 18),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  m.fromName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                Text(
                  m.to.isEmpty ? m.fromEmail : '${m.fromEmail} → ${m.to.join(', ')}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: muted),
                ),
              ],
            ),
          ),
          Text(_date(m.date), style: TextStyle(fontSize: 12, color: muted)),
        ],
      ),
      // jamais pour un spam : répondre confirmerait que l'adresse existe
      if (m.unsubscribe != null && m.folder != 'spam')
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: _leaving ? null : _unsubscribe,
            icon: const Icon(Icons.unsubscribe_outlined, size: 18),
            label: Text(_leaving ? 'Désabonnement…' : 'Se désabonner'),
          ),
        ),
    ];
    final attachRow = m.attachments.isEmpty
        ? null
        : Row(
            children: [
              Icon(Icons.attach_file, size: 18, color: muted),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  m.attachments.length > 1 ? '${m.attachments.length} pièces jointes' : '1 pièce jointe',
                  style: TextStyle(fontWeight: FontWeight.w600, color: muted),
                ),
              ),
              if (web)
                TextButton(onPressed: _attachmentsSheet, child: const Text('Voir'))
              else if (m.attachments.length > 1 && !kIsWeb)
                TextButton.icon(
                  onPressed: () => saveAllBytes(context, [for (final f in m.attachments) (f.name, f.bytes)]),
                  icon: const Icon(Icons.download_rounded, size: 18),
                  label: const Text('Tout enregistrer'),
                ),
            ],
          );
    Widget body;
    if (web) {
      // mise en page d'origine : la page de l'e-mail défile elle-même, sur toute la hauteur (rien n'est coupé,
      // même pour les très longues lettres d'information), et se zoome avec deux doigts comme dans Gmail
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: header),
          ),
          if (attachRow != null)
            InkWell(
              onTap: _attachmentsSheet,
              child: Padding(padding: const EdgeInsets.fromLTRB(20, 0, 8, 4), child: attachRow),
            ),
          const Divider(height: 1),
          Expanded(
            child: MailHtmlView(
              key: ValueKey('${m.account}|${m.box}|${m.uid}'),
              html: m.html!,
              onMailto: (to) => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => ComposeMailPage(to: to, from: m.account),
                ),
              ),
              onFailed: () {
                if (mounted && !_plain) setState(() => _plain = true);
              },
            ),
          ),
        ],
      );
    } else {
      body = ListView(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 100),
        children: [
          ...header,
          const Divider(height: 28),
          if (_failed)
            const Text('Impossible de charger cet e-mail. Vérifie ta connexion puis rouvre-le.')
          else if (m.body == null)
            const Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: CircularProgressIndicator()),
            )
          else
            SelectableText(m.body!.isEmpty ? '(message vide)' : m.body!, style: const TextStyle(fontSize: 15.5, height: 1.4)),
          if (attachRow != null) ...[
            const SizedBox(height: 20),
            attachRow,
            const SizedBox(height: 6),
            for (final f in m.attachments) _AttachmentTile(file: f),
          ],
        ],
      );
    }
    final gmail = _account(m.account)?.imapHost.contains('gmail') ?? false;
    return Scaffold(
      appBar: AppBar(
        actions: [
          IconButton(
            tooltip: m.starred ? 'Retirer l\'étoile' : 'Suivre (étoile)',
            icon: Icon(m.starred ? Icons.star_rounded : Icons.star_border_rounded, color: m.starred ? const Color(0xFFF4B400) : null),
            onPressed: () async {
              await mailAct(context, [m], m.starred ? 'unstar' : 'star');
              if (mounted) setState(() {});
            },
          ),
          if (bin)
            IconButton(
              tooltip: m.folder == 'spam' ? 'Pas un spam' : 'Restaurer',
              icon: const Icon(Icons.restore_from_trash_outlined),
              onPressed: () => _move('inbox'),
            )
          else
            IconButton(tooltip: 'Supprimer', icon: const Icon(Icons.delete_outline), onPressed: () => _move('trash')),
          if (m.folder == 'inbox' || m.folder == 'starred')
            IconButton(tooltip: 'Archiver', icon: const Icon(Icons.archive_outlined), onPressed: () => _move('archive')),
          PopupMenuButton<String>(
            onSelected: (v) async {
              if (v == 'unread') {
                if (await mailAct(context, [m], 'unread') && context.mounted) Navigator.pop(context);
              } else if (v == 'plain') {
                setState(() => _plain = !_plain);
              } else if (v == 'spam' || v == 'delete' || v == 'inbox') {
                await _move(v);
              } else if (v == 'gmail') {
                openUrl(
                  context,
                  Uri.parse('https://mail.google.com/mail/u/0/#search/rfc822msgid:${Uri.encodeComponent(m.messageId ?? '')}'),
                );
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
              const PopupMenuItem(
                value: 'all',
                child: ListTile(leading: Icon(Icons.reply_all), title: Text('Répondre à tous')),
              ),
              const PopupMenuItem(
                value: 'forward',
                child: ListTile(leading: Icon(Icons.forward_outlined), title: Text('Transférer')),
              ),
              const PopupMenuItem(
                value: 'unread',
                child: ListTile(leading: Icon(Icons.mark_email_unread_outlined), title: Text('Marquer non lu')),
              ),
              PopupMenuItem(
                value: 'important',
                child: ListTile(
                  leading: Icon(
                    store.settings.isImportantSender(m.fromEmail) ? Icons.notifications_off_outlined : Icons.notifications_active_outlined,
                  ),
                  title: Text(store.settings.isImportantSender(m.fromEmail) ? 'Retirer des importants' : 'Expéditeur important'),
                ),
              ),
              if (!bin && m.folder != 'sent' && m.folder != 'drafts')
                const PopupMenuItem(
                  value: 'spam',
                  child: ListTile(leading: Icon(Icons.report_outlined), title: Text('Signaler comme spam')),
                ),
              if (m.folder == 'all' || m.folder == 'starred')
                const PopupMenuItem(
                  value: 'inbox',
                  child: ListTile(leading: Icon(Icons.move_to_inbox_outlined), title: Text('Remettre dans la boîte de réception')),
                ),
              if (bin)
                const PopupMenuItem(
                  value: 'delete',
                  child: ListTile(leading: Icon(Icons.delete_forever_outlined), title: Text('Supprimer définitivement')),
                ),
              if (m.html != null && mailHtmlSupported)
                PopupMenuItem(
                  value: 'plain',
                  child: ListTile(
                    leading: Icon(_plain ? Icons.web_outlined : Icons.notes_rounded),
                    title: Text(_plain ? 'Mise en page d\'origine' : 'Texte simple'),
                  ),
                ),
              if (gmail)
                const PopupMenuItem(
                  value: 'gmail',
                  child: ListTile(leading: Icon(Icons.open_in_new), title: Text('Ouvrir dans Gmail')),
                ),
            ],
          ),
        ],
      ),
      body: body,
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
                  child: Image.memory(
                    file.bytes,
                    fit: BoxFit.cover,
                    cacheWidth: 132,
                    errorBuilder: (_, _, _) => Icon(_icon, color: scheme.primary),
                  ),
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
  const ComposeMailPage({
    super.key,
    this.to,
    this.cc = const [],
    this.subject,
    this.body,
    this.from,
    this.title,
    this.replyTo,
    this.files = const [],
  });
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
      Navigator.pop(context, true);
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
      body: ListView(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        children: [
          if (_accounts().length > 1)
            DropdownButtonFormField<String>(
              initialValue: _from,
              decoration: const InputDecoration(labelText: 'De'),
              items: [for (final a in _accounts()) DropdownMenuItem(value: a.email, child: Text(a.email))],
              onChanged: (v) => setState(() => _from = v),
            ),
          TextField(
            controller: _to,
            decoration: const InputDecoration(labelText: 'À'),
            keyboardType: TextInputType.emailAddress,
          ),
          if (widget.cc.isNotEmpty)
            TextField(
              controller: _cc,
              decoration: const InputDecoration(labelText: 'Cc'),
              keyboardType: TextInputType.emailAddress,
            ),
          TextField(
            controller: _subject,
            decoration: const InputDecoration(labelText: 'Objet'),
          ),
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
        ],
      ),
    );
  }
}
