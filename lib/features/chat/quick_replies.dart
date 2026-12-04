import 'package:flutter/material.dart';

import '../notifications/watch.dart';

/// Réponses rapides personnalisées : proposées au-dessus du clavier (champ vide) et sous « Répondre »
/// dans les notifications (téléphone et montre). Une seule liste, modifiable ici.
class QuickReplies {
  static List<String> cache = WatchSupport.defaults;
  static Future<List<String>> load() async => cache = await WatchSupport.quickReplies(all: true);
  static Future<void> save(List<String> l) async {
    cache = l;
    await WatchSupport.saveQuickReplies(l);
  }
}

class QuickRepliesPage extends StatefulWidget {
  const QuickRepliesPage({super.key});
  @override
  State<QuickRepliesPage> createState() => _QuickRepliesPageState();
}

class _QuickRepliesPageState extends State<QuickRepliesPage> {
  List<String> _l = [];

  @override
  void initState() {
    super.initState();
    QuickReplies.load().then((l) {
      if (mounted) setState(() => _l = [...l]);
    });
  }

  Future<void> _save() => QuickReplies.save(_l);

  Future<void> _edit([int? i]) async {
    final c = TextEditingController(text: i == null ? '' : _l[i]);
    final v = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(i == null ? 'Nouvelle réponse rapide' : 'Modifier'),
        content: TextField(
          controller: c,
          autofocus: true,
          maxLines: 3,
          minLines: 1,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(hintText: 'Ex. : Je suis en réunion, je te rappelle'),
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text), child: const Text('OK')),
        ],
      ),
    );
    final t = v?.trim() ?? '';
    if (t.isEmpty) return;
    if (mounted) setState(() => i == null ? _l.add(t) : _l[i] = t);
    await _save();
  }

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return Scaffold(
      appBar: AppBar(title: const Text('Réponses rapides')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _edit(),
        icon: const Icon(Icons.add),
        label: const Text('Ajouter'),
      ),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Text(
            'Touche une réponse au-dessus du clavier pour l\'écrire d\'un coup. Les 8 premières sont aussi proposées '
            'sous « Répondre » dans les notifications. Glisse ☰ pour changer l\'ordre.',
            style: TextStyle(color: muted),
          ),
        ),
        Expanded(
          child: ReorderableListView(
            padding: const EdgeInsets.only(bottom: 96),
            onReorder: (a, b) {
              if (mounted) setState(() {
                if (b > a) b--;
                _l.insert(b, _l.removeAt(a));
              });
              _save();
            },
            children: [
              for (final (i, t) in _l.indexed)
                ListTile(
                  key: ValueKey('$i|$t'),
                  leading: ReorderableDragStartListener(index: i, child: const Icon(Icons.drag_handle)),
                  title: Text(t),
                  onTap: () => _edit(i),
                  trailing: IconButton(
                    tooltip: 'Supprimer',
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () {
                      if (mounted) setState(() => _l.removeAt(i));
                      _save();
                    },
                  ),
                ),
            ],
          ),
        ),
      ]),
    );
  }
}
