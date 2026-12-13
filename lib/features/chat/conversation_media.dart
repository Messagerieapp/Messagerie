import 'package:flutter/material.dart';

import 'conversation.dart';
import '../../core/app.dart';
import '../common/widgets.dart';
import '../contacts/reach.dart';
import '../media/images.dart';
import '../media/open_file.dart';
import '../media/pdf_page.dart';
import '../media/video_thumbs.dart';
import 'link_preview.dart';

/// Ce qu'une conversation contient : photos et vidéos, liens, fichiers (le plus récent d'abord).
class ConvMedia {
  final List<Msg> media;
  final List<(String, Msg)> links;
  final List<Msg> files;
  const ConvMedia(this.media, this.links, this.files);

  static ConvMedia of(List<Msg> timeline) {
    final media = <Msg>[], files = <Msg>[];
    final links = <(String, Msg)>[];
    final seen = <String>{};
    for (final m in timeline.reversed) {
      if (m.deleted) continue;
      if (m.mxc != null && (m.isImage || m.msgtype == 'm.video')) {
        media.add(m);
      } else if (m.mxc != null && m.msgtype == 'm.file') {
        files.add(m);
      } else if (m.mxc == null && (m.msgtype == 'm.text' || m.msgtype == 'm.notice')) {
        for (final (part, isLink) in splitLinks(m.body)) {
          if (isLink && seen.add(part)) links.add((part, m));
        }
      }
    }
    return ConvMedia(media, links, files);
  }
}

/// ⋮ d'une conversation (ou fiche) → « Médias » : photos et vidéos, documents, liens : tout ce qui a été échangé, tous réseaux confondus.
class ConversationMediaPage extends StatefulWidget {
  final String contactKey;
  const ConversationMediaPage({super.key, required this.contactKey});
  @override
  State<ConversationMediaPage> createState() => _ConversationMediaPageState();
}

class _ConversationMediaPageState extends State<ConversationMediaPage> {
  bool _loading = false;

  Future<void> _more(Contact c) async {
    setState(() => _loading = true);
    try {
      // plusieurs pages d'un coup : les photos sont souvent loin dans l'historique
      for (var i = 0; i < 5 && c.rooms.any((r) => r.hasMoreHistory); i++) {
        await store.loadHistory(c);
      }
    } catch (_) {}
    if (mounted) setState(() => _loading = false);
  }

  static String _name(Msg m) => m.body.replaceFirst(RegExp(r'^(📎|🎬)\s*'), '');

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final c = store.contactByKey(widget.contactKey);
        if (c == null) return const Scaffold();
        final all = ConvMedia.of(store.mergedTimeline(c));
        final more = c.rooms.any((r) => r.hasMoreHistory);
        final scheme = Theme.of(context).colorScheme;
        Widget footer() => !more
            ? const SizedBox(height: 24)
            : Padding(
                padding: const EdgeInsets.all(16),
                child: Center(
                  child: _loading
                      ? const CircularProgressIndicator()
                      : TextButton.icon(
                          onPressed: () => _more(c),
                          icon: const Icon(Icons.history_rounded),
                          label: const Text('Chercher plus ancien'),
                        ),
                ),
              );
        Widget empty(String t) => ListView(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 40, 24, 8),
                child: Text(t, textAlign: TextAlign.center, style: TextStyle(color: scheme.onSurfaceVariant)),
              ),
              footer(),
            ]);
        final photos = all.media.where((m) => m.isImage).toList();
        final stars = store.starredIn(c);
        return DefaultTabController(
          length: 4,
          child: Scaffold(
            appBar: AppBar(
              title: Text(c.name),
              bottom: TabBar(isScrollable: true, tabAlignment: TabAlignment.start, tabs: [
                Tab(text: 'Photos et vidéos (${all.media.length})'),
                Tab(text: 'Documents (${all.files.length})'),
                Tab(text: 'Liens (${all.links.length})'),
                Tab(text: 'Importants (${stars.length})'),
              ]),
            ),
            body: TabBarView(children: [
              // ---------- Photos et vidéos ----------
              all.media.isEmpty
                  ? empty('Aucune photo ni vidéo pour l\'instant.')
                  : CustomScrollView(slivers: [
                      SliverPadding(
                        padding: const EdgeInsets.all(2),
                        sliver: SliverGrid.builder(
                          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                              maxCrossAxisExtent: 160, mainAxisSpacing: 2, crossAxisSpacing: 2),
                          itemCount: all.media.length,
                          itemBuilder: (_, i) {
                            final m = all.media[i];
                            final video = m.msgtype == 'm.video';
                            return GestureDetector(
                              onTap: () {
                                if (video) {
                                  openFileMsg(context, m);
                                  return;
                                }
                                // galerie dans l'ordre de la conversation (glisser = photo suivante)
                                final ordered = photos.reversed.toList();
                                Navigator.of(context).push(MaterialPageRoute(
                                    builder: (_) => GalleryPage(mxcs: [for (final p in ordered) p.mxc!], initial: ordered.indexOf(m))));
                              },
                              child: Stack(fit: StackFit.expand, children: [
                                if (!video)
                                  MxcImage(m.mxc!, thumbSize: 320)
                                else if (m.thumb != null)
                                  MxcImage(m.thumb!, thumbSize: 320)
                                else
                                  // vidéo reçue sans vignette : image fabriquée sur l'appareil
                                  VideoThumbImage(
                                      mxc: m.mxc!, mime: m.mimetype, fallback: Container(color: scheme.surfaceContainerHighest)),
                                if (video)
                                  const Center(
                                      child: Icon(Icons.play_circle_fill_rounded,
                                          color: Colors.white, size: 36, shadows: [Shadow(blurRadius: 8, color: Colors.black54)])),
                              ]),
                            );
                          },
                        ),
                      ),
                      SliverToBoxAdapter(child: footer()),
                    ]),
              // ---------- Fichiers ----------
              all.files.isEmpty
                  ? empty('Aucun document pour l\'instant.')
                  : ListView.builder(
                      itemCount: all.files.length + 1,
                      itemBuilder: (_, i) {
                        if (i == all.files.length) return footer();
                        final m = all.files[i];
                        return ListTile(
                          leading: CircleAvatar(
                            backgroundColor: scheme.secondaryContainer,
                            child: Icon(Icons.insert_drive_file_outlined, color: scheme.onSecondaryContainer),
                          ),
                          title: Text(_name(m), maxLines: 1, overflow: TextOverflow.ellipsis),
                          subtitle: Text([formatDay(m.ts), if (m.caption != null) m.caption!].join(' · '),
                              maxLines: 1, overflow: TextOverflow.ellipsis),
                          trailing: Icon(isPdf(m) ? Icons.visibility_outlined : Icons.open_in_new_rounded),
                          onTap: () => openFileMsg(context, m),
                        );
                      },
                    ),
              // ---------- Liens ----------
              all.links.isEmpty
                  ? empty('Aucun lien pour l\'instant.')
                  : ListView.builder(
                      itemCount: all.links.length + 1,
                      itemBuilder: (_, i) {
                        if (i == all.links.length) return footer();
                        final (url, m) = all.links[i];
                        final host = Uri.tryParse(url)?.host.replaceFirst('www.', '') ?? url;
                        return ListTile(
                          leading: CircleAvatar(
                            backgroundColor: scheme.primaryContainer,
                            child: Icon(Icons.link_rounded, color: scheme.onPrimaryContainer),
                          ),
                          title: Text(host, maxLines: 1, overflow: TextOverflow.ellipsis),
                          subtitle: Text('${formatDay(m.ts)} · $url', maxLines: 2, overflow: TextOverflow.ellipsis),
                          onTap: () => openUrl(context, Uri.parse(url)),
                        );
                      },
                    ),
              // ---------- Messages importants ----------
              stars.isEmpty
                  ? empty('Aucun message important. Appui long sur un message → Important.')
                  : ListView.builder(
                      itemCount: stars.length,
                      itemBuilder: (_, i) {
                        final (id, st) = stars[i];
                        final room = store.rooms['${st['r']}'];
                        return ListTile(
                          onTap: () => Navigator.of(context)
                              .push(MaterialPageRoute(builder: (_) => ConversationPage(contactKey: c.key, jumpTo: id))),
                          leading: const Icon(Icons.star_rounded, color: Color(0xFFFFB300)),
                          title: Text('${st['b'] ?? ''}', maxLines: 3, overflow: TextOverflow.ellipsis),
                          subtitle: Text([
                            formatDay(((st['t'] as num?) ?? 0).toInt()),
                            if (room != null) (store.networkOf(room) ?? Network.matrix).label,
                          ].join(' · ')),
                          trailing: IconButton(
                            tooltip: 'Retirer',
                            icon: const Icon(Icons.close),
                            onPressed: () {
                              final m = room?.findMsg(id);
                              if (m != null) {
                                store.toggleStar(m);
                              } else {
                                store.unstar(id);
                              }
                            },
                          ),
                        );
                      },
                    ),
            ]),
          ),
        );
      },
    );
  }
}
