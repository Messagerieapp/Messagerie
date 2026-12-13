import 'package:flutter/material.dart';

import '../../core/app.dart';
import '../common/widgets.dart';
import '../contacts/merge.dart';
import 'analysis.dart';

/// « Regrouper mes contacts » : toutes les conversations passées au crible, une carte par personne retrouvée
/// sur plusieurs messageries. Un toucher pour regrouper, un toucher pour dire « ce n'est pas la même personne ».
/// Renvoie 'manual' si l'utilisateur veut choisir lui-même dans la liste.
class RegroupPage extends StatefulWidget {
  const RegroupPage({super.key});
  @override
  State<RegroupPage> createState() => _RegroupPageState();
}

class _RegroupPageState extends State<RegroupPage> {
  late List<GroupProposal> _props = groupProposals();
  final Map<String, Set<String>> _unchecked = {}; // proposition -> contacts décochés
  final Map<String, TextEditingController> _names = {};
  bool _busy = false;
  int _done = 0;

  void _refresh() => setState(() => _props = groupProposals());

  List<Contact> _checked(GroupProposal p) =>
      p.contacts.where((c) => !(_unchecked[p.id]?.contains(c.key) ?? false)).toList();

  TextEditingController _name(GroupProposal p) =>
      _names.putIfAbsent(p.id, () => TextEditingController(text: suggestName(p.contacts)));

  Future<void> _merge(GroupProposal p) async {
    final sel = _checked(p);
    if (sel.length < 2) return toast(context, 'Coche au moins 2 identités');
    setState(() => _busy = true);
    try {
      await store.mergeContacts(sel.map((c) => c.key).toList(), _name(p).text);
      _done++;
    } catch (_) {
      if (mounted) toast(context, 'Regroupement impossible, réessaie une fois connecté');
    }
    if (mounted) {
      if (mounted) setState(() => _busy = false);
      _refresh();
    }
  }

  Future<void> _mergeAll() async {
    final ok = await confirm(context, 'Tout regrouper ?',
        '${_props.length} personnes vont être regroupées avec les noms proposés. Tu pourras toujours séparer une identité depuis la fiche du contact.',
        ok: 'Tout regrouper');
    if (!ok || !mounted) return;
    setState(() => _busy = true);
    for (final p in List.of(_props)) {
      final sel = _checked(p);
      if (sel.length < 2) continue;
      try {
        await store.mergeContacts(sel.map((c) => c.key).toList(), _name(p).text);
        _done++;
      } catch (_) {}
    }
    if (!mounted) return;
    setState(() => _busy = false);
    _refresh();
    toast(context, '$_done contacts regroupés');
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final total = store.contacts(focus: false).length;
    return Scaffold(
      backgroundColor: scheme.surfaceContainerLowest,
      appBar: AppBar(title: const Text('Regrouper mes contacts'), backgroundColor: scheme.surfaceContainerLowest),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 120), children: [
        Text(
          _props.isEmpty
              ? 'J\'ai passé en revue tes $total conversations : aucune personne en double. Tout est en ordre.'
              : 'J\'ai passé en revue tes $total conversations sur toutes tes messageries. '
                  'Ces personnes semblent être les mêmes. Vérifie, puis regroupe en un toucher.',
          style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 15),
        ),
        const SizedBox(height: 12),
        if (_props.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 32),
            child: Icon(Icons.check_circle_rounded, size: 72, color: Colors.green.shade400),
          ),
        for (final p in _props) _card(context, p),
        const SizedBox(height: 8),
        Center(
          child: TextButton.icon(
            onPressed: () => Navigator.pop(context, 'manual'),
            icon: const Icon(Icons.touch_app_outlined),
            label: const Text('Choisir moi-même dans la liste'),
          ),
        ),
      ]),
      bottomNavigationBar: _props.length < 2
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50)),
                  onPressed: _busy ? null : _mergeAll,
                  icon: const Icon(Icons.merge_type),
                  label: Text('Tout regrouper (${_props.length})'),
                ),
              ),
            ),
    );
  }

  Widget _card(BuildContext context, GroupProposal p) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      elevation: 0,
      color: scheme.surfaceContainerLow,
      margin: const EdgeInsets.only(bottom: 12),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(p.reason.startsWith('Même numéro') ? Icons.verified_outlined : Icons.help_outline,
                size: 18, color: p.reason.startsWith('Même numéro') ? Colors.green : scheme.primary),
            const SizedBox(width: 6),
            Expanded(child: Text(p.reason, style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13))),
          ]),
          Padding(
            padding: const EdgeInsets.only(right: 8, top: 4),
            child: TextField(
              controller: _name(p),
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
              decoration: const InputDecoration(isDense: true, border: InputBorder.none, hintText: 'Nom du contact'),
            ),
          ),
          for (final c in p.contacts)
            for (final r in c.rooms)
              IdentityRow(
                room: r,
                trailing: r == c.rooms.first
                    ? Checkbox(
                        value: !(_unchecked[p.id]?.contains(c.key) ?? false),
                        onChanged: (v) => setState(() {
                          final s = _unchecked.putIfAbsent(p.id, () => {});
                          v == true ? s.remove(c.key) : s.add(c.key);
                        }),
                      )
                    : const SizedBox(width: 48),
              ),
          Row(mainAxisAlignment: MainAxisAlignment.end, children: [
            TextButton(
              onPressed: _busy
                  ? null
                  : () async {
                      await store.dismissAll([p.id]);
                      _refresh();
                    },
              child: const Text('Pas la même personne'),
            ),
            const SizedBox(width: 4),
            FilledButton.tonal(onPressed: _busy ? null : () => _merge(p), child: const Text('Regrouper')),
          ]),
        ]),
      ),
    );
  }
}
