import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/app.dart';
import '../common/disk_image.dart';
import '../common/widgets.dart';
import 'save.dart';

/// Choisir une photo (galerie ou appareil photo) et l'envoyer.
Future<void> pickAndSendImage(BuildContext context, RoomInfo room, {String? replyTo, ImageSource? source}) async {
  final mobile = !kIsWeb && (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS);
  if (source == ImageSource.gallery) return pickAndSendFromGallery(context, room, replyTo: replyTo);
  source ??= mobile ? null : ImageSource.gallery;
  if (source == null) {
    source = await showModalBottomSheet<ImageSource>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            leading: const Icon(Icons.photo_library_outlined),
            title: const Text('Galerie'),
            onTap: () => Navigator.pop(ctx, ImageSource.gallery),
          ),
          ListTile(
            leading: const Icon(Icons.photo_camera_outlined),
            title: const Text('Appareil photo'),
            onTap: () => Navigator.pop(ctx, ImageSource.camera),
          ),
        ]),
      ),
    );
  }
  if (source == null) return;
  final img = await ImagePicker().pickImage(source: source, maxWidth: 2560, maxHeight: 2560, imageQuality: 88);
  if (img == null) return;
  final bytes = await img.readAsBytes();
  final size = await imageSize(bytes);
  final name = img.name.isNotEmpty ? img.name : 'photo.jpg';
  await store.sendImage(room, bytes, img.mimeType ?? _mimeFromName(name), name,
      width: size?.$1, height: size?.$2, replyTo: replyTo);
}

/// Photos déjà prises (plusieurs possibles : elles s'affichent en pile dans la conversation).
Future<void> pickAndSendFromGallery(BuildContext context, RoomInfo room, {String? replyTo}) async {
  final imgs = await ImagePicker().pickMultiImage(maxWidth: 2560, maxHeight: 2560, imageQuality: 88, limit: 30);
  var first = true;
  for (final img in imgs) {
    final bytes = await img.readAsBytes();
    final size = await imageSize(bytes);
    final name = img.name.isNotEmpty ? img.name : 'photo.jpg';
    await store.sendImage(room, bytes, img.mimeType ?? _mimeFromName(name), name,
        width: size?.$1, height: size?.$2, replyTo: first ? replyTo : null);
    first = false;
  }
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
      appBar: AppBar(backgroundColor: Colors.black, foregroundColor: Colors.white, actions: [
        if (!kIsWeb)
          IconButton(
            tooltip: 'Enregistrer',
            icon: const Icon(Icons.download_rounded),
            onPressed: () => saveMedia(context, mxc, 'photo-${DateTime.now().millisecondsSinceEpoch}.jpg'),
          ),
      ]),
      body: Center(
        child: InteractiveViewer(
          maxScale: 5,
          child: MxcImage(mxc, fit: BoxFit.contain),
        ),
      ),
    );
  }
}

/// Plusieurs photos en plein écran : on glisse de l'une à l'autre, zoom possible.
class GalleryPage extends StatefulWidget {
  final List<String> mxcs;
  final int initial;
  const GalleryPage({super.key, required this.mxcs, this.initial = 0});
  @override
  State<GalleryPage> createState() => _GalleryPageState();
}

class _GalleryPageState extends State<GalleryPage> {
  late int _i = widget.initial;
  late final _ctrl = PageController(initialPage: widget.initial);
  bool _zoomed = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _preload(_i);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  /// Photo en pleine qualité, décodée à la taille de l'écran (une photo de 12 Mpx décodée entière fait saccader le glissement).
  ImageProvider? _full(String mxc) {
    final api = store.api;
    final url = api?.mediaUrl(mxc);
    if (api == null || url == null) return null;
    final px = (MediaQuery.sizeOf(context).longestSide * MediaQuery.devicePixelRatioOf(context)).round().clamp(800, 2600);
    return ResizeImage(cachedNetworkImage(url, api.authHeaders), width: px, height: px, policy: ResizeImagePolicy.fit, allowUpscaling: false);
  }

  /// Miniature déjà affichée dans la conversation (donc en cache) : visible tout de suite.
  ImageProvider? _thumb(String mxc) {
    final api = store.api;
    final url = api?.mediaUrl(mxc, scale: true);
    return api == null || url == null ? null : cachedNetworkImage(url, api.authHeaders);
  }

  /// Les voisines sont chargées à l'avance : le glissement ne tombe jamais sur une page vide.
  void _preload(int i) {
    for (final j in [i, i + 1, i - 1, i + 2]) {
      if (j < 0 || j >= widget.mxcs.length) continue;
      final t = _thumb(widget.mxcs[j]);
      final f = _full(widget.mxcs[j]);
      if (t != null) precacheImage(t, context, onError: (_, _) {});
      if (f != null) precacheImage(f, context, onError: (_, _) {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final n = widget.mxcs.length;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: n > 1 ? Text('${_i + 1} / $n') : null,
        actions: [
          if (!kIsWeb)
            IconButton(
              tooltip: 'Enregistrer',
              icon: const Icon(Icons.download_rounded),
              onPressed: () => saveMedia(context, widget.mxcs[_i], 'photo-${DateTime.now().millisecondsSinceEpoch}.jpg'),
            ),
        ],
      ),
      body: PageView.builder(
        controller: _ctrl,
        itemCount: n,
        // zoomé : le doigt déplace la photo ; sinon il passe à la suivante (plus de conflit qui fait accrocher)
        physics: _zoomed ? const NeverScrollableScrollPhysics() : const PageScrollPhysics(parent: BouncingScrollPhysics()),
        allowImplicitScrolling: true,
        onPageChanged: (i) {
          setState(() {
            _i = i;
            _zoomed = false;
          });
          _preload(i);
        },
        itemBuilder: (_, i) => _ZoomPhoto(
          key: ValueKey(widget.mxcs[i]),
          full: _full(widget.mxcs[i]),
          thumb: _thumb(widget.mxcs[i]),
          onZoom: (z) {
            if (z != _zoomed) setState(() => _zoomed = z);
          },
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
                : Stack(fit: StackFit.expand, children: [
                    thumb,
                    const Center(child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white70))),
                  ]),
            errorBuilder: (_, _, _) => thumb,
          );
    return GestureDetector(
      onDoubleTapDown: (d) => _tap = d.localPosition,
      onDoubleTap: () {
        if (_t.value.getMaxScaleOnAxis() > 1.05) {
          _animateTo(Matrix4.identity());
        } else {
          const z = 2.5;
          _animateTo(Matrix4.identity()
            ..translateByDouble(-_tap.dx * (z - 1), -_tap.dy * (z - 1), 0, 1)
            ..scaleByDouble(z, z, 1, 1));
        }
      },
      child: InteractiveViewer(
        transformationController: _t,
        maxScale: 5,
        onInteractionEnd: (_) => _changed(),
        child: SizedBox.expand(child: img),
      ),
    );
  }
}
