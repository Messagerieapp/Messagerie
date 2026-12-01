import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/app.dart';
import '../common/widgets.dart';
import 'save.dart';

/// Choisir une photo (galerie ou appareil photo) et l'envoyer.
Future<void> pickAndSendImage(BuildContext context, RoomInfo room, {String? replyTo}) async {
  final mobile = !kIsWeb && (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS);
  ImageSource? source = ImageSource.gallery;
  if (mobile) {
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
