import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/app.dart';
import '../common/widgets.dart';
import 'images.dart';
import 'pdf_page.dart';
import 'save.dart';
import 'video_page.dart';
import 'web_download.dart';

/// Type d'un fichier d'après son nom (envoi et ouverture) : tous les formats courants.
const fileMimes = {
  // documents
  'pdf': 'application/pdf',
  'doc': 'application/msword',
  'docx': 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  'xls': 'application/vnd.ms-excel',
  'xlsx': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
  'ppt': 'application/vnd.ms-powerpoint',
  'pptx': 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
  'odt': 'application/vnd.oasis.opendocument.text',
  'ods': 'application/vnd.oasis.opendocument.spreadsheet',
  'odp': 'application/vnd.oasis.opendocument.presentation',
  'rtf': 'application/rtf',
  'epub': 'application/epub+zip',
  'pages': 'application/vnd.apple.pages',
  'numbers': 'application/vnd.apple.numbers',
  'key': 'application/vnd.apple.keynote',
  // texte
  'txt': 'text/plain',
  'log': 'text/plain',
  'md': 'text/markdown',
  'csv': 'text/csv',
  'tsv': 'text/tab-separated-values',
  'json': 'application/json',
  'xml': 'application/xml',
  'html': 'text/html',
  'htm': 'text/html',
  'ics': 'text/calendar',
  'vcf': 'text/vcard',
  'eml': 'message/rfc822',
  'srt': 'text/plain',
  'ini': 'text/plain',
  'yaml': 'text/yaml',
  'yml': 'text/yaml',
  // archives et applis
  'zip': 'application/zip',
  'rar': 'application/vnd.rar',
  '7z': 'application/x-7z-compressed',
  'tar': 'application/x-tar',
  'gz': 'application/gzip',
  'apk': 'application/vnd.android.package-archive',
  'exe': 'application/vnd.microsoft.portable-executable',
  'msi': 'application/x-msi',
  // images
  'jpg': 'image/jpeg',
  'jpeg': 'image/jpeg',
  'png': 'image/png',
  'gif': 'image/gif',
  'webp': 'image/webp',
  'bmp': 'image/bmp',
  'heic': 'image/heic',
  'heif': 'image/heif',
  'tif': 'image/tiff',
  'tiff': 'image/tiff',
  'svg': 'image/svg+xml',
  'psd': 'image/vnd.adobe.photoshop',
  // vidéo
  'mp4': 'video/mp4',
  'mov': 'video/quicktime',
  'm4v': 'video/x-m4v',
  'mkv': 'video/x-matroska',
  'avi': 'video/x-msvideo',
  'webm': 'video/webm',
  '3gp': 'video/3gpp',
  // audio
  'mp3': 'audio/mpeg',
  'm4a': 'audio/mp4',
  'aac': 'audio/aac',
  'wav': 'audio/wav',
  'ogg': 'audio/ogg',
  'opus': 'audio/opus',
  'flac': 'audio/flac',
  'amr': 'audio/amr',
};

String extOf(String name) => name.contains('.') ? name.split('.').last.toLowerCase().trim() : '';

/// Type d'un fichier : d'après son extension, sinon celui donné, sinon « binaire ».
String mimeForName(String name, [String? given]) {
  final m = fileMimes[extOf(name)];
  if (m != null) return m;
  if (given != null && given.isNotEmpty && given != 'application/octet-stream') return given;
  return 'application/octet-stream';
}

/// Comment l'appli ouvre ce fichier : pdf, image, texte (lus dans l'appli), sinon autre appli.
String openKind(String name, String? mime) {
  final m = mimeForName(name, mime);
  if (m == 'application/pdf') return 'pdf';
  // vidéos courantes : lues dans l'appli (les formats rares partent vers une autre appli)
  if (const {'video/mp4', 'video/quicktime', 'video/x-m4v', 'video/webm', 'video/3gpp'}.contains(m)) return 'video';
  // musique, mémos : lus dans l'appli (même lecteur que les vidéos)
  if (const {'audio/mpeg', 'audio/mp4', 'audio/aac', 'audio/wav', 'audio/ogg', 'audio/opus', 'audio/flac'}.contains(m)) return 'audio';
  if (const {'image/jpeg', 'image/png', 'image/gif', 'image/webp', 'image/bmp'}.contains(m)) return 'image';
  if (m.startsWith('text/') || const {'application/json', 'application/xml'}.contains(m)) {
    return m == 'text/vcard' || m == 'text/calendar' || m == 'text/html' ? 'other' : 'text';
  }
  return 'other';
}

String _cleanName(String body) => body.replaceFirst(RegExp(r'^(📎|🎬|🎵)\s*'), '').trim();

/// Toucher un fichier reçu : ouvert dans l'appli quand c'est possible (PDF, images, textes),
/// sinon proposé à une autre appli du téléphone ou du PC (Word, Excel, lecteur vidéo, archives…).
Future<void> openFileMsg(BuildContext context, Msg m) async {
  final mxc = m.mxc;
  if (mxc == null) return;
  var name = _cleanName(m.body);
  if (name.isEmpty) name = 'fichier';
  final mime = mimeForName(name, m.mimetype);
  if (!name.contains('.')) {
    final ext = fileMimes.entries.where((e) => e.value == mime).firstOrNull?.key;
    if (ext != null) name = '$name.$ext';
  }
  await openMedia(context, mxc, name, mime);
}

/// Ouvre un fichier du serveur (conversation ou Cloud) : dans l'appli si possible, sinon ailleurs.
/// [gallery] : autres photos à faire défiler (Cloud), [initial] : place de celle-ci.
Future<void> openMedia(BuildContext context, String mxc, String name, String mime, {List<String>? gallery, int initial = 0}) async {
  switch (openKind(name, mime)) {
    case 'pdf':
      await Navigator.of(context).push(MaterialPageRoute(builder: (_) => PdfPage(mxc: mxc, name: name)));
    case 'image':
      await Navigator.of(context)
          .push(MaterialPageRoute(builder: (_) => GalleryPage(mxcs: gallery ?? [mxc], initial: gallery == null ? 0 : initial)));
    case 'video' || 'audio' when !kIsWeb:
      await Navigator.of(context).push(MaterialPageRoute(
          builder: (ctx) => VideoPage(mxc: mxc, name: name, mime: mime, onMore: () => openElsewhere(ctx, mxc, name, mime))));
    case 'text':
      await Navigator.of(context).push(MaterialPageRoute(builder: (_) => TextFilePage(mxc: mxc, name: name, mime: mime)));
    default:
      await openElsewhere(context, mxc, name, mime);
  }
}

/// Copie temporaire (cache de l'appli) pour la prêter à une autre appli.
Future<File> _temp(Uint8List bytes, String name) async {
  final dir = Directory('${(await getTemporaryDirectory()).path}${Platform.pathSeparator}fichiers');
  await dir.create(recursive: true);
  final f = File('${dir.path}${Platform.pathSeparator}$name');
  await f.writeAsBytes(bytes);
  return f;
}

/// Fichier que l'appli ne lit pas elle-même : « Ouvrir avec… » (téléphone), appli par défaut (PC),
/// téléchargement (web). Toujours possible aussi : l'enregistrer.
/// [bytes] : fichier déjà en mémoire (pièce jointe d'e-mail) ; [mxc] est alors ignoré.
Future<void> openElsewhere(BuildContext context, String mxc, String name, String mime, {Uint8List? bytes}) async {
  final android = !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  final choice = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
          child: Text(name, textAlign: TextAlign.center, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
        ),
        if (kIsWeb) ...[
          ListTile(
            leading: const Icon(Icons.download_rounded),
            title: const Text('Télécharger'),
            onTap: () => Navigator.pop(ctx, 'web'),
          ),
          ListTile(
            leading: const Icon(Icons.save_as_outlined),
            title: const Text('Enregistrer sous…'),
            onTap: () => Navigator.pop(ctx, 'saveas'),
          ),
        ] else ...[
          ListTile(
            leading: const Icon(Icons.open_in_new_rounded),
            title: Text(android ? 'Ouvrir avec…' : 'Ouvrir'),
            subtitle: Text(android ? 'Dans l\'appli de ton choix' : 'Avec l\'appli habituelle de l\'ordinateur'),
            onTap: () => Navigator.pop(ctx, 'open'),
          ),
          if (android)
            ListTile(
              leading: const Icon(Icons.ios_share_rounded),
              title: const Text('Partager'),
              onTap: () => Navigator.pop(ctx, 'share'),
            ),
          ListTile(
            leading: const Icon(Icons.save_as_outlined),
            title: const Text('Enregistrer sous…'),
            subtitle: const Text('Choisir le dossier et le nom'),
            onTap: () => Navigator.pop(ctx, 'saveas'),
          ),
          ListTile(
            leading: const Icon(Icons.download_rounded),
            title: const Text('Enregistrer'),
            subtitle: Text(store.settings.mediaFolder == 'pictures' ? 'Images / Messagerie' : 'Téléchargements / Messagerie'),
            onTap: () => Navigator.pop(ctx, 'save'),
          ),
        ],
      ]),
    ),
  );
  if (choice == null || !context.mounted) return;
  if (choice == 'save') return saveMedia(context, mxc, name, bytes: bytes);
  if (choice == 'saveas') return saveAs(context, mxc, name, mime, bytes: bytes);
  try {
    final data = bytes ?? await store.api!.download(mxc);
    if (choice == 'web') {
      downloadBytes(data, name, mime);
      return;
    }
    final f = await _temp(data, name);
    if (android) {
      await const MethodChannel('fr.louis.messagerie/snap')
          .invokeMethod(choice == 'share' ? 'shareFile' : 'openFile', {'path': f.path, 'mime': mime});
    } else if (!await launchUrl(Uri.file(f.path))) {
      throw Exception('aucune appli');
    }
  } catch (_) {
    if (context.mounted) toast(context, 'Aucune appli pour ouvrir ce fichier : enregistre-le');
  }
}

/// Pièce jointe d'e-mail (déjà en mémoire) : lue dans l'appli quand c'est possible (PDF, image, texte),
/// sinon « Ouvrir avec… », « Partager », « Enregistrer ».
Future<void> openBytes(BuildContext context, Uint8List bytes, String name, String? mime) async {
  final m = mimeForName(name, mime);
  if (!name.contains('.')) {
    final ext = fileMimes.entries.where((e) => e.value == m).firstOrNull?.key;
    if (ext != null) name = '$name.$ext';
  }
  switch (openKind(name, m)) {
    case 'pdf':
      await Navigator.of(context).push(MaterialPageRoute(builder: (_) => PdfPage(mxc: '', name: name, bytes: bytes)));
    case 'image':
      await Navigator.of(context).push(MaterialPageRoute(builder: (_) => ImageBytesPage(bytes: bytes, name: name, mime: m)));
    case 'text':
      await Navigator.of(context).push(MaterialPageRoute(builder: (_) => TextFilePage(mxc: '', name: name, mime: m, bytes: bytes)));
    default:
      await openElsewhere(context, '', name, m, bytes: bytes);
  }
}

/// Une image en mémoire (pièce jointe d'e-mail), plein écran, zoom au pincement ou à la molette.
class ImageBytesPage extends StatelessWidget {
  final Uint8List bytes;
  final String name;
  final String mime;
  const ImageBytesPage({super.key, required this.bytes, required this.name, required this.mime});
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            tooltip: kIsWeb ? 'Télécharger' : 'Ouvrir avec… / Enregistrer',
            icon: const Icon(Icons.more_horiz_rounded),
            onPressed: () => openElsewhere(context, '', name, mime, bytes: bytes),
          ),
        ],
      ),
      body: InteractiveViewer(
        maxScale: 6,
        child: Center(
          child: Image.memory(bytes,
              errorBuilder: (_, _, _) => const Text('Image illisible ici : enregistre-la', style: TextStyle(color: Colors.white70))),
        ),
      ),
    );
  }
}

/// Fichier texte (notes, CSV, code, journal…) lu directement dans l'appli, texte sélectionnable.
class TextFilePage extends StatefulWidget {
  final String mxc;
  final String name;
  final String mime;
  final Uint8List? bytes; // déjà en mémoire (pièce jointe d'e-mail)
  const TextFilePage({super.key, required this.mxc, required this.name, required this.mime, this.bytes});
  @override
  State<TextFilePage> createState() => _TextFilePageState();
}

class _TextFilePageState extends State<TextFilePage> {
  String? _text;
  bool _failed = false;
  bool _cut = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final b = widget.bytes ?? await store.api!.download(widget.mxc);
      const max = 512 * 1024; // au-delà, le début suffit à le lire ; le fichier entier s'enregistre
      final t = utf8.decode(b.length > max ? b.sublist(0, max) : b, allowMalformed: true);
      if (mounted) {
        setState(() {
          _text = t;
          _cut = b.length > max;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final mono = !const {'text/plain', 'text/markdown'}.contains(widget.mime);
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.name, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          if (_text != null)
            IconButton(
              tooltip: 'Copier le texte',
              icon: const Icon(Icons.copy_rounded),
              onPressed: () {
                Clipboard.setData(ClipboardData(text: _text!));
                toast(context, 'Texte copié');
              },
            ),
          IconButton(
            tooltip: kIsWeb ? 'Télécharger' : 'Ouvrir avec… / Enregistrer',
            icon: const Icon(Icons.more_horiz_rounded),
            onPressed: () => openElsewhere(context, widget.mxc, widget.name, widget.mime, bytes: widget.bytes),
          ),
        ],
      ),
      body: _failed
          ? const Center(child: Text('Fichier introuvable (connexion ?)'))
          : _text == null
              ? const Center(child: CircularProgressIndicator())
              : SelectionArea(
                  child: ListView(padding: const EdgeInsets.all(16), children: [
                    Text(_text!,
                        style: TextStyle(fontFamily: mono ? 'monospace' : null, fontSize: mono ? 13 : 15.5, height: 1.4)),
                    if (_cut)
                      Padding(
                        padding: const EdgeInsets.only(top: 16),
                        child: Text('… (début du fichier seulement : enregistre-le pour tout lire)',
                            style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
                      ),
                  ]),
                ),
    );
  }
}
