import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/app.dart';
import '../common/disk_image.dart';
import '../common/widgets.dart';
import 'camera_page.dart';
import 'conversation_photos.dart';
import 'save.dart';

/// Choisir une photo ou une vidéo (galerie ou appareil photo) et l'envoyer, en qualité d'origine.
Future<void> pickAndSendImage(BuildContext context, RoomInfo room, {String? replyTo, ImageSource? source}) async {
  final mobile = !kIsWeb && (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS);
  if (source == ImageSource.gallery) return pickAndSendFromGallery(context, room, replyTo: replyTo);
  source ??= mobile ? null : ImageSource.gallery;
  if (source == null) {
    source = await showModalBottomSheet<ImageSource>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('Galerie'),
              subtitle: const Text('Photos et vidéos'),
              onTap: () => Navigator.pop(ctx, ImageSource.gallery),
            ),
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: const Text('Appareil photo'),
              subtitle: const Text('Photo ou vidéo'),
              onTap: () => Navigator.pop(ctx, ImageSource.camera),
            ),
          ],
        ),
      ),
    );
  }
  if (source == null || !context.mounted) return;
  if (source == ImageSource.gallery) return pickAndSendFromGallery(context, room, replyTo: replyTo);
  // appareil photo de l'appli : PHOTO / VIDÉO comme celui du téléphone
  final shot = await openCamera(context);
  if (shot == null) return;
  final name = shot.file.name.isNotEmpty ? shot.file.name : (shot.video ? 'video.mp4' : 'photo.jpg');
  await store.sendMedia(
    room,
    shot.file,
    mime: shot.video ? _videoMime(name) : (shot.file.mimeType ?? _mimeFromName(name)),
    name: name,
    durationMs: shot.durationMs,
    caption: shot.caption,
    replyTo: replyTo,
  );
}

/// Photos et vidéos déjà prises (plusieurs possibles : les photos s'affichent en pile), en qualité d'origine.
Future<void> pickAndSendFromGallery(BuildContext context, RoomInfo room, {String? replyTo}) async {
  List<XFile> items;
  try {
    items = await ImagePicker().pickMultipleMedia(limit: 30);
  } catch (_) {
    // ancien sélecteur : photos seulement
    items = await ImagePicker().pickMultiImage(limit: 30);
  }
  var first = true;
  for (final f in items) {
    final name = f.name.isNotEmpty ? f.name : 'photo.jpg';
    final video = (f.mimeType ?? '').startsWith('video/') || _isVideoName(name);
    try {
      await store.sendMedia(
        room,
        f,
        mime: video ? (f.mimeType ?? _videoMime(name)) : (f.mimeType ?? _mimeFromName(name)),
        name: name,
        replyTo: first ? replyTo : null,
      );
    } catch (_) {
      if (context.mounted) toast(context, 'Envoi de $name impossible');
    }
    first = false;
  }
}

bool _isVideoName(String n) => RegExp(r'\.(mp4|mov|m4v|3gp|webm|mkv|avi)$', caseSensitive: false).hasMatch(n);

String _videoMime(String n) {
  final l = n.toLowerCase();
  if (l.endsWith('.mov')) return 'video/quicktime';
  if (l.endsWith('.webm')) return 'video/webm';
  if (l.endsWith('.3gp')) return 'video/3gpp';
  if (l.endsWith('.mkv')) return 'video/x-matroska';
  return 'video/mp4';
}

/// Vrai sur téléphone (appareil photo disponible).
bool get hasCamera => !kIsWeb && (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS);

String _mimeFromName(String n) {
  final l = n.toLowerCase();
  if (l.endsWith('.png')) return 'image/png';
  if (l.endsWith('.gif')) return 'image/gif';
  if (l.endsWith('.webp')) return 'image/webp';
  return 'image/jpeg';
}

Future<(int, int)?> imageSize(Uint8List bytes) async {
  try {
    final codec = await ui.instantiateImageCodec(bytes);
    final frame = await codec.getNextFrame();
    return (frame.image.width, frame.image.height);
  } catch (_) {
    return null;
  }
}

/// Affichage plein écran d'une photo, avec zoom.
class ImageViewerPage extends StatelessWidget {
  final String mxc;
  const ImageViewerPage({super.key, required this.mxc});
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        actions: [
          if (!kIsWeb)
            IconButton(
              tooltip: 'Enregistrer',
              icon: const Icon(Icons.download_rounded),
              onPressed: () => saveMedia(context, mxc, 'photo-${DateTime.now().millisecondsSinceEpoch}.jpg'),
            ),
        ],
      ),
      body: Center(
        child: InteractiveViewer(maxScale: 5, child: MxcImage(mxc, fit: BoxFit.contain)),
      ),
    );
  }
}

/// Ouvre une photo d'une conversation ([photos] : son lot, dans l'ordre d'envoi) ; en continuant à glisser,
/// on passe à toutes les autres photos de la conversation, jusqu'aux plus anciennes.
Future<void> openPhotos(BuildContext context, List<Msg> photos, {int initial = 0}) {
  final all = ConversationPhotos.around(photos[initial]);
  return Navigator.of(context).push(
    MaterialPageRoute(
      builder: (_) => all == null
          ? GalleryPage(mxcs: [for (final p in photos) p.mxc!], initial: initial)
          : GalleryPage.conversation(all, initial: all.indexOf(photos[initial])),
    ),
  );
}

/// Plusieurs photos en plein écran : on glisse de l'une à l'autre, zoom possible.
class GalleryPage extends StatefulWidget {
  final List<String> mxcs;
  final int initial;

  /// Photos d'une conversation (la plus récente d'abord) : les plus anciennes, à gauche, arrivent au fur et à mesure.
  final ConversationPhotos? conv;
  const GalleryPage({super.key, required this.mxcs, this.initial = 0}) : conv = null;
  const GalleryPage.conversation(ConversationPhotos this.conv, {super.key, this.initial = 0}) : mxcs = const [];
  @override
  State<GalleryPage> createState() => _GalleryPageState();
}

class _GalleryPageState extends State<GalleryPage> {
  late int _i = widget.initial;
  late final _ctrl = PageController(initialPage: widget.initial);
  bool _zoomed = false;

  ConversationPhotos? get _conv => widget.conv;
  int get _count => _conv?.items.length ?? widget.mxcs.length;
  String _mxc(int i) => _conv?.items[i].mxc ?? widget.mxcs[i];

  @override
  void initState() {
    super.initState();
    _conv?.addListener(_grown);
    WidgetsBinding.instance.addPostFrameCallback((_) => _older());
  }

  void _grown() {
    if (!mounted) return;
    setState(() {});
    _preload(_i);
  }

  /// Près de la plus ancienne photo connue : les suivantes sont cherchées avant qu'on y arrive.
  Future<void> _older() async {
    final c = _conv;
    while (c != null && mounted && _i >= c.items.length - 4) {
      if (!await c.more()) return;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _preload(_i);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    _conv?.dispose();
    super.dispose();
  }

  /// Photo en pleine qualité, décodée à la taille de l'écran (une photo de 12 Mpx décodée entière fait saccader le glissement).
  ImageProvider? _full(String mxc) {
    final api = store.api;
    final url = api?.mediaUrl(mxc);
    if (api == null || url == null) return null;
    final px = (MediaQuery.sizeOf(context).longestSide * MediaQuery.devicePixelRatioOf(context)).round().clamp(800, 2600);
    return ResizeImage(
      cachedNetworkImage(url, api.authHeaders),
      width: px,
      height: px,
      policy: ResizeImagePolicy.fit,
      allowUpscaling: false,
    );
  }

  /// Miniature déjà affichée dans la conversation (donc en cache) : visible tout de suite.
  ImageProvider? _thumb(String mxc) {
    final api = store.api;
    final url = api?.mediaUrl(mxc, scale: true);
    return api == null || url == null ? null : cachedNetworkImage(url, api.authHeaders);
  }

  /// Les voisines sont chargées à l'avance : le glissement ne tombe jamais sur une page vide.
  void _preload(int i) {
    for (final j in [i, i + 1, i - 1, _conv == null ? i + 2 : i - 2]) {
      if (j < 0 || j >= _count) continue;
      final t = _thumb(_mxc(j));
      final f = _full(_mxc(j));
      if (t != null) precacheImage(t, context, onError: (_, _) {});
      if (f != null) precacheImage(f, context, onError: (_, _) {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final n = _count;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: _conv != null ? _convTitle(_conv!) : (n > 1 ? Text('${_i + 1} / $n') : null),
        actions: [
          if (!kIsWeb)
            IconButton(
              tooltip: 'Enregistrer',
              icon: const Icon(Icons.download_rounded),
              onPressed: () => saveMedia(context, _mxc(_i), 'photo-${DateTime.now().millisecondsSinceEpoch}.jpg'),
            ),
        ],
      ),
      body: _desktopNav(
        n,
        PageView.builder(
          controller: _ctrl,
          itemCount: n,
          reverse: _conv != null, // conversation : la plus récente à droite, on remonte le temps vers la gauche
          // zoomé : le doigt déplace la photo ; sinon il passe à la suivante (plus de conflit qui fait accrocher)
          physics: _zoomed ? const NeverScrollableScrollPhysics() : const PageScrollPhysics(parent: BouncingScrollPhysics()),
          allowImplicitScrolling: true,
          onPageChanged: (i) {
            setState(() {
              _i = i;
              _zoomed = false;
            });
            _preload(i);
            _older();
          },
          itemBuilder: (_, i) => _ZoomPhoto(
            key: ValueKey('$i ${_mxc(i)}'),
            full: _full(_mxc(i)),
            thumb: _thumb(_mxc(i)),
            onZoom: (z) {
              if (z != _zoomed) setState(() => _zoomed = z);
            },
          ),
        ),
      ),
    );
  }

  /// Qui a envoyé la photo, sa place dans le lot (1 / 4) et quand.
  Widget _convTitle(ConversationPhotos c) {
    final m = c.items[_i];
    final room = store.rooms[m.roomId];
    final (pos, of) = c.placeInBatch(_i);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          [if (room != null) store.senderName(room, m.sender), if (of > 1) '$pos / $of'].join(' · '),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
        ),
        Text('${formatDay(m.ts)} · ${formatTime(m.ts)}', maxLines: 1, style: const TextStyle(fontSize: 13, color: Colors.white70)),
      ],
    );
  }

  /// Sur la plus ancienne photo connue : recherche en cours, ou bouton pour réessayer (réseau coupé…).
  Widget _olderPill(ConversationPhotos c) => c.loading
      ? const Chip(
          avatar: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
          label: Text('Photos plus anciennes…'),
        )
      : ActionChip(avatar: const Icon(Icons.history_rounded, size: 18), label: const Text('Chercher plus ancien'), onPressed: _older);

  /// [d] : 1 = photo de droite, -1 = photo de gauche.
  void _go(int d) {
    final j = _conv == null ? _i + d : _i - d;
    if (j < 0 || j >= _count || !_ctrl.hasClients) return;
    _ctrl.animateToPage(j, duration: const Duration(milliseconds: 260), curve: Curves.easeOutCubic);
  }

  /// PC : flèches ← → à l'écran et au clavier, glisser à la souris (comme au doigt).
  Widget _desktopNav(int n, Widget pages) {
    final phone = !kIsWeb && (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS);
    Widget arrow(bool next) {
      final on = next == (_conv == null) ? _i < n - 1 : _i > 0;
      return AnimatedOpacity(
        opacity: on ? 1 : 0,
        duration: const Duration(milliseconds: 150),
        child: IgnorePointer(
          ignoring: !on,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Material(
              color: Colors.black.withValues(alpha: 0.45),
              shape: const CircleBorder(),
              child: IconButton(
                tooltip: next ? 'Photo suivante (→)' : 'Photo précédente (←)',
                iconSize: 32,
                color: Colors.white,
                icon: Icon(next ? Icons.chevron_right_rounded : Icons.chevron_left_rounded),
                onPressed: () => _go(next ? 1 : -1),
              ),
            ),
          ),
        ),
      );
    }

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.arrowRight): () => _go(1),
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () => _go(-1),
        const SingleActivator(LogicalKeyboardKey.escape): () => Navigator.of(context).maybePop(),
      },
      child: Focus(
        autofocus: true,
        child: ScrollConfiguration(
          behavior: ScrollConfiguration.of(context).copyWith(dragDevices: PointerDeviceKind.values.toSet()),
          child: Stack(
            children: [
              Positioned.fill(child: pages),
              if (n > 1 && !phone) ...[
                Align(alignment: Alignment.centerLeft, child: arrow(false)),
                Align(alignment: Alignment.centerRight, child: arrow(true)),
              ],
              if (_conv != null && _i == n - 1 && _conv!.hasMore)
                Align(
                  alignment: Alignment.bottomCenter,
                  child: SafeArea(child: Padding(padding: const EdgeInsets.only(bottom: 16), child: _olderPill(_conv!))),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Une photo : miniature immédiate, pleine qualité par-dessus dès qu'elle est prête ; double-toucher pour zoomer.
class _ZoomPhoto extends StatefulWidget {
  final ImageProvider? full;
  final ImageProvider? thumb;
  final ValueChanged<bool> onZoom;
  const _ZoomPhoto({super.key, required this.full, required this.thumb, required this.onZoom});
  @override
  State<_ZoomPhoto> createState() => _ZoomPhotoState();
}

class _ZoomPhotoState extends State<_ZoomPhoto> with SingleTickerProviderStateMixin {
  final _t = TransformationController();
  late final _anim = AnimationController(vsync: this, duration: const Duration(milliseconds: 220));
  Offset _tap = Offset.zero;
  bool _in = false; // zoom en cours

  /// PC (souris) : sans zoom, la photo ne capte pas le glisser, qui passe à la photo suivante.
  static bool get _pc => kIsWeb || (defaultTargetPlatform != TargetPlatform.android && defaultTargetPlatform != TargetPlatform.iOS);

  @override
  void initState() {
    super.initState();
    _t.addListener(() {
      final z = _t.value.getMaxScaleOnAxis() > 1.01;
      if (z != _in && mounted) setState(() => _in = z);
    });
  }

  @override
  void dispose() {
    _t.dispose();
    _anim.dispose();
    super.dispose();
  }

  void _changed() => widget.onZoom(_t.value.getMaxScaleOnAxis() > 1.05);

  void _animateTo(Matrix4 end) {
    final tween = Matrix4Tween(begin: _t.value, end: end);
    final a = CurvedAnimation(parent: _anim, curve: Curves.easeOut);
    void tick() => _t.value = tween.evaluate(a);
    _anim.addListener(tick);
    _anim.forward(from: 0).whenComplete(() {
      _anim.removeListener(tick);
      _changed();
    });
  }

  @override
  Widget build(BuildContext context) {
    final thumb = widget.thumb == null
        ? const SizedBox.shrink()
        : Image(image: widget.thumb!, fit: BoxFit.contain, gaplessPlayback: true, errorBuilder: (_, _, _) => const SizedBox.shrink());
    final img = widget.full == null
        ? thumb
        : Image(
            image: widget.full!,
            fit: BoxFit.contain,
            gaplessPlayback: true,
            filterQuality: FilterQuality.medium,
            frameBuilder: (_, child, frame, sync) => sync || frame != null
                ? child
                : Stack(
                    fit: StackFit.expand,
                    children: [
                      thumb,
                      const Center(
                        child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white70)),
                      ),
                    ],
                  ),
            errorBuilder: (_, _, _) => thumb,
          );
    return GestureDetector(
      onDoubleTapDown: (d) => _tap = d.localPosition,
      onDoubleTap: () {
        if (_t.value.getMaxScaleOnAxis() > 1.05) {
          _animateTo(Matrix4.identity());
        } else {
          const z = 2.5;
          _animateTo(
            Matrix4.identity()
              ..translateByDouble(-_tap.dx * (z - 1), -_tap.dy * (z - 1), 0, 1)
              ..scaleByDouble(z, z, 1, 1),
          );
        }
      },
      child: !_pc || _in
          ? InteractiveViewer(
              transformationController: _t,
              maxScale: 5,
              onInteractionEnd: (_) => _changed(),
              child: SizedBox.expand(child: img),
            )
          : Listener(
              // molette vers le haut : zoom là où est la souris (ensuite, la photo se déplace à la souris)
              onPointerSignal: (e) {
                if (e is PointerScrollEvent && e.scrollDelta.dy < 0) {
                  const z = 1.6;
                  _t.value = Matrix4.identity()
                    ..translateByDouble(-e.localPosition.dx * (z - 1), -e.localPosition.dy * (z - 1), 0, 1)
                    ..scaleByDouble(z, z, 1, 1);
                  _changed();
                }
              },
              child: SizedBox.expand(child: img),
            ),
    );
  }
}
