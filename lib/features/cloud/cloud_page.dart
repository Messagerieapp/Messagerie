import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
  String _kind = 'all'; // raccourci : all, photo, video, doc, audio

  @override
  void initState() {
    super.initState();
    if (!cloud.loaded || _root) unawaited(cloud.refresh());
    unawaited(CloudView.load().then((_) => mounted ? setState(() {}) : null));
  }

  List<CloudItem> _sorted(List<CloudItem> l) {
    int by(CloudItem a, CloudItem b) => switch (CloudView.sort) {
          'name' => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
          'size' => (b.isFolder ? cloud.folderSize(b.id) : b.size).compareTo(a.isFolder ? cloud.folderSize(a.id) : a.size),
          _ => b.added.compareTo(a.added),
        };
    return l
      ..sort((a, b) {
        if (a.isFolder != b.isFolder) return a.isFolder ? -1 : 1;
        return by(a, b);
      });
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
        // recherche ou raccourci (Photos, Vidéos…) : dans tout le Cloud ; sinon le dossier ouvert
        final global = q.isNotEmpty || _kind != 'all';
        final shown = _sorted(global
            ? cloud.items.values
                .where((i) =>
                    cloud.isAlive(i) &&
                    (q.isEmpty || AppStore.normalize(i.name).contains(q)) &&
                    (_kind == 'all' || (!i.isFolder && CloudStore.categoryOf(i) == _kind)))
                .toList()
            : cloud.childrenOf(widget.folder));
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
                  if (v.startsWith('sort:')) {
                    CloudView.set(sort: v.substring(5));
                    setState(() {});
                  }
                  if (v == 'view') {
                    CloudView.set(grid: !CloudView.grid);
                    setState(() {});
                  }
                  if (v == 'trash') Navigator.of(context).push(MaterialPageRoute(builder: (_) => const CloudTrashPage()));
                  if (v == 'refresh') cloud.refresh();
                  if (v == 'folder') _newFolder();
                },
                itemBuilder: (_) => [
                  PopupMenuItem(
                      value: 'view',
                      child: ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: Icon(CloudView.grid ? Icons.view_list_rounded : Icons.grid_view_rounded),
                          title: Text(CloudView.grid ? 'Afficher en liste' : 'Afficher en grille'))),
                  for (final (k, label) in const [('date', 'Trier par date'), ('name', 'Trier par nom'), ('size', 'Trier par taille')])
                    PopupMenuItem(
                        value: 'sort:$k',
                        child: ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: Icon(CloudView.sort == k ? Icons.check_rounded : Icons.sort_rounded),
                            title: Text(label))),
                  const PopupMenuDivider(),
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
                if (_root) SliverToBoxAdapter(child: _SpaceBar(space: cloud.space, byCategory: cloud.usedByCategory())),
                SliverToBoxAdapter(
                  child: SizedBox(
                    height: 46,
                    child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 12), children: [
                      for (final (k, label, icon) in const [
                        ('all', 'Tout', Icons.apps_rounded),
                        ('photo', 'Photos', Icons.photo_outlined),
                        ('video', 'Vidéos', Icons.movie_outlined),
                        ('doc', 'Documents', Icons.description_outlined),
                        ('audio', 'Musique', Icons.music_note_outlined),
                      ])
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                          child: ChoiceChip(
                            avatar: Icon(icon, size: 18, color: _kind == k ? scheme.onPrimary : kindColor(k)),
                            label: Text(label),
                            selected: _kind == k,
                            showCheckmark: false,
                            selectedColor: scheme.primary,
                            labelStyle: TextStyle(color: _kind == k ? scheme.onPrimary : null, fontWeight: FontWeight.w500),
                            shape: const StadiumBorder(),
                            onSelected: (_) => setState(() => _kind = k),
                          ),
                        ),
                    ]),
                  ),
                ),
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
                  SliverFillRemaining(hasScrollBody: false, child: _Empty(searching: global, onAdd: _add))
                else if (CloudView.grid)
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 96),
                    sliver: SliverGrid(
                      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                          maxCrossAxisExtent: 150, mainAxisSpacing: 14, crossAxisSpacing: 12, childAspectRatio: 0.76),
                      delegate: SliverChildBuilderDelegate(
                        (context, i) => _FileTile(
                          item: shown[i],
                          info: shown[i].isFolder ? _folderInfoText(shown[i]) : null,
                          onTap: () => shown[i].isFolder ? _openFolder(shown[i]) : _open(shown[i], files),
                          onLongPress: () => _actions(shown[i]),
                        ),
                        childCount: shown.length,
                      ),
                    ),
                  )
                else
                  SliverPadding(
                    padding: const EdgeInsets.only(bottom: 96),
                    sliver: SliverList.builder(
                      itemCount: shown.length,
                      itemBuilder: (context, i) {
                        final it = shown[i];
                        return ListTile(
                          leading: SizedBox(width: 48, height: 48, child: ClipRRect(borderRadius: BorderRadius.circular(10), child: _Preview(item: it, small: true))),
                          title: Text(it.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                          subtitle: Text(it.isFolder
                              ? _folderInfoText(it)
                              : [formatSize(it.size), _day(it.added), if (global && it.parent.isNotEmpty) cloud.pathOf(it.parent)].join(' · ')),
                          trailing: it.isFolder ? const Icon(Icons.chevron_right) : null,
                          onTap: () => it.isFolder ? _openFolder(it) : _open(it, files),
                          onLongPress: () => _actions(it),
                        );
                      },
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  String _folderInfoText(CloudItem f) {
    final n = cloud.childrenOf(f.id).length;
    if (n == 0) return 'Vide';
    return '$n élément${n > 1 ? 's' : ''} · ${formatSize(cloud.folderSize(f.id))}';
  }

  void _openFolder(CloudItem f) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => CloudPage(folder: f.id)));

  Future<void> _open(CloudItem it, List<CloudItem> siblings) async {
    if (it.mxc == null) return;
    final mime = mimeForName(it.name, it.mime);
    final photos = siblings.where((x) => x.mxc != null && openKind(x.name, x.mime) == 'image').toList();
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

/// Place utilisée, en couleurs par type (comme le stockage de l'iPhone), plafond du compte et disque de la maison.
class _SpaceBar extends StatelessWidget {
  final CloudSpace space;
  final Map<String, int> byCategory;
  const _SpaceBar({required this.space, required this.byCategory});
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final warn = space.diskLow;
    final parts = [
      for (final k in const ['photo', 'video', 'doc', 'audio', 'other'])
        if ((byCategory[k] ?? 0) > 0) (k, byCategory[k]!)
    ];
    final total = space.quota == 0 ? 1 : space.quota;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        decoration: BoxDecoration(color: scheme.surfaceContainerHighest.withValues(alpha: 0.6), borderRadius: BorderRadius.circular(16)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
            Text(formatSize(space.used), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
            Text('  sur ${formatSize(space.quota)}', style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant)),
            const Spacer(),
            if (space.diskFree != null)
              Text('Maison : ${formatSize(space.diskFree!)} libres',
                  style: TextStyle(fontSize: 12, color: warn ? Colors.orange.shade800 : scheme.onSurfaceVariant)),
          ]),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(5),
            child: SizedBox(
              height: 10,
              child: LayoutBuilder(
                builder: (context, c) => Stack(children: [
                  Container(color: scheme.outlineVariant.withValues(alpha: 0.5)),
                  Row(children: [
                    for (final (k, n) in parts) Container(width: (c.maxWidth * n / total).clamp(2.0, c.maxWidth), color: kindColor(k)),
                  ]),
                ]),
              ),
            ),
          ),
          if (parts.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Wrap(spacing: 12, runSpacing: 4, children: [
                for (final (k, n) in parts)
                  Row(mainAxisSize: MainAxisSize.min, children: [
                    CircleAvatar(radius: 4, backgroundColor: kindColor(k)),
                    const SizedBox(width: 5),
                    Text('${kindLabel(k)} ${formatSize(n)}', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
                  ]),
              ]),
            ),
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
      ),
    );
  }
}

Color kindColor(String k) => switch (k) {
      'photo' => const Color(0xFF0A84FF),
      'video' => const Color(0xFFAF52DE),
      'doc' => const Color(0xFFFF9500),
      'audio' => const Color(0xFFFF2D55),
      'all' => const Color(0xFF34C759),
      _ => const Color(0xFF8E8E93),
    };

String kindLabel(String k) => switch (k) {
      'photo' => 'Photos',
      'video' => 'Vidéos',
      'doc' => 'Documents',
      'audio' => 'Musique',
      _ => 'Autres',
    };

String _day(int ms) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  final now = DateTime.now();
  if (d.year == now.year && d.month == now.month && d.day == now.day) return 'Aujourd\'hui';
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(d.day)}/${two(d.month)}/${d.year}';
}

/// Affichage choisi (grille ou liste, tri), gardé sur l'appareil.
class CloudView {
  static bool grid = true;
  static String sort = 'date';
  static bool _loaded = false;
  static Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    final p = await SharedPreferences.getInstance();
    grid = p.getBool('cloudGrid') ?? true;
    sort = p.getString('cloudSort') ?? 'date';
  }

  static void set({bool? grid, String? sort}) {
    if (grid != null) CloudView.grid = grid;
    if (sort != null) CloudView.sort = sort;
    SharedPreferences.getInstance().then((p) {
      p.setBool('cloudGrid', CloudView.grid);
      p.setString('cloudSort', CloudView.sort);
    });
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
          Text(searching ? 'Rien ici pour l\'instant' : 'Ton Cloud est vide', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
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

/// Aperçu d'un élément : photo, image de la vidéo, dossier, ou pastille colorée du type de fichier (PDF, DOCX…).
class _Preview extends StatelessWidget {
  final CloudItem item;
  final bool small;
  const _Preview({required this.item, this.small = false});

  @override
  Widget build(BuildContext context) {
    final it = item;
    if (it.isFolder) {
      return Container(
        color: const Color(0xFF0A84FF).withValues(alpha: 0.12),
        alignment: Alignment.center,
        child: Icon(Icons.folder_rounded, size: small ? 30 : 64, color: const Color(0xFF0A84FF)),
      );
    }
    final kind = CloudStore.categoryOf(it);
    final color = kindColor(kind);
    final ext = it.name.contains('.') ? it.name.split('.').last.toUpperCase() : '';
    final badge = Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
            begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [color.withValues(alpha: 0.85), color]),
      ),
      alignment: Alignment.center,
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Icon(_iconFor(it), size: small ? 22 : 40, color: Colors.white),
        if (!small && ext.isNotEmpty && ext.length <= 5)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(ext, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 12, letterSpacing: 0.5)),
          ),
      ]),
    );
    if (kind == 'photo' && it.mxc != null) return MxcImage(it.mxc!, thumbSize: small ? 96 : 320, fallback: badge);
    if (kind == 'video' && it.mxc != null) {
      return Stack(fit: StackFit.expand, children: [
        it.thumb != null
            ? MxcImage(it.thumb!, thumbSize: small ? 96 : 320, fallback: badge)
            : VideoThumbImage(mxc: it.mxc!, mime: it.mime, fallback: badge),
        Center(child: Icon(Icons.play_circle_fill_rounded, color: Colors.white.withValues(alpha: 0.85), size: small ? 20 : 36)),
      ]);
    }
    return badge;
  }

  static IconData _iconFor(CloudItem it) {
    final m = mimeForName(it.name, it.mime);
    if (m == 'application/pdf') return Icons.picture_as_pdf_rounded;
    if (m.startsWith('image/')) return Icons.image_rounded;
    if (m.startsWith('video/')) return Icons.movie_rounded;
    if (m.startsWith('audio/')) return Icons.music_note_rounded;
    if (m.contains('sheet') || m.contains('excel') || m.contains('csv') || m.contains('numbers')) return Icons.table_chart_rounded;
    if (m.contains('presentation') || m.contains('powerpoint') || m.contains('keynote')) return Icons.slideshow_rounded;
    if (m.contains('word') || m.contains('document') || m.startsWith('text/') || m.contains('pages')) return Icons.description_rounded;
    if (m.contains('zip') || m.contains('compressed') || m.contains('rar') || m.contains('tar') || m.contains('gzip')) {
      return Icons.folder_zip_rounded;
    }
    if (m.contains('android.package')) return Icons.android_rounded;
    return Icons.insert_drive_file_rounded;
  }
}

/// Une case de la grille : grand aperçu arrondi, nom, taille (ou contenu d'un dossier).
class _FileTile extends StatelessWidget {
  final CloudItem item;
  final String? info;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  const _FileTile({required this.item, this.info, required this.onTap, required this.onLongPress});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      onLongPress: onLongPress,
      onSecondaryTap: onLongPress, // clic droit sur PC
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Expanded(
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.08), blurRadius: 6, offset: const Offset(0, 2))],
            ),
            child: ClipRRect(borderRadius: BorderRadius.circular(14), child: _Preview(item: item)),
          ),
        ),
        const SizedBox(height: 6),
        Text(item.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500)),
        Text(info ?? formatSize(item.size), maxLines: 1, style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant)),
      ]),
    );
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
