import 'package:flutter/material.dart';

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
  String? _open = 'phone';
  bool _scanning = false;
  double _progress = 0;
  bool _phoneLoaded = false;

  @override
  void initState() {
    super.initState();
    _selectAll();
    _loadPhone();
  }

  bool _phoneAllowed = true;

  Future<void> _loadPhone({bool ask = false}) async {
    if (!DeviceContacts.available) return;
    setState(() => _phoneLoaded = false);
    var ok = await DeviceContacts.hasPermission();
    if (!ok && ask) ok = await DeviceContacts.requestPermission();
    // toujours relire : la liste du téléphone a pu changer depuis le démarrage
    if (ok) await DeviceContacts.sync();
    if (!mounted) return;
    setState(() {
      _phoneAllowed = ok;
      _phoneLoaded = true;
    });
  }

  /// Contacts du téléphone à proposer : jamais utilisés, puis sans message depuis longtemps.
  List<(String, String, String)> _phoneEntries() {
    final limit = DateTime.now().subtract(Duration(days: _months * 30)).millisecondsSinceEpoch;
    final out = <(String, String, String)>[];
    for (final c in DeviceContacts.unlinked) {
      if (c.id == null || store.isDismissed('tidy:phone:${c.id}')) continue;
      final num = c.phones.isEmpty ? 'Sans numéro' : c.phones.first.number;
      out.add((c.id!, c.displayName ?? 'Sans nom', 'Aucune conversation · $num'));
    }
    final old = <(String, String, String, int)>[];
    DeviceContacts.linked.forEach((id, key) {
      if (store.isDismissed('tidy:phone:$id') || store.isFavorite(key) || store.data.exceptions.contains(key)) return;
      final c = store.contactByKey(key);
      if (c == null || c.lastTs == 0 || c.lastTs >= limit) return;
      old.add((id, c.name, 'Dernier message ${ago(c.lastTs)}', c.lastTs));
    });
    old.sort((a, b) => a.$4.compareTo(b.$4));
    out.addAll([for (final o in old) (o.$1, o.$2, o.$3)]);
    return out;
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
    final phone = _phoneEntries();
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
        if (DeviceContacts.available) _phoneSection(context, phone),
        for (final c in _cats) _section(context, c),
      ]),
    );
  }

  // Material : l'effet du toucher reste visible sur les lignes
  Widget _box(BuildContext context, List<Widget> children) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Material(
          color: Theme.of(context).colorScheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(14),
          clipBehavior: Clip.antiAlias,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
        ),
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

  Widget _phoneSection(BuildContext context, List<(String, String, String)> phone) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return _box(context, [
      _header(context, 'phone', 'Vieux contacts du téléphone', phone.length, Icons.person_off_outlined,
          const Color(0xFFFF3B30)),
      if (!_phoneLoaded)
        const Padding(padding: EdgeInsets.fromLTRB(16, 0, 16, 14), child: LinearProgressIndicator())
      else if (!_phoneAllowed)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Pour trier tes contacts, Messagerie doit pouvoir lire le carnet de ton téléphone.',
                style: TextStyle(color: muted, fontSize: 13)),
            const SizedBox(height: 8),
            FilledButton.tonal(onPressed: () => _loadPhone(ask: true), child: const Text('Autoriser l\'accès aux contacts')),
          ]),
        )
      else if (phone.isEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
          child: Text(
              DeviceContacts.lastRead <= 0
                  ? 'Aucun contact lu dans ton téléphone. Touche « Relire » pour réessayer.'
                  : '${DeviceContacts.lastRead} contacts lus : tous ont une conversation récente.',
              style: TextStyle(color: muted, fontSize: 13)),
        )
      else if (_open == 'phone') ...[
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Text(
              'Sur ${DeviceContacts.lastRead} contacts de ton téléphone : ceux avec qui tu n\'as aucune conversation, '
              'puis ceux sans message depuis plus de $_months mois. Coche ceux à supprimer : ils seront aussi retirés '
              'de Google Contacts, après confirmation.',
              style: TextStyle(color: muted, fontSize: 13)),
        ),
        CheckboxListTile(
          dense: true,
          value: _phoneSel.length == phone.length,
          title: Text(_phoneSel.length == phone.length ? 'Tout désélectionner' : 'Tout sélectionner'),
          onChanged: (v) => setState(() {
            _phoneSel.clear();
            if (v == true) _phoneSel.addAll(phone.map((c) => c.$1));
          }),
        ),
        const Divider(height: 1),
        for (final (id, name, detail) in phone)
          CheckboxListTile(
            value: _phoneSel.contains(id),
            onChanged: (v) => setState(() => v == true ? _phoneSel.add(id) : _phoneSel.remove(id)),
            secondary: PlainAvatar(name: name, radius: 18),
            title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text(detail, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
          child: Row(children: [
            Expanded(
              child: OutlinedButton(
                onPressed: _phoneSel.isEmpty
                    ? null
                    : () async {
                        await store.dismissAll(_phoneSel.map((id) => 'tidy:phone:$id'));
                        if (mounted) setState(_phoneSel.clear);
                      },
                child: Text('Garder (${_phoneSel.length})'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: FilledButton(
                style: FilledButton.styleFrom(backgroundColor: Theme.of(context).colorScheme.error),
                onPressed: _phoneSel.isEmpty ? null : _deletePhone,
                child: Text('Supprimer (${_phoneSel.length})'),
              ),
            ),
          ]),
        ),
      ],
      if (_phoneLoaded && _phoneAllowed)
        Align(
          alignment: Alignment.centerRight,
          child: TextButton(onPressed: _loadPhone, child: const Text('Relire le téléphone')),
        ),
    ]);
  }
}
