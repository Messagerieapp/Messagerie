import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/app.dart';
import '../common/widgets.dart';
import 'save.dart';

/// Un PDF reçu ? On l'ouvre ici plutôt que de le télécharger.
bool isPdf(Msg m) =>
    m.mxc != null &&
    ((m.mimetype ?? '').toLowerCase() == 'application/pdf' || m.body.toLowerCase().trim().endsWith('.pdf'));

/// Visionneuse PDF intégrée : pages qui défilent, zoom au pincement ou double-toucher,
/// numéro de page, et en haut : partager (téléphone) ou ouvrir (PC), enregistrer.
class PdfPage extends StatefulWidget {
  final String mxc;
  final String name;
  final Uint8List? bytes; // déjà en mémoire (pièce jointe d'e-mail)
  const PdfPage({super.key, required this.mxc, required this.name, this.bytes});
  @override
  State<PdfPage> createState() => _PdfPageState();
}

class _PdfPageState extends State<PdfPage> {
  final _controller = PdfViewerController();
  Uint8List? _bytes;
  bool _failed = false;
  int _page = 1;
  int _pages = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final b = widget.bytes ?? await store.api!.download(widget.mxc);
      if (mounted) setState(() => _bytes = b);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  String get _fileName => widget.name.toLowerCase().endsWith('.pdf') ? widget.name : '${widget.name}.pdf';

  /// Une copie dans le cache de l'appli (pour la partager ou l'ouvrir ailleurs).
  Future<File> _temp() async {
    final dir = Directory('${(await getTemporaryDirectory()).path}${Platform.pathSeparator}pdf');
    await dir.create(recursive: true);
    final f = File('${dir.path}${Platform.pathSeparator}$_fileName');
    await f.writeAsBytes(_bytes!);
    return f;
  }

  Future<void> _share() async {
    if (_bytes == null) return;
    try {
      final f = await _temp();
      if (Platform.isAndroid) {
        await const MethodChannel('fr.louis.messagerie/snap')
            .invokeMethod('shareFile', {'path': f.path, 'mime': 'application/pdf'});
      } else {
        // PC : ouvert dans le lecteur PDF habituel (imprimer, signer…)
        await launchUrl(Uri.file(f.path));
      }
    } catch (_) {
      if (mounted) toast(context, 'Impossible de partager ce PDF');
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final android = !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.name, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          if (!kIsWeb && _bytes != null) ...[
            IconButton(
              tooltip: android ? 'Partager' : 'Ouvrir avec…',
              icon: Icon(android ? Icons.ios_share_rounded : Icons.open_in_new_rounded),
              onPressed: _share,
            ),
            PopupMenuButton<String>(
              tooltip: 'Enregistrer',
              icon: const Icon(Icons.download_rounded),
              onSelected: (v) => v == 'as'
                  ? saveAs(context, widget.mxc, _fileName, 'application/pdf', bytes: widget.bytes)
                  : saveMedia(context, widget.mxc, _fileName, bytes: widget.bytes),
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'save', child: Text('Enregistrer (Téléchargements / Messagerie)')),
                PopupMenuItem(value: 'as', child: Text('Enregistrer sous… (choisir le dossier)')),
              ],
            ),
          ],
        ],
      ),
      backgroundColor: scheme.surfaceContainerHighest,
      body: _failed
          ? Center(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.picture_as_pdf_outlined, size: 48),
                const SizedBox(height: 8),
                const Text('PDF introuvable (connexion ?)'),
                TextButton(
                  onPressed: () {
                    setState(() => _failed = false);
                    _load();
                  },
                  child: const Text('Réessayer'),
                ),
              ]),
            )
          : _bytes == null
              ? const Center(child: CircularProgressIndicator())
              : Stack(children: [
                  PdfViewer.data(
                    _bytes!,
                    sourceName: widget.bytes != null ? 'pj:${widget.name}:${widget.bytes!.length}' : widget.mxc,
                    controller: _controller,
                    params: PdfViewerParams(
                      backgroundColor: scheme.surfaceContainerHighest,
                      onViewerReady: (doc, _) {
                        if (mounted) setState(() => _pages = doc.pages.length);
                      },
                      onPageChanged: (n) {
                        if (n != null && mounted) setState(() => _page = n);
                      },
                      errorBannerBuilder: (context, error, stackTrace, ref) => Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text('Ce PDF ne peut pas être affiché ici. Enregistre-le pour l\'ouvrir.',
                              textAlign: TextAlign.center, style: TextStyle(color: scheme.onSurfaceVariant)),
                        ),
                      ),
                    ),
                  ),
                  if (_pages > 1)
                    Positioned(
                      bottom: 16,
                      right: 16,
                      child: SafeArea(
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                          decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(14)),
                          child: Text('$_page / $_pages', style: const TextStyle(color: Colors.white, fontSize: 13)),
                        ),
                      ),
                    ),
                ]),
    );
  }
}
