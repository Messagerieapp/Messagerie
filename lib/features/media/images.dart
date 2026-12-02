import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/app.dart';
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

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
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
        onPageChanged: (i) => setState(() => _i = i),
        itemBuilder: (_, i) => Center(
          child: InteractiveViewer(maxScale: 5, child: MxcImage(widget.mxcs[i], fit: BoxFit.contain)),
        ),
      ),
    );
  }
}
