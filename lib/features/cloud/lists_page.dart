import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/app.dart';
import '../common/widgets.dart';
import '../chat/checklist.dart' show checklistText;
import '../share/share_in.dart';
import 'cloud_page.dart' show askName, CloudTrashPage;
import 'cloud_store.dart';
import 'photo_list.dart';
import 'shared_list_pages.dart';
import '../media/images.dart' show GalleryPage;
import 'package:image_picker/image_picker.dart' show XFile;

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
  bool _reorder = false; // appui long → Déplacer : on glisse les listes

  /// Appui long sur une liste : renommer, déplacer, supprimer.
  Future<void> _actions(CloudList l) async {
    final v = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) {
        final red = Theme.of(ctx).colorScheme.error;
        return SafeArea(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text(l.title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
            ),
            ListTile(
                leading: Icon(l.isShared ? Icons.group_outlined : Icons.group_add_outlined),
                title: Text(l.isShared ? 'Personnes' : 'Partager'),
                subtitle: Text(l.isShared ? 'Voir, ajouter ou retirer des personnes' : 'Avec des personnes qui ont l\'appli'),
                onTap: () => Navigator.pop(ctx, 'share')),
            ListTile(leading: const Icon(Icons.edit_outlined), title: const Text('Renommer'), onTap: () => Navigator.pop(ctx, 'rename')),
            ListTile(
                leading: const Icon(Icons.swap_vert_rounded),
                title: const Text('Déplacer'),
                subtitle: const Text('Changer l\'ordre des listes'),
                onTap: () => Navigator.pop(ctx, 'move')),
            ListTile(
              leading: Icon(l.isShared ? Icons.logout : Icons.delete_outline, color: red),
              title: Text(l.isShared ? 'Quitter la liste' : 'Supprimer', style: TextStyle(color: red)),
              onTap: () => Navigator.pop(ctx, 'delete'),
            ),
          ]),
        );
      },
    );
    if (v == null || !mounted) return;
    try {
      switch (v) {
        case 'rename':
          final t = await askName(context, 'Nom de la liste', l.title, ok: 'Renommer');
          if (t != null) {
            l.title = t;
            cloud.listChanged(l);
          }
        case 'share':
          await Navigator.of(context).push(MaterialPageRoute(builder: (_) => ShareListPage(list: l)));
        case 'move':
          setState(() => _reorder = true);
        case 'delete' when l.isShared:
          if (await confirmLeaveList(context, l) == true) await cloud.leaveShared(l);
        case 'delete':
          await cloud.trashList(l);
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              behavior: SnackBarBehavior.floating,
              content: Text('« ${l.title} » supprimée'),
              action: SnackBarAction(label: 'Annuler', onPressed: () => cloud.restoreList(l)),
            ));
          }
      }
    } catch (_) {
      if (mounted) toast(context, 'Pas fait (connexion ?). Réessaie.');
    }
  }

  @override
  void initState() {
    super.initState();
    unawaited(cloud.refresh());
  }

  static String _emojiFor(String title) {
    final lower = title.toLowerCase();
    return lower.contains('course') ? '🛒' : lower.contains('valise') ? '🧳' : lower.contains('cadeau') ? '🎁' : '';
  }

  /// Nouvelle liste : à la main, ou lue sur une photo (la liste du frigo), toujours vérifiée avant.
  Future<void> _new() async {
    var how = 'hand';
    if (photoListSupported) {
      final v = await showModalBottomSheet<String>(
        context: context,
        showDragHandle: true,
        builder: (ctx) => SafeArea(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text('Nouvelle liste', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
            ),
            ListTile(
              leading: const Icon(Icons.edit_note_rounded),
              title: const Text('Écrire la liste'),
              onTap: () => Navigator.pop(ctx, 'hand'),
            ),
            ListTile(
              leading: const Icon(Icons.document_scanner_outlined),
              title: const Text('Prendre en photo une liste écrite'),
              subtitle: const Text('Celle du frigo : elle devient une liste à cocher'),
              onTap: () => Navigator.pop(ctx, 'camera'),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('À partir d\'une photo de la galerie'),
              onTap: () => Navigator.pop(ctx, 'gallery'),
            ),
          ]),
        ),
      );
      if (v == null || !mounted) return;
      how = v;
    }
    if (how == 'hand') {
      final title = await askName(context, 'Nouvelle liste', '', ok: 'Créer');
      if (title == null || !mounted) return;
      return _create(title);
    }
    final read = await readListPhoto(context, camera: how == 'camera');
    if (read == null || !mounted) return;
    final res = await Navigator.of(context).push<(String, List<String>)>(
        MaterialPageRoute(
            fullscreenDialog: true,
            builder: (_) => OcrReviewPage(lines: read.$2, photo: read.$3, title: read.$1.isEmpty ? 'Courses' : read.$1)));
    if (res == null || !mounted) return;
    await _create(res.$1, items: res.$2, photo: read.$3);
  }

  Future<void> _create(String title, {List<String> items = const [], XFile? photo}) async {
    try {
      final l = await cloud.newList(title, emoji: _emojiFor(title), items: items, photo: photo);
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
              if (_reorder)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: FilledButton(onPressed: () => setState(() => _reorder = false), child: const Text('OK')),
                ),
              if (!_reorder && cloud.trashedLists.isNotEmpty)
                IconButton(
                  tooltip: 'Corbeille',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const CloudTrashPage())),
                ),
            ],
          ),
          floatingActionButton: _reorder ? null : FloatingActionButton.extended(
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
                    : _reorder
                        ? ReorderableListView(
                            padding: const EdgeInsets.fromLTRB(12, 8, 12, 96),
                            onReorderItem: (from, to) {
                              final l = [...lists];
                              l.insert(to, l.removeAt(from));
                              final messenger = ScaffoldMessenger.of(context);
                              cloud.reorderLists(l).catchError((_) {
                                messenger.showSnackBar(const SnackBar(content: Text('Ordre pas encore enregistré (connexion ?)')));
                              });
                            },
                            header: Padding(
                              padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                              child: Text('Glisse les listes pour changer leur ordre, puis OK.',
                                  style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13)),
                            ),
                            children: [for (final l in lists) _ListCard(key: ValueKey(l.id), list: l, moving: true)],
                          )
                        : ListView(padding: const EdgeInsets.fromLTRB(12, 8, 12, 96), children: [
                        if (cloud.error != null)
                          Padding(
                            padding: const EdgeInsets.all(8),
                            child: Text(cloud.error!, style: TextStyle(color: scheme.error, fontSize: 13)),
                          ),
                        for (final l in lists) _ListCard(list: l, onLongPress: () => _actions(l)),
                      ]),
          ),
        );
      },
    );
  }
}

class _ListCard extends StatelessWidget {
  /// « Avec Marie, Jean » (les autres personnes de la liste partagée).
  static String _with(CloudList l) {
    final me = store.myUserId;
    final names = [
      for (final e in l.members.entries) if (e.key != me) e.value,
      for (final e in l.invited.entries) if (e.key != me) e.value,
    ];
    return names.isEmpty ? '' : 'Avec ${names.join(', ')}';
  }

  final CloudList list;
  final VoidCallback? onLongPress;
  final bool moving;
  const _ListCard({super.key, required this.list, this.onLongPress, this.moving = false});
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
        title: Row(children: [
          Flexible(child: Text(list.title, style: const TextStyle(fontWeight: FontWeight.w600), overflow: TextOverflow.ellipsis)),
          if (list.isShared) ...[
            const SizedBox(width: 6),
            Icon(Icons.group_outlined, size: 16, color: scheme.onSurfaceVariant),
          ],
          if (cloud.hasNews(list)) ...[
            const SizedBox(width: 6),
            Container(width: 8, height: 8, decoration: BoxDecoration(color: scheme.primary, shape: BoxShape.circle)),
          ],
        ]),
        subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (list.isShared && _with(list).isNotEmpty)
            Text(_with(list), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: scheme.primary)),
          Text(n == 0 ? 'Vide' : (left.isEmpty ? 'Tout est coché 🎉' : left), maxLines: 1, overflow: TextOverflow.ellipsis),
          if (n > 0)
            Padding(
              padding: const EdgeInsets.only(top: 6, right: 8),
              child: LinearProgressIndicator(value: done / n, minHeight: 4, borderRadius: BorderRadius.circular(2)),
            ),
        ]),
        trailing: moving
            ? const Icon(Icons.drag_handle_rounded)
            : n == 0
                ? null
                : Text('$done / $n', style: TextStyle(color: scheme.onSurfaceVariant, fontWeight: FontWeight.w600)),
        onTap: moving ? null : () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ListPage(list: list))),
        onLongPress: moving ? null : onLongPress,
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
  final Map<String, TextEditingController> _ctrl = {};
  bool _showDone = true;
  late String _id = widget.list.id; // change quand une liste privée devient partagée

  CloudList get l => cloud.listById(_id) ?? widget.list;

  @override
  void initState() {
    super.initState();
    cloud.addListener(_fromServer);
    cloud.openList = _id;
    unawaited(cloud.markSeen(l));
    unawaited(cloud.markNoticesRead(l));
  }

  /// Quelqu'un d'autre a changé un article : le texte affiché suit (hors de la construction de la page).
  void _fromServer() {
    for (final e in l.items) {
      final c = _ctrl[e.id];
      if (c != null && c.text != e.text) c.text = e.text;
    }
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    cloud.removeListener(_fromServer);
    if (cloud.openList == _id) cloud.openList = null;
    unawaited(cloud.flushLists());
    unawaited(cloud.markSeen(l));
    _add.dispose();
    _addFocus.dispose();
    for (final c in _ctrl.values) {
      c.dispose();
    }
    super.dispose();
  }

  TextEditingController _c(ListEntry e) => _ctrl.putIfAbsent(e.id, () => TextEditingController(text: e.text));

  void _changed() {
    cloud.listChanged(l);
    setState(() {});
  }

  void _addItem(String v) {
    // plusieurs lignes collées d'un coup : une case chacune
    final parts = v.split('\n').map((s) => s.replaceFirst(RegExp(r'^\s*([-*•]|☐|☑|\d+[.)])\s*'), '').trim()).where((s) => s.isNotEmpty);
    if (parts.isEmpty) return;
    cloud.entriesAdded(l, parts);
    _add.clear();
    setState(() {});
    _addFocus.requestFocus();
  }

  Future<void> _share() async {
    final id = await Navigator.of(context).push<String>(MaterialPageRoute(builder: (_) => ShareListPage(list: l)));
    if (!mounted || id == null) return;
    if (id.isEmpty) {
      Navigator.of(context).pop(); // j'ai quitté la liste
      return;
    }
    setState(() => _id = id);
    cloud.openList = id;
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
        cloud.uncheckAll(l);
        setState(() {});
      case 'clear':
        cloud.entriesRemoved(l, l.items.where((e) => e.done));
        setState(() {});
      case 'share':
        await _share();
      case 'history':
        await Navigator.of(context).push(MaterialPageRoute(builder: (_) => ListHistoryPage(list: l)));
      case 'trash':
        try {
          if (l.isShared) {
            if (await confirmLeaveList(context, l) != true) return;
            await cloud.leaveShared(l);
          } else {
            await cloud.trashList(l);
          }
          if (mounted) Navigator.of(context).pop();
        } catch (_) {
          if (mounted) toast(context, 'Pas fait (connexion ?). Réessaie.');
        }
    }
  }

  Widget _row(ListEntry e, {int? index}) {
    final scheme = Theme.of(context).colorScheme;
    final byline = entryByline(l, e, store.myUserId);
    return Padding(
      key: ValueKey(e.id),
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Row(children: [
        IconButton(
          tooltip: e.done ? 'Décocher' : 'Cocher',
          onPressed: () {
            HapticFeedback.selectionClick();
            cloud.entryToggled(l, e);
            setState(() {});
          },
          icon: Icon(e.done ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
              color: e.done ? scheme.primary : scheme.outline, size: 26),
        ),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            TextField(
              controller: _c(e),
              textCapitalization: TextCapitalization.sentences,
              style: e.done ? TextStyle(color: scheme.onSurfaceVariant, decoration: TextDecoration.lineThrough) : null,
              decoration: const InputDecoration(border: InputBorder.none, isDense: true),
              onChanged: (v) => cloud.entryEdited(l, e, v),
              onSubmitted: (_) => _addFocus.requestFocus(),
            ),
            if (byline != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(byline, style: TextStyle(fontSize: 11.5, color: e.done ? scheme.primary : scheme.onSurfaceVariant)),
              ),
          ]),
        ),
        IconButton(
          tooltip: 'Retirer',
          icon: Icon(Icons.close, size: 18, color: scheme.outline),
          onPressed: () {
            cloud.entriesRemoved(l, [e]);
            _ctrl.remove(e.id)?.dispose();
            setState(() {});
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
          if (l.photo != null)
            IconButton(
              tooltip: 'Voir la photo d\'origine',
              icon: const Icon(Icons.image_outlined),
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => GalleryPage(mxcs: [l.photo!]))),
            ),
          IconButton(
            tooltip: l.isShared ? 'Personnes de la liste' : 'Partager avec quelqu\'un',
            icon: Icon(l.isShared ? Icons.group_outlined : Icons.group_add_outlined),
            onPressed: _share,
          ),
          if (!l.isShared)
            IconButton(tooltip: 'Envoyer dans une conversation', icon: const Icon(Icons.send_outlined), onPressed: () => _menu('send')),
          PopupMenuButton<String>(
            tooltip: 'Plus',
            onSelected: _menu,
            itemBuilder: (_) => [
              if (l.isShared) const PopupMenuItem(value: 'history', child: Text('Historique (qui a fait quoi)')),
              if (l.isShared) const PopupMenuItem(value: 'send', child: Text('Envoyer dans une conversation')),
              const PopupMenuItem(value: 'rename', child: Text('Renommer')),
              const PopupMenuItem(value: 'emoji', child: Text('Choisir une icône')),
              const PopupMenuItem(value: 'copy', child: Text('Copier en texte')),
              if (done.isNotEmpty) const PopupMenuItem(value: 'uncheck', child: Text('Tout décocher')),
              if (done.isNotEmpty) const PopupMenuItem(value: 'clear', child: Text('Retirer les cochés')),
              PopupMenuItem(value: 'trash', child: Text(l.isShared ? 'Quitter la liste' : 'Mettre à la corbeille')),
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
              cloud.entryMoved(l, todo, from, to);
              setState(() {});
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
