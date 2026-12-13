import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../common/widgets.dart';
import '../chat/checklist.dart' show checklistText;
import '../share/share_in.dart';
import 'cloud_page.dart' show askName, CloudTrashPage;
import 'cloud_store.dart';

/// Onglet « Listes » : courses, choses à faire, valise… rangées sur le serveur de la maison,
/// les mêmes sur le téléphone et le PC. Une liste s'envoie aussi en message (cases à cocher).
class ListsPage extends StatefulWidget {
  final PreferredSizeWidget? selector;
  final Widget? leading;
  final String title;
  const ListsPage({super.key, this.selector, this.leading, this.title = 'Listes'});
  @override
  State<ListsPage> createState() => _ListsPageState();
}

const _emojis = ['🛒', '✅', '🧳', '🎁', '🏠', '💼', '🍽️', '📚', '💊', '🔧', '🎉', '⭐'];

class _ListsPageState extends State<ListsPage> {
  @override
  void initState() {
    super.initState();
    unawaited(cloud.refresh());
  }

  Future<void> _new() async {
    final title = await askName(context, 'Nouvelle liste', '', ok: 'Créer');
    if (title == null || !mounted) return;
    final lower = title.toLowerCase();
    final emoji = lower.contains('course') ? '🛒' : lower.contains('valise') ? '🧳' : lower.contains('cadeau') ? '🎁' : '';
    try {
      final l = await cloud.newList(title, emoji: emoji);
      if (mounted) await Navigator.of(context).push(MaterialPageRoute(builder: (_) => ListPage(list: l)));
    } catch (_) {
      if (mounted) toast(context, 'Liste non créée (connexion ?). Réessaie.');
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: cloud,
      builder: (context, _) {
        final scheme = Theme.of(context).colorScheme;
        final lists = cloud.activeLists;
        return Scaffold(
          appBar: AppBar(
            leading: widget.leading,
            title: Text(widget.title, style: const TextStyle(fontWeight: FontWeight.w700)),
            bottom: widget.selector,
            actions: [
              if (cloud.trashedLists.isNotEmpty)
                IconButton(
                  tooltip: 'Corbeille',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const CloudTrashPage())),
                ),
            ],
          ),
          floatingActionButton: FloatingActionButton.extended(
            heroTag: 'lists-add',
            onPressed: _new,
            icon: const Icon(Icons.add),
            label: const Text('Nouvelle liste'),
          ),
          body: RefreshIndicator(
            onRefresh: cloud.refresh,
            child: cloud.loading && !cloud.loaded
                ? const Center(child: CircularProgressIndicator())
                : lists.isEmpty
                    ? ListView(children: [
                        const SizedBox(height: 80),
                        Icon(Icons.checklist_rounded, size: 64, color: scheme.outline),
                        const SizedBox(height: 12),
                        const Text('Aucune liste', textAlign: TextAlign.center, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
                        const SizedBox(height: 6),
                        Text('Courses, choses à faire, valise…\nTout reste chez toi, sur ton serveur.',
                            textAlign: TextAlign.center, style: TextStyle(color: scheme.onSurfaceVariant)),
                      ])
                    : ListView(padding: const EdgeInsets.fromLTRB(12, 8, 12, 96), children: [
                        if (cloud.error != null)
                          Padding(
                            padding: const EdgeInsets.all(8),
                            child: Text(cloud.error!, style: TextStyle(color: scheme.error, fontSize: 13)),
                          ),
                        for (final l in lists) _ListCard(list: l),
                      ]),
          ),
        );
      },
    );
  }
}

class _ListCard extends StatelessWidget {
  final CloudList list;
  const _ListCard({required this.list});
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final n = list.items.length;
    final done = list.doneCount;
    final left = list.items.where((e) => !e.done).take(3).map((e) => e.text).join(', ');
    return Card(
      elevation: 0,
      color: scheme.surfaceContainerHighest.withValues(alpha: 0.6),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      margin: const EdgeInsets.only(bottom: 10),
      child: ListTile(
        contentPadding: const EdgeInsets.fromLTRB(16, 6, 12, 6),
        leading: CircleAvatar(
          backgroundColor: scheme.primaryContainer,
          child: list.emoji.isNotEmpty
              ? Text(list.emoji, style: const TextStyle(fontSize: 20))
              : Icon(Icons.checklist_rounded, color: scheme.onPrimaryContainer),
        ),
        title: Text(list.title, style: const TextStyle(fontWeight: FontWeight.w600)),
        subtitle: Text(n == 0 ? 'Vide' : (left.isEmpty ? 'Tout est coché 🎉' : left), maxLines: 1, overflow: TextOverflow.ellipsis),
        trailing: n == 0
            ? null
            : Text('$done / $n', style: TextStyle(color: scheme.onSurfaceVariant, fontWeight: FontWeight.w600)),
        onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ListPage(list: list))),
      ),
    );
  }
}

/// Une liste : on coche d'un doigt, on ajoute en tapant puis Entrée, on réordonne en glissant la poignée.
/// Les cases cochées descendent en bas (repliables). Tout est enregistré tout seul.
class ListPage extends StatefulWidget {
  final CloudList list;
  const ListPage({super.key, required this.list});
  @override
  State<ListPage> createState() => _ListPageState();
}

class _ListPageState extends State<ListPage> {
  final _add = TextEditingController();
  final _addFocus = FocusNode();
  final Map<ListEntry, TextEditingController> _ctrl = {};
  bool _showDone = true;

  CloudList get l => cloud.lists[widget.list.id] ?? widget.list;

  @override
  void dispose() {
    unawaited(cloud.flushLists());
    _add.dispose();
    _addFocus.dispose();
    for (final c in _ctrl.values) {
      c.dispose();
    }
    super.dispose();
  }

  TextEditingController _c(ListEntry e) => _ctrl.putIfAbsent(e, () => TextEditingController(text: e.text));

  void _changed() {
    cloud.listChanged(l);
    setState(() {});
  }

  void _addItem(String v) {
    // plusieurs lignes collées d'un coup : une case chacune
    final parts = v.split('\n').map((s) => s.replaceFirst(RegExp(r'^\s*([-*•]|☐|☑|\d+[.)])\s*'), '').trim()).where((s) => s.isNotEmpty);
    if (parts.isEmpty) return;
    l.items.addAll(parts.map(ListEntry.new));
    _add.clear();
    _changed();
    _addFocus.requestFocus();
  }

  Future<void> _menu(String v) async {
    switch (v) {
      case 'rename':
        final t = await askName(context, 'Nom de la liste', l.title, ok: 'Renommer');
        if (t != null) {
          l.title = t;
          _changed();
        }
      case 'emoji':
        final e = await showModalBottomSheet<String>(
          context: context,
          showDragHandle: true,
          builder: (ctx) => SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: Wrap(spacing: 8, runSpacing: 8, alignment: WrapAlignment.center, children: [
                for (final e in ['', ..._emojis])
                  InkWell(
                    borderRadius: BorderRadius.circular(24),
                    onTap: () => Navigator.pop(ctx, e),
                    child: CircleAvatar(
                      radius: 24,
                      child: e.isEmpty ? const Icon(Icons.block) : Text(e, style: const TextStyle(fontSize: 24)),
                    ),
                  ),
              ]),
            ),
          ),
        );
        if (e != null) {
          l.emoji = e;
          _changed();
        }
      case 'send':
        await Navigator.of(context).push(MaterialPageRoute(
            builder: (_) => ShareInPage(payload: SharedPayload(text: checklistText(l.title, [for (final e in l.items) (e.text, e.done)])))));
      case 'copy':
        await Clipboard.setData(ClipboardData(text: checklistText(l.title, [for (final e in l.items) (e.text, e.done)])));
        if (mounted) toast(context, 'Liste copiée');
      case 'uncheck':
        for (final e in l.items) {
          e.done = false;
        }
        _changed();
      case 'clear':
        l.items.removeWhere((e) => e.done);
        _changed();
      case 'trash':
        try {
          await cloud.trashList(l);
          if (mounted) Navigator.of(context).pop();
        } catch (_) {
          if (mounted) toast(context, 'Pas fait (connexion ?). Réessaie.');
        }
    }
  }

  Widget _row(ListEntry e, {int? index}) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      key: ObjectKey(e),
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Row(children: [
        IconButton(
          tooltip: e.done ? 'Décocher' : 'Cocher',
          onPressed: () {
            HapticFeedback.selectionClick();
            e.done = !e.done;
            _changed();
          },
          icon: Icon(e.done ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
              color: e.done ? scheme.primary : scheme.outline, size: 26),
        ),
        Expanded(
          child: TextField(
            controller: _c(e),
            textCapitalization: TextCapitalization.sentences,
            style: e.done ? TextStyle(color: scheme.onSurfaceVariant, decoration: TextDecoration.lineThrough) : null,
            decoration: const InputDecoration(border: InputBorder.none, isDense: true),
            onChanged: (v) {
              e.text = v;
              cloud.listChanged(l);
            },
            onSubmitted: (_) => _addFocus.requestFocus(),
          ),
        ),
        IconButton(
          tooltip: 'Retirer',
          icon: Icon(Icons.close, size: 18, color: scheme.outline),
          onPressed: () {
            l.items.remove(e);
            _ctrl.remove(e)?.dispose();
            _changed();
          },
        ),
        if (index != null)
          ReorderableDragStartListener(
            index: index,
            child: Padding(padding: const EdgeInsets.all(8), child: Icon(Icons.drag_handle_rounded, color: scheme.outline)),
          ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final todo = l.items.where((e) => !e.done).toList();
    final done = l.items.where((e) => e.done).toList();
    return Scaffold(
      appBar: AppBar(
        title: Text(l.emoji.isEmpty ? l.title : '${l.emoji}  ${l.title}'),
        actions: [
          IconButton(tooltip: 'Envoyer dans une conversation', icon: const Icon(Icons.send_outlined), onPressed: () => _menu('send')),
          PopupMenuButton<String>(
            tooltip: 'Plus',
            onSelected: _menu,
            itemBuilder: (_) => [
              const PopupMenuItem(value: 'rename', child: Text('Renommer')),
              const PopupMenuItem(value: 'emoji', child: Text('Choisir une icône')),
              const PopupMenuItem(value: 'copy', child: Text('Copier en texte')),
              if (done.isNotEmpty) const PopupMenuItem(value: 'uncheck', child: Text('Tout décocher')),
              if (done.isNotEmpty) const PopupMenuItem(value: 'clear', child: Text('Retirer les cochés')),
              const PopupMenuItem(value: 'trash', child: Text('Mettre à la corbeille')),
            ],
          ),
        ],
      ),
      body: Column(children: [
        Expanded(
          child: ReorderableListView.builder(
            buildDefaultDragHandles: false,
            padding: const EdgeInsets.only(top: 4, bottom: 24),
            itemCount: todo.length,
            onReorderItem: (from, to) {
              final moved = todo.removeAt(from);
              todo.insert(to, moved);
              l.items
                ..clear()
                ..addAll([...todo, ...done]);
              _changed();
            },
            itemBuilder: (_, i) => _row(todo[i], index: i),
            footer: done.isEmpty
                ? null
                : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    InkWell(
                      onTap: () => setState(() => _showDone = !_showDone),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                        child: Row(children: [
                          Text('Cochés (${done.length})',
                              style: TextStyle(fontWeight: FontWeight.w600, color: scheme.onSurfaceVariant)),
                          Icon(_showDone ? Icons.expand_less : Icons.expand_more, color: scheme.onSurfaceVariant),
                        ]),
                      ),
                    ),
                    if (_showDone) for (final e in done) _row(e),
                  ]),
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
            child: TextField(
              controller: _add,
              focusNode: _addFocus,
              autofocus: l.items.isEmpty,
              textCapitalization: TextCapitalization.sentences,
              textInputAction: TextInputAction.done,
              onSubmitted: _addItem,
              onChanged: (v) {
                if (v.contains('\n')) _addItem(v);
              },
              decoration: InputDecoration(
                hintText: 'Ajouter…',
                prefixIcon: const Icon(Icons.add),
                suffixIcon: IconButton(icon: const Icon(Icons.keyboard_return), onPressed: () => _addItem(_add.text)),
                filled: true,
                isDense: true,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide.none),
              ),
            ),
          ),
        ),
      ]),
    );
  }
}
