import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';

import '../../core/app.dart';
import '../common/widgets.dart';

/// Liste lue sur une photo (la liste de courses écrite sur le frigo…).
///
/// La lecture se fait SUR LE TÉLÉPHONE (Google ML Kit, alphabet latin, hors connexion) : la photo ne part
/// nulle part pour être lue. Très bien sur une écriture nette ou en capitales, moins sûr sur une écriture
/// très liée : c'est pourquoi on passe toujours par un écran de correction avant de créer la liste.
/// Android seulement (le PC et le web n'ont pas ce lecteur) : ailleurs l'option n'apparaît pas.
bool get photoListSupported => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

/// Nettoie les lignes lues : puces, cases, numéros, tirets enlevés ; bouts illisibles (1 caractère,
/// ponctuation seule) écartés ; doublons retirés. Une ligne « lait, œufs, pain » devient 3 lignes.
List<String> cleanOcrLines(List<String> raw) {
  final out = <String>[];
  final seen = <String>{};
  for (final r in raw) {
    for (var part in r.split(RegExp(r'\s*[,;]\s*'))) {
      part = part
          .replaceFirst(RegExp(r'^\s*([-–—*•·>+o□☐☑✓✔x]|\[ ?\]|\(?\d{1,2}[.)/-])\s+', caseSensitive: false), '')
          .replaceFirst(RegExp(r'^\s*[-–—*•·]\s*'), '')
          .trim();
      if (part.replaceAll(RegExp(r'[^A-Za-zÀ-ÿ0-9]'), '').length < 2) continue;
      final key = part.toLowerCase();
      if (!seen.add(key)) continue;
      out.add(part[0].toUpperCase() + part.substring(1));
    }
  }
  return out;
}

/// Photo nettoyée pour la lecture : redressée (sens de la prise de vue), réduite à [maxSide] pixels, en gris,
/// contraste étiré (stylo plus foncé, papier plus clair). Calcul hors de l'écran (pas de saccade).
Future<Uint8List?> cleanPhoto(Uint8List bytes, {int maxSide = 1024}) => compute(_clean, (bytes, maxSide));

Uint8List? _clean((Uint8List, int) a) {
  try {
    var im = img.decodeImage(a.$1);
    if (im == null) return null;
    im = img.bakeOrientation(im);
    final long = im.width > im.height ? im.width : im.height;
    if (long > a.$2) {
      im = im.width >= im.height ? img.copyResize(im, width: a.$2) : img.copyResize(im, height: a.$2);
    }
    im = img.grayscale(im);
    im = img.normalize(im, min: 0, max: 255);
    im = img.adjustColor(im, contrast: 1.25);
    return img.encodeJpg(im, quality: 88);
  } catch (_) {
    return null;
  }
}

/// Lecture par le serveur de la maison (modèle libre d'écriture manuscrite sur le Raspberry) : bien meilleure
/// que le téléphone, mais prend 3 à 4 minutes sur un Pi 4 (mesuré). Absente, occupée ou en panne : null, le téléphone lit.
Future<(String, List<String>)?> _readOnServer(XFile f) async {
  try {
    final raw = await f.readAsBytes();
    final bytes = await cleanPhoto(raw) ?? raw;
    final j = await store.api!.postJson('/_lire_liste', {'image': base64Encode(bytes)}, timeout: const Duration(minutes: 5));
    final items = [for (final x in (j['items'] is List ? j['items'] as List : const [])) if (x is String && x.trim().isNotEmpty) x.trim()];
    if (items.isEmpty) return null;
    var title = '${j['title'] ?? ''}'.trim();
    // le titre écrit en haut (« Courses ») arrive parfois comme premier élément
    if (title.isEmpty && items.length > 1 && isListTitle(items.first)) title = items.removeAt(0);
    return (title, items);
  } catch (_) {
    return null;
  }
}

/// Fenêtre « Lecture de ta liste… » pendant que la maison lit ; « Lire avec le téléphone » n'attend pas.
Future<T?> _withWaiting<T>(BuildContext context, Future<T?> work) async {
  var skipped = false;
  final nav = Navigator.of(context);
  var open = true;
  unawaited(showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => AlertDialog(
      content: const Column(mainAxisSize: MainAxisSize.min, children: [
        SizedBox(height: 8),
        CircularProgressIndicator(),
        SizedBox(height: 16),
        Text('Lecture de ta liste…', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
        SizedBox(height: 6),
        Text('Ton serveur lit l\'écriture à la main : environ 3 à 4 minutes. Tu peux poser le téléphone, la liste s\'affichera toute seule.', textAlign: TextAlign.center),
      ]),
      actions: [
        TextButton(
          onPressed: () {
            skipped = true;
            open = false;
            Navigator.pop(ctx);
          },
          child: const Text('Lire avec le téléphone'),
        ),
      ],
    ),
  ).then((_) => open = false));
  final r = await Future.any([work, Future.doWhile(() async {
    await Future.delayed(const Duration(milliseconds: 200));
    return !skipped;
  }).then((_) => null)]);
  if (open) nav.pop();
  return skipped ? null : r;
}

bool isListTitle(String s) => RegExp(r'^(liste( de| des)?\s*)?(courses?|à faire|a faire|todo|to do|courses de la semaine|liste)\s*:?$',
        caseSensitive: false)
    .hasMatch(s.trim());

/// Prend la photo (ou la choisit dans la galerie) et la lit. Renvoie (titre lu, lignes, photo) ou null.
Future<(String, List<String>, XFile)?> readListPhoto(BuildContext context, {required bool camera}) async {
  XFile? f;
  try {
    f = await ImagePicker()
        .pickImage(source: camera ? ImageSource.camera : ImageSource.gallery, maxWidth: 2000, maxHeight: 2000, imageQuality: 88);
  } catch (_) {
    if (context.mounted) toast(context, 'Impossible d\'ouvrir ${camera ? 'l\'appareil photo' : 'la galerie'}');
    return null;
  }
  if (f == null) return null;
  if (!context.mounted) return null;
  final server = await _withWaiting(context, _readOnServer(f));
  if (server != null) return (server.$1, server.$2, f);
  final recognizer = TextRecognizer(script: TextRecognitionScript.latin);
  try {
    final r = await recognizer.processImage(InputImage.fromFilePath(f.path));
    // de haut en bas, puis de gauche à droite (une liste écrite en colonne)
    final lines = [for (final b in r.blocks) ...b.lines]
      ..sort((a, b) {
        final dy = a.boundingBox.top - b.boundingBox.top;
        if (dy.abs() > a.boundingBox.height / 2) return dy.sign.toInt();
        return (a.boundingBox.left - b.boundingBox.left).sign.toInt();
      });
    return ('', cleanOcrLines([for (final l in lines) l.text]), f);
  } catch (_) {
    if (context.mounted) toast(context, 'Lecture de la photo impossible : écris la liste à la main');
    return ('', <String>[], f);
  } finally {
    await recognizer.close();
  }
}

/// Écran de correction : on garde, corrige, supprime ou ajoute des lignes avant de créer la liste.
/// Renvoie (titre, lignes) ou null.
class OcrReviewPage extends StatefulWidget {
  final List<String> lines;
  final String title;
  final XFile? photo;
  const OcrReviewPage({super.key, required this.lines, this.title = 'Courses', this.photo});
  @override
  State<OcrReviewPage> createState() => _OcrReviewPageState();
}

class _OcrReviewPageState extends State<OcrReviewPage> {
  late final _title = TextEditingController(text: widget.title);
  late final List<TextEditingController> _rows = [for (final l in widget.lines) TextEditingController(text: l)];

  @override
  void dispose() {
    _title.dispose();
    for (final c in _rows) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final filled = _rows.where((c) => c.text.trim().isNotEmpty).length;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Vérifier la liste'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: FilledButton(
              onPressed: () => Navigator.pop(context, (_title.text.trim(), [
                for (final c in _rows)
                  if (c.text.trim().isNotEmpty) c.text.trim()
              ])),
              child: const Text('Créer'),
            ),
          ),
        ],
      ),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 32), children: [
        TextField(
          controller: _title,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(labelText: 'Nom de la liste', border: OutlineInputBorder()),
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: scheme.primaryContainer.withValues(alpha: 0.5), borderRadius: BorderRadius.circular(12)),
          child: Text(
            widget.lines.isEmpty
                ? 'Je n\'ai rien pu lire sur la photo (lumière, écriture très liée ?). Tape les lignes ci-dessous, ou reprends une photo plus nette et bien droite.'
                : 'Lu sur ta photo : ${widget.lines.length} ligne${widget.lines.length > 1 ? 's' : ''}. Corrige ce qui est mal lu, la croix retire une ligne.',
            style: TextStyle(fontSize: 13, color: scheme.onPrimaryContainer),
          ),
        ),
        const SizedBox(height: 8),
        for (var i = 0; i < _rows.length; i++)
          Row(children: [
            Icon(Icons.radio_button_unchecked_rounded, color: scheme.outline),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                controller: _rows[i],
                textCapitalization: TextCapitalization.sentences,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(isDense: true),
              ),
            ),
            IconButton(
              tooltip: 'Retirer',
              icon: Icon(Icons.close, size: 18, color: scheme.outline),
              onPressed: () => setState(() => _rows.removeAt(i).dispose()),
            ),
          ]),
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () => setState(() => _rows.add(TextEditingController())),
            icon: const Icon(Icons.add),
            label: const Text('Ajouter une ligne'),
          ),
        ),
        if (filled == 0)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text('Une liste vide sera créée : tu pourras la remplir ensuite.',
                style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
          ),
      ]),
    );
  }
}
