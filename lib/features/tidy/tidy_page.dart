import 'package:flutter/material.dart';
import 'package:flutter_contacts/flutter_contacts.dart' as fc;

import '../../core/app.dart';
import '../common/widgets.dart';
import '../contacts/device_contacts.dart';
import 'analysis.dart';

/// « Faire le tri » : l'appli propose, tu décides. Rien n'est supprimé tout seul :
/// les conversations vont à la corbeille (récupérables), et les contacts du téléphone demandent confirmation.
class TidyPage extends StatefulWidget {
  const TidyPage({super.key});
  @override
  State<TidyPage> createState() => _TidyPageState();
}

class _Cat {
  final String id;
  final String title;
  final String help;
  final IconData icon;
  final Color color;
  const _Cat(this.id, this.title, this.help, this.icon, this.color);
}

const _cats = [
  _Cat('weird', 'Numéros bizarres', 'Numéros courts, spéciaux ou étrangers, expéditeurs automatiques. Ceux enregistrés dans ton téléphone ne sont jamais proposés.',
      Icons.dialpad, Color(0xFFFF9500)),
  _Cat('script', 'Autre alphabet', 'Conversations écrites en cyrillique, arabe, chinois…', Icons.translate, Color(0xFFAF52DE)),
  _Cat('lang', 'Pas en français', 'Langue détectée sur ton appareil, à partir des derniers messages.', Icons.language, Color(0xFF007AFF)),
  _Cat('old', 'Très vieilles conversations', 'Aucun message depuis longtemps.', Icons.history, Color(0xFF8E8E93)),
];

class _TidyPageState extends State<TidyPage> {
  int _months = 12;
  late TidyReport _r = analyseForTidy(oldMonths: _months);
  final Map<String, Set<String>> _sel = {}; // catégorie -> clés sélectionnées
  final Set<String> _phoneSel = {};
  String? _open;
  bool _scanning = false;
  double _progress = 0;
  bool _phoneLoaded = false;

  @override
  void initState() {
    super.initState();
    _selectAll();
    _loadPhone();
  }

  Future<void> _loadPhone() async {
    if (!DeviceContacts.available) return;
    if (DeviceContacts.unlinked.isEmpty && await DeviceContacts.hasPermission()) await DeviceContacts.sync();
    if (mounted) setState(() => _phoneLoaded = true);
  }

  void _selectAll() {
    for (final c in _cats) {
      _sel[c.id] = _items(c.id).map((i) => i.contact.key).toSet();
    }
  }

  List<TidyItem> _items(String cat) => switch (cat) {
        'weird' => _r.weird,
        'script' => _r.script,
        'lang' => _r.language,
        _ => _r.old,
      };

  void _reanalyse() => setState(() {
        _r = analyseForTidy(oldMonths: _months);
        _selectAll();
      });

  Future<void> _deepScan() async {
    setState(() {
      _scanning = true;
      _progress = 0;
    });
    await store.deepScan(progress: (d, t) {
      if (mounted) setState(() => _progress = t == 0 ? 1 : d / t);
    });
    if (!mounted) return;
    setState(() => _scanning = false);
    _reanalyse();
  }

  Future<void> _trash(String cat) async {
    final keys = _sel[cat]!.toList();
    if (keys.isEmpty) return;
    await store.trashAll(keys);
    if (!mounted) return;
    _reanalyse();
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      behavior: SnackBarBehavior.floating,
      content: Text('${keys.length} conversation${keys.length > 1 ? 's' : ''} dans la corbeille'),
      action: SnackBarAction(
        label: 'Annuler',
        onPressed: () async {
          await store.restoreAll(keys);
          _reanalyse();
        },
      ),
    ));
  }

  Future<void> _ignore(String cat) async {
    final keys = _sel[cat]!.toList();
    if (keys.isEmpty) return;
    await store.dismissAll(keys.map((k) => 'tidy:$cat:$k'));
    _reanalyse();
  }

  Future<void> _deletePhone() async {
    final ids = _phoneSel.toList();
    if (ids.isEmpty) return;
    final ok = await confirm(
      context,
      'Supprimer ${ids.length} contact${ids.length > 1 ? 's' : ''} du téléphone ?',
      'Ils seront aussi supprimés de Google Contacts, sur tous tes appareils. Cette action est définitive.',
      ok: 'Supprimer',
      danger: true,
    );
    if (!ok) return;
    final n = await DeviceContacts.deleteFromPhone(ids);
    if (!mounted) return;
    setState(_phoneSel.clear);
    toast(context, n == 0 ? 'Suppression impossible' : '$n contact${n > 1 ? 's' : ''} supprimé${n > 1 ? 's' : ''}');
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final found = _cats.fold<int>(0, (s, c) => s + _items(c.id).length);
    final phone = DeviceContacts.unlinked.where((c) => c.id != null).toList();
    return Scaffold(
      backgroundColor: scheme.surfaceContainerLowest,
      appBar: AppBar(title: const Text('Faire le tri'), backgroundColor: scheme.surfaceContainerLowest),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 32), children: [
        Text(
          found == 0
              ? 'J\'ai analysé tes ${_r.analysed} conversations : rien à trier pour l\'instant.'
              : 'J\'ai analysé tes ${_r.analysed} conversations et je te propose $found tri${found > 1 ? 's' : ''}. '
                  'Tout part dans la corbeille, d\'où tu peux toujours récupérer une conversation.',
          style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 15),
        ),
        const SizedBox(height: 10),
        if (_scanning)
          Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Lecture de l\'historique…'),
            const SizedBox(height: 6),
            LinearProgressIndicator(value: _progress),
          ])
        else
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: _deepScan,
              icon: const Icon(Icons.manage_search),
              label: const Text('Analyser plus en profondeur'),
            ),
          ),
        const SizedBox(height: 6),
        for (final c in _cats) _section(context, c),
        if (DeviceContacts.available) _phoneSection(context, phone),
      ]),
    );
  }

  Widget _box(BuildContext context, List<Widget> children) => Container(
        margin: const EdgeInsets.only(bottom: 12),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surface,
          borderRadius: BorderRadius.circular(14),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
      );

  Widget _header(BuildContext context, String id, String title, int count, IconData icon, Color color) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    final open = _open == id;
    return ListTile(
      leading: Container(
        width: 34,
        height: 34,
        decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(8)),
        child: Icon(icon, color: Colors.white, size: 20),
      ),
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        Text('$count', style: TextStyle(color: muted, fontSize: 16)),
        Icon(open ? Icons.expand_less : Icons.expand_more, color: muted),
      ]),
      onTap: count == 0 ? null : () => setState(() => _open = open ? null : id),
    );
  }

  Widget _section(BuildContext context, _Cat cat) {
    final items = _items(cat.id);
    final sel = _sel[cat.id]!;
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return _box(context, [
      _header(context, cat.id, cat.title, items.length, cat.icon, cat.color),
      if (_open == cat.id) ...[
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
          child: Text(cat.help, style: TextStyle(color: muted, fontSize: 13)),
        ),
        if (cat.id == 'old')
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Wrap(spacing: 6, children: [
              for (final m in const [6, 12, 24])
                ChoiceChip(
                  label: Text(m == 6 ? 'Plus de 6 mois' : m == 12 ? 'Plus d\'1 an' : 'Plus de 2 ans'),
                  selected: _months == m,
                  onSelected: (_) {
                    _months = m;
                    _reanalyse();
                  },
                ),
            ]),
          ),
        CheckboxListTile(
          dense: true,
          value: sel.length == items.length,
          tristate: false,
          title: Text(sel.length == items.length ? 'Tout désélectionner' : 'Tout sélectionner'),
          onChanged: (v) => setState(() {
            sel.clear();
            if (v == true) sel.addAll(items.map((i) => i.contact.key));
          }),
        ),
        const Divider(height: 1),
        for (final i in items)
          CheckboxListTile(
            value: sel.contains(i.contact.key),
            onChanged: (v) => setState(() => v == true ? sel.add(i.contact.key) : sel.remove(i.contact.key)),
            secondary: ContactAvatar(contact: i.contact, radius: 18),
            title: Text(i.contact.name, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text(i.detail, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
          child: Row(children: [
            Expanded(
              child: OutlinedButton(
                onPressed: sel.isEmpty ? null : () => _ignore(cat.id),
                child: Text('Garder (${sel.length})'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: FilledButton.icon(
                onPressed: sel.isEmpty ? null : () => _trash(cat.id),
                icon: const Icon(Icons.delete_outline, size: 18),
                label: Text('Corbeille (${sel.length})'),
              ),
            ),
          ]),
        ),
      ],
    ]);
  }

  Widget _phoneSection(BuildContext context, List<fc.Contact> phone) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return _box(context, [
      _header(context, 'phone', 'Contacts jamais utilisés', phone.length, Icons.person_off_outlined, const Color(0xFFFF3B30)),
      if (!_phoneLoaded)
        const Padding(padding: EdgeInsets.all(12), child: LinearProgressIndicator())
      else if (_open == 'phone') ...[
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Text(
              'Contacts de ton téléphone avec qui tu n\'as aucune conversation sur tes messageries. '
              'Coche ceux à supprimer : ils seront aussi retirés de Google Contacts, après confirmation.',
              style: TextStyle(color: muted, fontSize: 13)),
        ),
        CheckboxListTile(
          dense: true,
          value: _phoneSel.length == phone.length,
          title: Text(_phoneSel.length == phone.length ? 'Tout désélectionner' : 'Tout sélectionner'),
          onChanged: (v) => setState(() {
            _phoneSel.clear();
            if (v == true) _phoneSel.addAll(phone.map((c) => c.id!));
          }),
        ),
        const Divider(height: 1),
        for (final c in phone)
          CheckboxListTile(
            value: _phoneSel.contains(c.id),
            onChanged: (v) => setState(() => v == true ? _phoneSel.add(c.id!) : _phoneSel.remove(c.id)),
            secondary: PlainAvatar(name: c.displayName ?? '?', radius: 18),
            title: Text(c.displayName ?? 'Sans nom', maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: c.phones.isEmpty ? null : Text(c.phones.first.number),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
          child: FilledButton.icon(
            style: FilledButton.styleFrom(backgroundColor: Theme.of(context).colorScheme.error),
            onPressed: _phoneSel.isEmpty ? null : _deletePhone,
            icon: const Icon(Icons.delete_forever_outlined, size: 18),
            label: Text('Supprimer du téléphone (${_phoneSel.length})'),
          ),
        ),
      ],
    ]);
  }
}
