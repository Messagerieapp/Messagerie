import 'package:flutter/material.dart';

import '../../core/app.dart';
import '../common/widgets.dart';
import '../contacts/tags.dart';

/// Un onglet en haut de l'accueil.
/// kind : 'messages', 'mail', 'cloud', 'lists'. Messages et E-mails peuvent exister en plusieurs exemplaires
/// (ex. « Famille » = messages de l'étiquette famille, « Pro » = la boîte du travail). Cloud et Listes : un seul.
class HomeTab {
  String id;
  String kind;
  String name;
  bool on;
  String? tag; // messages : étiquette (famille, pro…) ou 'unread'
  String? network; // messages : un réseau (whatsapp…)
  String? account; // e-mails : une seule boîte

  HomeTab({required this.id, required this.kind, required this.name, this.on = true, this.tag, this.network, this.account});

  bool get builtIn => const {'messages', 'mail', 'cloud', 'lists'}.contains(id);

  static HomeTab? fromJson(Map j) {
    final id = j['id'], kind = j['kind'];
    if (id is! String || kind is! String || !kinds.containsKey(kind)) return null;
    return HomeTab(
      id: id,
      kind: kind,
      name: j['name'] is String && (j['name'] as String).trim().isNotEmpty ? j['name'] as String : kinds[kind]!,
      on: j['on'] != false,
      tag: j['tag'] as String?,
      network: j['network'] as String?,
      account: j['account'] as String?,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'kind': kind,
        'name': name,
        'on': on,
        if (tag != null) 'tag': tag,
        if (network != null) 'network': network,
        if (account != null) 'account': account,
      };

  static const kinds = {'messages': 'Messages', 'mail': 'E-mails', 'cloud': 'Cloud', 'lists': 'Listes'};

  IconData get icon => switch (kind) {
        'mail' => Icons.mail_outline,
        'cloud' => Icons.cloud_outlined,
        'lists' => Icons.checklist_rounded,
        _ => Icons.chat_bubble_outline,
      };

  /// Ce que montre l'onglet, en clair.
  String get content {
    if (kind == 'messages') {
      if (tag != null) return tag == 'unread' ? 'Messages non lus' : 'Étiquette ${tagName(tag!)}';
      final n = Network.values.where((x) => x.name == network).firstOrNull;
      if (n != null) return 'Seulement ${n.label}';
      return 'Toutes les conversations';
    }
    if (kind == 'mail') return account ?? 'Toutes les boîtes';
    if (kind == 'cloud') return 'Photos, vidéos et documents';
    return 'Courses, choses à faire…';
  }
}

/// Onglets réglés (Réglages → Onglets de l'accueil), sinon ceux par défaut d'après l'ancien réglage « Accueil ».
List<HomeTab> homeTabs([AppSettings? s]) {
  s ??= store.settings;
  final saved = [for (final j in s.homeTabs) HomeTab.fromJson(j)].whereType<HomeTab>().toList();
  if (saved.isNotEmpty) {
    // un onglet de base disparu (ancienne version, réglage abîmé) revient, masqué : rien ne se perd
    for (final k in HomeTab.kinds.keys) {
      if (!saved.any((t) => t.id == k)) saved.add(HomeTab(id: k, kind: k, name: HomeTab.kinds[k]!, on: false));
    }
    return saved;
  }
  final mailFirst = s.homeMode == 'mails';
  final msg = HomeTab(id: 'messages', kind: 'messages', name: 'Messages');
  final mail = HomeTab(id: 'mail', kind: 'mail', name: 'E-mails', on: s.homeMode != 'messages');
  return [
    if (mailFirst) mail else msg,
    if (mailFirst) msg else mail,
    HomeTab(id: 'cloud', kind: 'cloud', name: 'Cloud'),
    HomeTab(id: 'lists', kind: 'lists', name: 'Listes'),
  ];
}

Future<void> saveHomeTabs(List<HomeTab> tabs) async {
  // jamais zéro onglet : le premier se rallume
  if (!tabs.any((t) => t.on)) tabs.first.on = true;
  store.settings.homeTabs = [for (final t in tabs) t.toJson()];
  await store.saveSettings();
}

/// Réglages → Onglets de l'accueil : afficher / masquer (interrupteur), ordre (glisser), contenu et nom (toucher).
class HomeTabsPage extends StatefulWidget {
  const HomeTabsPage({super.key});
  @override
  State<HomeTabsPage> createState() => _HomeTabsPageState();
}

class _HomeTabsPageState extends State<HomeTabsPage> {
  late final List<HomeTab> _tabs = homeTabs();

  void _save() {
    saveHomeTabs(_tabs).catchError((_) {
      if (mounted) toast(context, 'Réglage pas encore enregistré (connexion ?)');
    });
    setState(() {});
  }

  Future<void> _edit(HomeTab t) async {
    final changed = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => _TabEditor(tab: t)));
    if (changed == true) _save();
    if (changed == false && !t.builtIn) {
      _tabs.remove(t);
      _save();
    }
  }

  Future<void> _addTab() async {
    final kind = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Text('Ajouter un onglet', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
          ),
          ListTile(
            leading: const Icon(Icons.chat_bubble_outline),
            title: const Text('Des messages'),
            subtitle: const Text('Une étiquette (Famille…) ou un réseau (WhatsApp…)'),
            onTap: () => Navigator.pop(ctx, 'messages'),
          ),
          ListTile(
            leading: const Icon(Icons.mail_outline),
            title: const Text('Une boîte mail'),
            subtitle: const Text('Ex. la boîte du travail à part'),
            onTap: () => Navigator.pop(ctx, 'mail'),
          ),
        ]),
      ),
    );
    if (kind == null || !mounted) return;
    final t = HomeTab(id: 't${DateTime.now().millisecondsSinceEpoch}', kind: kind, name: HomeTab.kinds[kind]!);
    final ok = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => _TabEditor(tab: t, isNew: true)));
    if (ok == true) {
      _tabs.add(t);
      _save();
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final visible = _tabs.where((t) => t.on).length;
    return Scaffold(
      appBar: AppBar(title: const Text('Onglets de l\'accueil')),
      body: ListView(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
          child: Text('Glisse pour changer l\'ordre, touche un onglet pour choisir ce qu\'il montre.',
              style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13)),
        ),
        ReorderableListView(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          buildDefaultDragHandles: false,
          onReorderItem: (from, to) {
            _tabs.insert(to, _tabs.removeAt(from));
            _save();
          },
          children: [
            for (var i = 0; i < _tabs.length; i++)
              ListTile(
                key: ValueKey(_tabs[i].id),
                leading: ReorderableDragStartListener(index: i, child: const Icon(Icons.drag_handle_rounded)),
                title: Row(children: [
                  Icon(_tabs[i].icon, size: 20, color: scheme.primary),
                  const SizedBox(width: 8),
                  Flexible(child: Text(_tabs[i].name, overflow: TextOverflow.ellipsis)),
                ]),
                subtitle: Text(_tabs[i].content, maxLines: 1, overflow: TextOverflow.ellipsis),
                onTap: () => _edit(_tabs[i]),
                trailing: Switch.adaptive(
                  value: _tabs[i].on,
                  // le dernier onglet visible ne peut pas s'éteindre
                  onChanged: _tabs[i].on && visible == 1
                      ? null
                      : (v) {
                          _tabs[i].on = v;
                          _save();
                        },
                ),
              ),
          ],
        ),
        const SizedBox(height: 8),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: OutlinedButton.icon(onPressed: _addTab, icon: const Icon(Icons.add), label: const Text('Ajouter un onglet')),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
          child: Text(
              visible == 1
                  ? 'Un seul onglet : pas de sélecteur en haut, l\'accueil s\'ouvre directement dessus.'
                  : 'Les onglets apparaissent en haut de l\'accueil, dans cet ordre.',
              style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13)),
        ),
      ]),
    );
  }
}

/// Nom et contenu d'un onglet. Renvoie true (enregistré), false (supprimé), null (annulé).
class _TabEditor extends StatefulWidget {
  final HomeTab tab;
  final bool isNew;
  const _TabEditor({required this.tab, this.isNew = false});
  @override
  State<_TabEditor> createState() => _TabEditorState();
}

class _TabEditorState extends State<_TabEditor> {
  late final _name = TextEditingController(text: widget.tab.name);
  late String? _tag = widget.tab.tag;
  late String? _network = widget.tab.network;
  late String? _account = widget.tab.account;
  bool _nameTouched = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _autoName(String n) {
    if (!_nameTouched && widget.isNew) _name.text = n;
  }

  Widget _choice(String title, bool selected, VoidCallback onTap, {IconData? icon, Color? dot}) => ListTile(
        leading: dot != null
            ? CircleAvatar(radius: 6, backgroundColor: dot)
            : Icon(icon ?? Icons.label_outline),
        title: Text(title),
        trailing: selected ? Icon(Icons.check, color: Theme.of(context).colorScheme.primary) : null,
        onTap: () => setState(onTap),
      );

  @override
  Widget build(BuildContext context) {
    final t = widget.tab;
    final scheme = Theme.of(context).colorScheme;
    final header = TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: scheme.onSurfaceVariant);
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.isNew ? 'Nouvel onglet' : t.name),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: FilledButton(
              onPressed: () {
                t.name = _name.text.trim().isEmpty ? HomeTab.kinds[t.kind]! : _name.text.trim();
                t.tag = _tag;
                t.network = _network;
                t.account = _account;
                Navigator.pop(context, true);
              },
              child: const Text('OK'),
            ),
          ),
        ],
      ),
      body: ListView(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: TextField(
            controller: _name,
            textCapitalization: TextCapitalization.sentences,
            onChanged: (_) => _nameTouched = true,
            decoration: const InputDecoration(labelText: 'Nom de l\'onglet', border: OutlineInputBorder()),
          ),
        ),
        if (t.kind == 'messages') ...[
          Padding(padding: const EdgeInsets.fromLTRB(20, 12, 20, 4), child: Text('CE QU\'IL MONTRE', style: header)),
          _choice('Toutes les conversations', _tag == null && _network == null, () {
            _tag = null;
            _network = null;
            _autoName('Messages');
          }, icon: Icons.all_inclusive),
          _choice('Non lus', _tag == 'unread', () {
            _tag = 'unread';
            _network = null;
            _autoName('Non lus');
          }, icon: Icons.mark_chat_unread_outlined),
          for (final id in allTags())
            _choice(tagName(id), _tag == id, () {
              _tag = id;
              _network = null;
              _autoName(tagName(id));
            }, icon: tagIcon(id)),
          for (final n in store.usedNetworks)
            _choice(n.label, _network == n.name, () {
              _network = n.name;
              _tag = null;
              _autoName(n.label);
            }, dot: n.color),
        ],
        if (t.kind == 'mail') ...[
          Padding(padding: const EdgeInsets.fromLTRB(20, 12, 20, 4), child: Text('BOÎTES', style: header)),
          _choice('Toutes les boîtes', _account == null, () {
            _account = null;
            _autoName('E-mails');
          }, icon: Icons.all_inbox_outlined),
          for (final a in store.mailAccounts)
            if (a['email'] is String)
              _choice('${a['email']}', _account == a['email'], () {
                _account = a['email'] as String;
                _autoName('${a['email']}'.split('@').first);
              }, icon: Icons.mail_outline),
        ],
        if (t.kind == 'cloud' || t.kind == 'lists')
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
            child: Text(t.content, style: TextStyle(color: scheme.onSurfaceVariant)),
          ),
        if (!t.builtIn && !widget.isNew)
          Padding(
            padding: const EdgeInsets.all(16),
            child: TextButton.icon(
              style: TextButton.styleFrom(foregroundColor: scheme.error),
              onPressed: () => Navigator.pop(context, false),
              icon: const Icon(Icons.delete_outline),
              label: const Text('Supprimer cet onglet'),
            ),
          ),
      ]),
    );
  }
}
