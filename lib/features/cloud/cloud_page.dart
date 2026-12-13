import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/app.dart';
import '../common/widgets.dart';
import '../media/images.dart' show hasCamera;
import '../media/open_file.dart';
import '../media/save.dart';
import '../media/video_thumbs.dart';
import '../share/share_in.dart';
import 'cloud_store.dart';

/// Onglet « Cloud » : photos, vidéos, documents et dossiers, rangés sur le serveur de la maison.
/// Façon app Fichiers de l'iPhone : une grille claire, « + » pour ajouter, appui long pour le reste.
class CloudPage extends StatefulWidget {
  final String folder; // '' = racine
  final PreferredSizeWidget? selector;
  final Widget? leading;
  final String title;
  const CloudPage({super.key, this.folder = '', this.selector, this.leading, this.title = 'Cloud'});
  @override
  State<CloudPage> createState() => _CloudPageState();
}

class _CloudPageState extends State<CloudPage> {
  final _search = TextEditingController();
  bool get _root => widget.folder.isEmpty;

  @override
  void initState() {
    super.initState();
    if (!cloud.loaded || _root) unawaited(cloud.refresh());
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  String get _title => _root ? widget.title : (cloud.items[widget.folder]?.name ?? 'Dossier');

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: cloud,
      builder: (context, _) {
        final scheme = Theme.of(context).colorScheme;
        final q = AppStore.normalize(_search.text);
        final shown = q.isEmpty
            ? cloud.childrenOf(widget.folder)
            : (cloud.items.values.where((i) => cloud.isAlive(i) && AppStore.normalize(i.name).contains(q)).toList()
              ..sort((a, b) => b.added.compareTo(a.added)));
        final folders = shown.where((i) => i.isFolder).toList();
        final files = shown.where((i) => !i.isFolder).toList();
        return Scaffold(
          appBar: AppBar(
            leading: widget.leading,
            title: Text(_title, style: const TextStyle(fontWeight: FontWeight.w700)),
            bottom: widget.selector,
            actions: [
              PopupMenuButton<String>(
                tooltip: 'Plus',
                onSelected: (v) {
                  if (v == 'trash') Navigator.of(context).push(MaterialPageRoute(builder: (_) => const CloudTrashPage()));
                  if (v == 'refresh') cloud.refresh();
                  if (v == 'folder') _newFolder();
                },
                itemBuilder: (_) => [
                  const PopupMenuItem(
                      value: 'folder',
                      child: ListTile(contentPadding: EdgeInsets.zero, leading: Icon(Icons.create_new_folder_outlined), title: Text('Nouveau dossier'))),
                  PopupMenuItem(
                      value: 'trash',
                      child: ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(Icons.delete_outline),
                          title: Text(cloud.trash.isEmpty ? 'Corbeille' : 'Corbeille (${cloud.trash.length})'))),
                  const PopupMenuItem(
                      value: 'refresh',
                      child: ListTile(contentPadding: EdgeInsets.zero, leading: Icon(Icons.refresh), title: Text('Actualiser'))),
                ],
              ),
            ],
          ),
          floatingActionButton: FloatingActionButton(
            heroTag: 'cloud-add-${widget.folder}',
            tooltip: 'Ajouter',
            onPressed: _add,
            child: const Icon(Icons.add),
          ),
          body: RefreshIndicator(
            onRefresh: cloud.refresh,
            child: CustomScrollView(
              slivers: [
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                    child: TextField(
                      controller: _search,
                      onChanged: (_) => setState(() {}),
                      decoration: InputDecoration(
                        hintText: 'Rechercher dans le Cloud',
                        prefixIcon: const Icon(Icons.search),
                        suffixIcon: clearSearch(_search, onCleared: () => setState(() {})),
                        isDense: true,
                        filled: true,
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
                      ),
                    ),
                  ),
                ),
                if (_root) SliverToBoxAdapter(child: _SpaceBar(space: cloud.space)),
                if (cloud.error != null)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                      child: Text(cloud.error!, style: TextStyle(color: scheme.error, fontSize: 13)),
                    ),
                  ),
                for (final u in cloud.uploads)
                  SliverToBoxAdapter(
                    child: ListTile(
                      dense: true,
                      leading: u.error != null ? Icon(Icons.error_outline, color: scheme.error) : const Icon(Icons.cloud_upload_outlined),
                      title: Text(u.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle: u.error != null
                          ? Text(u.error!, style: TextStyle(color: scheme.error))
                          : LinearProgressIndicator(value: u.progress, borderRadius: BorderRadius.circular(4)),
                    ),
                  ),
                if (cloud.loading && !cloud.loaded)
                  const SliverFillRemaining(child: Center(child: CircularProgressIndicator()))
                else if (shown.isEmpty && cloud.uploads.isEmpty)
                  SliverFillRemaining(hasScrollBody: false, child: _Empty(searching: q.isNotEmpty, onAdd: _add))
                else ...[
                  if (folders.isNotEmpty)
                    SliverList.list(children: [
                      for (final f in folders)
                        ListTile(
                          leading: Icon(Icons.folder_rounded, color: scheme.primary, size: 32),
                          title: Text(f.name),
                          subtitle: q.isNotEmpty && f.parent.isNotEmpty ? Text(cloud.pathOf(f.parent)) : _folderInfo(f),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: () => _openFolder(f),
                          onLongPress: () => _actions(f),
                        ),
                    ]),
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 96),
                    sliver: SliverGrid(
                      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                          maxCrossAxisExtent: 140, mainAxisSpacing: 10, crossAxisSpacing: 10, childAspectRatio: 0.78),
                      delegate: SliverChildBuilderDelegate(
                        (context, i) => _FileTile(
                          item: files[i],
                          onTap: () => _open(files[i], files),
                          onLongPress: () => _actions(files[i]),
                        ),
                        childCount: files.length,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  Widget? _folderInfo(CloudItem f) {
    final n = cloud.childrenOf(f.id).length;
    if (n == 0) return const Text('Vide');
    return Text('$n élément${n > 1 ? 's' : ''} · ${formatSize(cloud.folderSize(f.id))}');
  }

  void _openFolder(CloudItem f) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => CloudPage(folder: f.id)));

  Future<void> _open(CloudItem it, List<CloudItem> siblings) async {
    if (it.mxc == null) return;
    final mime = mimeForName(it.name, it.mime);
    final photos = siblings.where((x) => x.isImage && x.mxc != null).toList();
    final i = photos.indexOf(it);
    await openMedia(context, it.mxc!, it.name, mime,
        gallery: i >= 0 ? [for (final p in photos) p.mxc!] : null, initial: i < 0 ? 0 : i);
  }

  // ---------- Ajouter ----------

  Future<void> _add() async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('Photos et vidéos'),
              onTap: () => Navigator.pop(ctx, 'media')),
          if (hasCamera)
            ListTile(
                leading: const Icon(Icons.photo_camera_outlined),
                title: const Text('Prendre une photo'),
                onTap: () => Navigator.pop(ctx, 'camera')),
          ListTile(
              leading: const Icon(Icons.insert_drive_file_outlined),
              title: const Text('Documents et fichiers'),
              onTap: () => Navigator.pop(ctx, 'files')),
          ListTile(
              leading: const Icon(Icons.create_new_folder_outlined),
              title: const Text('Nouveau dossier'),
              onTap: () => Navigator.pop(ctx, 'folder')),
        ]),
      ),
    );
    if (choice == null || !mounted) return;
    if (choice == 'folder') return _newFolder();
    List<XFile> files = [];
    try {
      if (choice == 'media') {
        try {
          files = await ImagePicker().pickMultipleMedia();
        } catch (_) {
          files = await ImagePicker().pickMultiImage();
        }
      } else if (choice == 'camera') {
        final f = await ImagePicker().pickImage(source: ImageSource.camera);
        if (f != null) files = [f];
      } else {
        final picked = await FilePicker.pickFiles(dialogTitle: 'Ajouter au Cloud');
        files = [for (final f in picked) f.xFile];
      }
    } catch (_) {
      if (mounted) toast(context, 'Impossible d\'ouvrir le sélecteur');
      return;
    }
    if (files.isEmpty) return;
    final err = await cloud.addFiles(files, widget.folder, mimeOf: (f) => mimeForName(f.name, f.mimeType));
    if (!mounted) return;
    if (err != null) {
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Pas ajouté'),
          content: Text(err),
          actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('OK'))],
        ),
      );
    } else {
      toast(context, files.length == 1 ? 'Ajouté au Cloud' : '${files.length} fichiers ajoutés au Cloud');
    }
  }

  Future<void> _newFolder() async {
    final name = await askName(context, 'Nouveau dossier', '', ok: 'Créer');
    if (name == null) return;
    try {
      await cloud.newFolder(name, widget.folder);
    } catch (_) {
      if (mounted) toast(context, 'Dossier non créé (connexion ?)');
    }
  }

  // ---------- Appui long ----------

  Future<void> _actions(CloudItem it) async {
    final links = cloud.linksAvailable && !it.isFolder;
    final v = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Text(it.name, textAlign: TextAlign.center, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
          ),
          if (!it.isFolder) ...[
            ListTile(
                leading: const Icon(Icons.send_outlined),
                title: const Text('Envoyer dans une conversation'),
                onTap: () => Navigator.pop(ctx, 'send')),
            if (links)
              ListTile(
                  leading: const Icon(Icons.link_rounded),
                  title: const Text('Lien de partage'),
                  subtitle: const Text('Pour quelqu\'un qui n\'a pas l\'appli'),
                  onTap: () => Navigator.pop(ctx, 'link')),
            if (!kIsWeb)
              ListTile(
                  leading: const Icon(Icons.download_rounded),
                  title: const Text('Enregistrer sur l\'appareil'),
                  onTap: () => Navigator.pop(ctx, 'save')),
          ],
          ListTile(leading: const Icon(Icons.edit_outlined), title: const Text('Renommer'), onTap: () => Navigator.pop(ctx, 'rename')),
          ListTile(
              leading: const Icon(Icons.drive_file_move_outline), title: const Text('Déplacer'), onTap: () => Navigator.pop(ctx, 'move')),
          ListTile(
            leading: Icon(Icons.delete_outline, color: Theme.of(ctx).colorScheme.error),
            title: Text('Mettre à la corbeille', style: TextStyle(color: Theme.of(ctx).colorScheme.error)),
            onTap: () => Navigator.pop(ctx, 'trash'),
          ),
        ]),
      ),
    );
    if (v == null || !mounted) return;
    try {
      switch (v) {
        case 'send':
          await Navigator.of(context).push(MaterialPageRoute(builder: (_) => ShareInPage(forward: _asMsg(it))));
        case 'link':
          await showShareLink(context, it);
        case 'save':
          await saveMedia(context, it.mxc!, it.name);
        case 'rename':
          final n = await askName(context, 'Renommer', it.name, ok: 'Renommer');
          if (n != null) await cloud.rename(it, n);
        case 'move':
          final dest = await pickFolder(context, exclude: it);
          if (dest != null) await cloud.move(it, dest);
        case 'trash':
          await cloud.toTrash(it);
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              behavior: SnackBarBehavior.floating,
              content: Text('« ${it.name} » mis à la corbeille'),
              action: SnackBarAction(label: 'Annuler', onPressed: () => cloud.restore(it)),
            ));
          }
      }
    } catch (_) {
      if (mounted) toast(context, 'Pas fait (connexion ?). Réessaie.');
    }
  }

  Msg _asMsg(CloudItem it) => Msg(
        eventId: 'cloud-${it.id}',
        roomId: '',
        sender: store.myUserId ?? '',
        ts: DateTime.now().millisecondsSinceEpoch,
        body: it.isImage ? it.name : '📎 ${it.name}',
        msgtype: it.isImage ? 'm.image' : (it.isVideo ? 'm.video' : 'm.file'),
        mxc: it.mxc,
        mimetype: it.mime,
        mine: true,
        width: it.w,
        height: it.h,
        thumb: it.thumb,
      );
}

/// Place utilisée, plafond du compte et état du disque de la maison, en une ligne.
class _SpaceBar extends StatelessWidget {
  final CloudSpace space;
  const _SpaceBar({required this.space});
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final ratio = space.quota == 0 ? 0.0 : (space.used / space.quota).clamp(0.0, 1.0);
    final warn = space.diskLow;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(
            child: Text('${formatSize(space.used)} utilisés sur ${formatSize(space.quota)}',
                style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant)),
          ),
          if (space.diskFree != null)
            Text('Maison : ${formatSize(space.diskFree!)} libres',
                style: TextStyle(fontSize: 12, color: warn ? Colors.orange.shade800 : scheme.onSurfaceVariant)),
        ]),
        const SizedBox(height: 6),
        LinearProgressIndicator(value: ratio, minHeight: 6, borderRadius: BorderRadius.circular(4)),
        if (warn)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              space.diskFull
                  ? 'Le disque de la maison a atteint sa marge de sécurité : les ajouts sont en pause. Vide la corbeille ou retire des fichiers.'
                  : 'Le disque de la maison se remplit. Les ajouts s\'arrêteront d\'eux-mêmes avant qu\'il soit plein.',
              style: TextStyle(fontSize: 12, color: Colors.orange.shade800),
            ),
          ),
      ]),
    );
  }
}

class _Empty extends StatelessWidget {
  final bool searching;
  final VoidCallback onAdd;
  const _Empty({required this.searching, required this.onAdd});
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(searching ? Icons.search_off : Icons.cloud_outlined, size: 64, color: scheme.outline),
          const SizedBox(height: 12),
          Text(searching ? 'Rien trouvé' : 'Ton Cloud est vide', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
          if (!searching) ...[
            const SizedBox(height: 6),
            Text('Photos, vidéos et documents, rangés chez toi, sur ton serveur.',
                textAlign: TextAlign.center, style: TextStyle(color: scheme.onSurfaceVariant)),
            const SizedBox(height: 16),
            FilledButton.icon(onPressed: onAdd, icon: const Icon(Icons.add), label: const Text('Ajouter')),
          ],
        ]),
      ),
    );
  }
}

/// Une case de la grille : aperçu (photo, image de la vidéo, icône du document), nom, taille.
class _FileTile extends StatelessWidget {
  final CloudItem item;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  const _FileTile({required this.item, required this.onTap, required this.onLongPress});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final icon = Container(
      color: scheme.surfaceContainerHighest,
      alignment: Alignment.center,
      child: Icon(_iconFor(item), size: 40, color: scheme.primary),
    );
    Widget preview;
    if (item.isImage && item.mxc != null) {
      preview = MxcImage(item.mxc!, thumbSize: 320, fallback: icon);
    } else if (item.isVideo && item.mxc != null) {
      preview = Stack(fit: StackFit.expand, children: [
        item.thumb != null
            ? MxcImage(item.thumb!, thumbSize: 320, fallback: icon)
            : VideoThumbImage(mxc: item.mxc!, mime: item.mime, fallback: icon),
        const Center(child: Icon(Icons.play_circle_fill_rounded, color: Colors.white70, size: 36)),
      ]);
    } else {
      preview = icon;
    }
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      onLongPress: onLongPress,
      onSecondaryTap: onLongPress, // clic droit sur PC
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Expanded(child: ClipRRect(borderRadius: BorderRadius.circular(12), child: preview)),
        const SizedBox(height: 4),
        Text(item.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13)),
        Text(formatSize(item.size), style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant)),
      ]),
    );
  }

  static IconData _iconFor(CloudItem it) {
    final m = mimeForName(it.name, it.mime);
    if (m == 'application/pdf') return Icons.picture_as_pdf_outlined;
    if (m.startsWith('image/')) return Icons.image_outlined;
    if (m.startsWith('video/')) return Icons.movie_outlined;
    if (m.startsWith('audio/')) return Icons.music_note_outlined;
    if (m.contains('sheet') || m.contains('excel') || m.contains('csv')) return Icons.table_chart_outlined;
    if (m.contains('word') || m.contains('document') || m.startsWith('text/')) return Icons.description_outlined;
    if (m.contains('zip') || m.contains('compressed') || m.contains('archive')) return Icons.folder_zip_outlined;
    return Icons.insert_drive_file_outlined;
  }
}

/// Petit champ de saisie (nom de dossier, renommer).
Future<String?> askName(BuildContext context, String title, String initial, {String ok = 'OK'}) async {
  final c = TextEditingController(text: initial);
  final r = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: TextField(
        controller: c,
        autofocus: true,
        textCapitalization: TextCapitalization.sentences,
        onSubmitted: (v) => Navigator.pop(ctx, v),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annuler')),
        FilledButton(onPressed: () => Navigator.pop(ctx, c.text), child: Text(ok)),
      ],
    ),
  );
  c.dispose();
  final t = r?.trim();
  return t == null || t.isEmpty ? null : t;
}

/// Choisir un dossier de destination ('' = racine du Cloud).
Future<String?> pickFolder(BuildContext context, {CloudItem? exclude}) {
  bool allowed(CloudItem f) {
    if (exclude == null) return true;
    var id = f.id;
    for (var guard = 0; id.isNotEmpty && guard < 30; guard++) {
      if (id == exclude.id) return false;
      id = cloud.items[id]?.parent ?? '';
    }
    return true;
  }

  final folders = cloud.items.values.where((i) => i.isFolder && i.trashed == null && allowed(i)).toList()
    ..sort((a, b) => cloud.pathOf(a.id).toLowerCase().compareTo(cloud.pathOf(b.id).toLowerCase()));
  return showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (ctx) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.7),
        child: ListView(shrinkWrap: true, children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Text('Déplacer vers…', textAlign: TextAlign.center, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
          ),
          ListTile(leading: const Icon(Icons.cloud_outlined), title: const Text('Cloud (accueil)'), onTap: () => Navigator.pop(ctx, '')),
          for (final f in folders)
            ListTile(
              leading: const Icon(Icons.folder_outlined),
              title: Text(cloud.pathOf(f.id)),
              onTap: () => Navigator.pop(ctx, f.id),
            ),
        ]),
      ),
    ),
  );
}

/// Lien de partage : pour quelqu'un qui n'a pas l'appli. Lecture seule, expire tout seul, annulable.
Future<void> showShareLink(BuildContext context, CloudItem it) async {
  final days = await showModalBottomSheet<int>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(20, 0, 20, 4),
          child: Text('Lien valable…', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
          child: Text('Qui a le lien peut voir et télécharger ce fichier, rien d\'autre. Tu peux l\'annuler à tout moment.',
              textAlign: TextAlign.center, style: TextStyle(fontSize: 13, color: Theme.of(ctx).colorScheme.onSurfaceVariant)),
        ),
        ListTile(leading: const Icon(Icons.today_outlined), title: const Text('1 jour'), onTap: () => Navigator.pop(ctx, 1)),
        ListTile(leading: const Icon(Icons.date_range_outlined), title: const Text('7 jours'), onTap: () => Navigator.pop(ctx, 7)),
        ListTile(leading: const Icon(Icons.calendar_month_outlined), title: const Text('30 jours'), onTap: () => Navigator.pop(ctx, 30)),
        if (cloud.linksOf(it).isNotEmpty) ...[
          const Divider(),
          for (final l in cloud.linksOf(it))
            ListTile(
              leading: const Icon(Icons.link_off_rounded),
              title: const Text('Annuler le lien en cours'),
              subtitle: Text('Expire le ${_date(l.expires)}'),
              onTap: () => Navigator.pop(ctx, -1),
            ),
        ],
      ]),
    ),
  );
  if (days == null || !context.mounted) return;
  if (days == -1) {
    try {
      for (final l in cloud.linksOf(it)) {
        await cloud.revokeLink(l);
      }
      if (context.mounted) toast(context, 'Lien annulé : il ne marche plus');
    } catch (_) {
      if (context.mounted) toast(context, 'Pas annulé (connexion ?). Réessaie.');
    }
    return;
  }
  try {
    final link = await cloud.createLink(it, days);
    await Clipboard.setData(ClipboardData(text: link.url));
    if (!context.mounted) return;
    final android = !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      behavior: SnackBarBehavior.floating,
      duration: const Duration(seconds: 8),
      content: Text('Lien copié, valable $days jour${days > 1 ? 's' : ''}'),
      action: android
          ? SnackBarAction(
              label: 'Partager',
              onPressed: () => const MethodChannel('fr.louis.messagerie/snap').invokeMethod('shareText', {'text': link.url}).catchError((_) {}),
            )
          : null,
    ));
  } catch (_) {
    if (context.mounted) toast(context, 'Lien pas créé (service de partage injoignable). Réessaie plus tard.');
  }
}

String _date(int ms) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(d.day)}/${two(d.month)} à ${two(d.hour)}h${two(d.minute)}';
}

/// Corbeille du Cloud : fichiers, dossiers et listes, à remettre ou supprimer pour de bon.
class CloudTrashPage extends StatelessWidget {
  const CloudTrashPage({super.key});
  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: cloud,
      builder: (context, _) {
        final files = cloud.trash;
        final lists = cloud.trashedLists;
        final empty = files.isEmpty && lists.isEmpty;
        return Scaffold(
          appBar: AppBar(
            title: const Text('Corbeille du Cloud'),
            actions: [
              if (!empty)
                TextButton(
                  onPressed: () async {
                    if (!await confirm(context, 'Vider la corbeille ?', 'Tout ce qui est dedans sera supprimé pour de bon.',
                        ok: 'Vider', danger: true)) {
                      return;
                    }
                    try {
                      await cloud.emptyTrash();
                    } catch (_) {
                      if (context.mounted) toast(context, 'Pas tout supprimé (connexion ?). Réessaie.');
                    }
                  },
                  child: const Text('Vider'),
                ),
            ],
          ),
          body: empty
              ? const Center(child: Text('La corbeille est vide'))
              : ListView(children: [
                  for (final it in files)
                    ListTile(
                      leading: Icon(it.isFolder ? Icons.folder_outlined : Icons.insert_drive_file_outlined),
                      title: Text(it.name),
                      subtitle: Text(it.isFolder ? 'Dossier' : formatSize(it.size)),
                      trailing: _TrashButtons(
                        onRestore: () => cloud.restore(it),
                        onDelete: () => cloud.deleteForever(it),
                      ),
                    ),
                  for (final l in lists)
                    ListTile(
                      leading: const Icon(Icons.checklist_rounded),
                      title: Text(l.title),
                      subtitle: Text('Liste · ${l.items.length} élément${l.items.length > 1 ? 's' : ''}'),
                      trailing: _TrashButtons(
                        onRestore: () => cloud.restoreList(l),
                        onDelete: () => cloud.deleteListForever(l),
                      ),
                    ),
                ]),
        );
      },
    );
  }
}

class _TrashButtons extends StatelessWidget {
  final Future<void> Function() onRestore;
  final Future<void> Function() onDelete;
  const _TrashButtons({required this.onRestore, required this.onDelete});
  @override
  Widget build(BuildContext context) {
    Future<void> run(Future<void> Function() f) async {
      try {
        await f();
      } catch (_) {
        if (context.mounted) toast(context, 'Pas fait (connexion ?). Réessaie.');
      }
    }

    return Row(mainAxisSize: MainAxisSize.min, children: [
      IconButton(tooltip: 'Remettre', icon: const Icon(Icons.restore), onPressed: () => run(onRestore)),
      IconButton(
        tooltip: 'Supprimer pour de bon',
        icon: Icon(Icons.delete_forever_outlined, color: Theme.of(context).colorScheme.error),
        onPressed: () => run(onDelete),
      ),
    ]);
  }
}
