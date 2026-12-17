import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/app.dart';
import '../common/widgets.dart';
import 'cloud_store.dart';

/// Heure courte d'un changement : « 10:42 », « hier 10:42 », « 12/12 ».
String whenShort(int ts) {
  if (ts <= 0) return '';
  final d = DateTime.fromMillisecondsSinceEpoch(ts);
  final now = DateTime.now();
  String two(int n) => n.toString().padLeft(2, '0');
  final hm = '${two(d.hour)}:${two(d.minute)}';
  final day = DateTime(d.year, d.month, d.day);
  final today = DateTime(now.year, now.month, now.day);
  final diff = today.difference(day).inDays;
  if (diff == 0) return hm;
  if (diff == 1) return 'hier $hm';
  return '${two(d.day)}/${two(d.month)}';
}

/// Petite ligne sous un article d'une liste partagée : qui l'a coché, ajouté, modifié.
String? entryByline(CloudList l, ListEntry e, String? me) {
  if (!l.isShared) return null;
  if (e.done) {
    if (e.dby == null) return null;
    final t = e.dat == null ? '' : ', ${whenShort(e.dat!)}';
    return 'Coché par ${cloud.nameIn(l, e.dby)}$t';
  }
  final parts = <String>[];
  if (e.by != null && e.by != me) parts.add('Ajouté par ${cloud.nameIn(l, e.by)}');
  if (e.eby != null && e.eby != e.by) parts.add('${parts.isEmpty ? 'Modifié' : 'modifié'} par ${cloud.nameIn(l, e.eby)}');
  return parts.isEmpty ? null : parts.join(' · ');
}

Widget personAvatar(BuildContext context, String name, {double radius = 18}) {
  final scheme = Theme.of(context).colorScheme;
  return CircleAvatar(
    radius: radius,
    backgroundColor: scheme.secondaryContainer,
    child: Text(name.isEmpty ? '?' : name.characters.first.toUpperCase(),
        style: TextStyle(color: scheme.onSecondaryContainer, fontWeight: FontWeight.w600)),
  );
}

/// Partager une liste (ou gérer les personnes d'une liste déjà partagée).
/// Renvoie l'identifiant de la liste (il change quand une liste privée devient partagée).
class ShareListPage extends StatefulWidget {
  final CloudList list;
  const ShareListPage({super.key, required this.list});
  @override
  State<ShareListPage> createState() => _ShareListPageState();
}

class _ShareListPageState extends State<ShareListPage> {
  List<(String, String)>? _people;
  final Set<String> _picked = {};
  final _typed = TextEditingController();
  bool _busy = false;

  CloudList get l => cloud.listById(widget.list.id) ?? widget.list;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _typed.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final p = await cloud.appPeople();
    if (mounted) setState(() => _people = p);
  }

  Future<void> _addTyped() async {
    final t = _typed.text.trim();
    if (t.isEmpty) return;
    setState(() => _busy = true);
    final p = await cloud.findPerson(t);
    if (!mounted) return;
    setState(() => _busy = false);
    if (p == null) {
      toast(context, 'Aucun compte « $t » sur ton serveur.');
      return;
    }
    setState(() {
      _people = [...?_people?.where((x) => x.$1 != p.$1), p];
      _picked.add(p.$1);
      _typed.clear();
    });
  }

  Future<void> _share() async {
    if (_picked.isEmpty) return;
    setState(() => _busy = true);
    try {
      final s = await cloud.shareList(l, _picked.toList());
      if (mounted) Navigator.of(context).pop(s.id);
    } catch (_) {
      if (mounted) {
        setState(() => _busy = false);
        toast(context, 'Partage pas fait (connexion ?). Réessaie.');
      }
    }
  }

  Future<void> _remove(String uid, String name) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Retirer $name ?'),
        content: const Text('Cette personne ne verra plus la liste. Tu pourras la réinviter.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Retirer')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await cloud.removePerson(l, uid);
      if (mounted) setState(() {});
    } catch (_) {
      if (mounted) toast(context, 'Pas fait (connexion ?). Réessaie.');
    }
  }

  Future<void> _leave() async {
    final ok = await confirmLeaveList(context, l);
    if (ok != true) return;
    try {
      await cloud.leaveShared(l);
      if (mounted) Navigator.of(context).pop('');
    } catch (_) {
      if (mounted) toast(context, 'Pas fait (connexion ?). Réessaie.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final me = store.myUserId;
    final shared = l.isShared;
    final inList = {...l.members.keys, ...l.invited.keys};
    final candidates = (_people ?? const <(String, String)>[]).where((p) => !inList.contains(p.$1)).toList();
    final canRemove = cloud.canRemovePeople(l);
    return Scaffold(
      appBar: AppBar(title: Text(shared ? 'Personnes de la liste' : 'Partager « ${l.title} »')),
      body: ListView(padding: const EdgeInsets.only(bottom: 120), children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
          child: Text(
            'Chaque personne peut cocher, ajouter, modifier et supprimer. '
            'Tout le monde voit qui a fait quoi (et l\'historique complet).',
            style: TextStyle(color: scheme.onSurfaceVariant),
          ),
        ),
        if (shared) ...[
          _header(context, 'Dans la liste'),
          for (final m in [
            if (me != null) (me, 'Toi', false),
            for (final e in l.members.entries) if (e.key != me) (e.key, e.value, false),
            for (final e in l.invited.entries) (e.key, e.value, true),
          ])
            ListTile(
              leading: personAvatar(context, m.$2),
              title: Text(m.$2),
              subtitle: Text(m.$3 ? 'Invitation envoyée' : (m.$1 == l.creator ? 'A créé la liste' : 'Peut tout modifier')),
              trailing: canRemove && m.$1 != me
                  ? IconButton(
                      tooltip: 'Retirer',
                      icon: Icon(Icons.person_remove_outlined, color: scheme.error),
                      onPressed: () => _remove(m.$1, m.$2),
                    )
                  : null,
            ),
          const SizedBox(height: 8),
        ],
        _header(context, shared ? 'Ajouter quelqu\'un' : 'Avec qui ?'),
        if (_people == null)
          const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()))
        else if (candidates.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
            child: Text(
              'Personne d\'autre trouvé pour l\'instant. Tape son identifiant ci-dessous, '
              'ou invite quelqu\'un à installer l\'appli (Réglages → Personnes et comptes).',
              style: TextStyle(color: scheme.onSurfaceVariant),
            ),
          )
        else
          for (final p in candidates)
            CheckboxListTile(
              value: _picked.contains(p.$1),
              onChanged: (v) => setState(() => v == true ? _picked.add(p.$1) : _picked.remove(p.$1)),
              secondary: personAvatar(context, p.$2),
              title: Text(p.$2),
              subtitle: Text(p.$1.split(':').first.substring(1), style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12)),
            ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: TextField(
            controller: _typed,
            textInputAction: TextInputAction.done,
            autocorrect: false,
            onSubmitted: (_) => _addTyped(),
            decoration: InputDecoration(
              hintText: 'Quelqu\'un d\'autre ? Son identifiant',
              prefixIcon: const Icon(Icons.alternate_email),
              suffixIcon: IconButton(icon: const Icon(Icons.add), tooltip: 'Ajouter', onPressed: _busy ? null : _addTyped),
              filled: true,
              isDense: true,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide.none),
            ),
          ),
        ),
        if (shared)
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 24, 8, 0),
            child: ListTile(
              leading: Icon(Icons.logout, color: scheme.error),
              title: Text('Quitter la liste', style: TextStyle(color: scheme.error)),
              subtitle: const Text('Elle disparaît chez toi, les autres la gardent'),
              onTap: _leave,
            ),
          ),
      ]),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: FilledButton.icon(
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
            onPressed: _picked.isEmpty || _busy ? null : _share,
            icon: _busy
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : Icon(shared ? Icons.person_add_alt_1 : Icons.group_add_outlined),
            label: Text(_picked.isEmpty
                ? (shared ? 'Choisis qui ajouter' : 'Choisis avec qui partager')
                : shared
                    ? 'Ajouter ${_picked.length} personne${_picked.length > 1 ? 's' : ''}'
                    : 'Partager avec ${_picked.length} personne${_picked.length > 1 ? 's' : ''}'),
          ),
        ),
      ),
    );
  }

  Widget _header(BuildContext context, String t) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
        child: Text(t.toUpperCase(),
            style: TextStyle(fontSize: 12, letterSpacing: 0.8, fontWeight: FontWeight.w600, color: Theme.of(context).colorScheme.primary)),
      );
}

/// « Quitter la liste ? » (les autres la gardent). Seul dans la liste : elle est supprimée.
Future<bool?> confirmLeaveList(BuildContext context, CloudList l) {
  final others = {...l.members.keys, ...l.invited.keys}.where((u) => u != store.myUserId).length;
  return showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(others > 0 ? 'Quitter « ${l.title} » ?' : 'Supprimer « ${l.title} » ?'),
      content: Text(others > 0
          ? 'La liste disparaît de ton appli. Les autres personnes la gardent et peuvent te réinviter.'
          : 'Plus personne d\'autre n\'est dans cette liste : elle sera supprimée.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: Theme.of(ctx).colorScheme.error),
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(others > 0 ? 'Quitter' : 'Supprimer'),
        ),
      ],
    ),
  );
}

/// Historique d'une liste partagée : qui a ajouté, coché, modifié, supprimé quoi, et quand.
class ListHistoryPage extends StatefulWidget {
  final CloudList list;
  const ListHistoryPage({super.key, required this.list});
  @override
  State<ListHistoryPage> createState() => _ListHistoryPageState();
}

class _ListHistoryPageState extends State<ListHistoryPage> {
  final List<ListChange> _items = [];
  String? _next;
  bool _loading = false;
  bool _done = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _more();
  }

  Future<void> _more() async {
    if (_loading || _done) return;
    setState(() => _loading = true);
    try {
      // une page peut ne contenir que des évènements sans intérêt : on continue un peu
      var tries = 0;
      final before = _items.length;
      do {
        final (got, next) = await cloud.history(widget.list, from: _next);
        _items.addAll(got);
        _next = next;
        if (next == null) _done = true;
        tries++;
      } while (!_done && _items.length - before < 15 && tries < 5);
      _error = null;
    } catch (_) {
      _error = 'Historique injoignable pour l\'instant (connexion ?).';
    }
    if (mounted) setState(() => _loading = false);
  }

  static IconData _icon(String kind) => switch (kind) {
        'add' => Icons.add_circle_outline,
        'remove' => Icons.remove_circle_outline,
        'check' => Icons.check_circle_rounded,
        'uncheck' => Icons.radio_button_unchecked_rounded,
        'edit' => Icons.edit_outlined,
        'move' => Icons.swap_vert_rounded,
        'title' || 'emoji' || 'create' => Icons.checklist_rounded,
        'invite' || 'join' => Icons.person_add_alt_1_outlined,
        _ => Icons.person_remove_outlined,
      };

  static String _day(int ts) {
    final d = DateTime.fromMillisecondsSinceEpoch(ts);
    final now = DateTime.now();
    final diff = DateTime(now.year, now.month, now.day).difference(DateTime(d.year, d.month, d.day)).inDays;
    if (diff == 0) return 'Aujourd\'hui';
    if (diff == 1) return 'Hier';
    const months = ['janvier', 'février', 'mars', 'avril', 'mai', 'juin', 'juillet', 'août', 'septembre', 'octobre', 'novembre', 'décembre'];
    return '${d.day} ${months[d.month - 1]}${d.year != now.year ? ' ${d.year}' : ''}';
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final rows = <Widget>[];
    String? lastDay;
    for (final c in _items) {
      final day = _day(c.ts);
      if (day != lastDay) {
        lastDay = day;
        rows.add(Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
          child: Text(day, style: TextStyle(fontWeight: FontWeight.w600, color: scheme.primary)),
        ));
      }
      final d = DateTime.fromMillisecondsSinceEpoch(c.ts);
      rows.add(ListTile(
        dense: true,
        leading: Icon(_icon(c.kind), color: c.kind == 'remove' || c.kind == 'kick' ? scheme.error : scheme.onSurfaceVariant),
        title: Text(c.text),
        trailing: Text('${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}',
            style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12)),
      ));
    }
    return Scaffold(
      appBar: AppBar(title: Text('Historique · ${widget.list.title}')),
      body: NotificationListener<ScrollNotification>(
        onNotification: (n) {
          if (n.metrics.pixels > n.metrics.maxScrollExtent - 300) unawaited(_more());
          return false;
        },
        child: ListView(padding: const EdgeInsets.only(bottom: 32), children: [
          ...rows,
          if (_error != null)
            Padding(padding: const EdgeInsets.all(20), child: Text(_error!, style: TextStyle(color: scheme.error))),
          if (_loading) const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator())),
          if (!_loading && _items.isEmpty && _error == null)
            Padding(
              padding: const EdgeInsets.all(32),
              child: Text('Rien pour l\'instant.', textAlign: TextAlign.center, style: TextStyle(color: scheme.onSurfaceVariant)),
            ),
          if (!_loading && !_done && _items.isNotEmpty)
            Center(child: TextButton(onPressed: _more, child: const Text('Voir plus ancien'))),
        ]),
      ),
    );
  }
}
