import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/app.dart';
import '../common/widgets.dart';

/// Texte d'un message que l'on peut copier : le message lui-même, ou la légende d'une photo, vidéo ou fichier.
String? copyableText(Msg msg) {
  if (msg.deleted) return null;
  final text = msg.msgtype == 'm.text' ? msg.body : msg.caption;
  return text == null || text.trim().isEmpty ? null : text;
}

/// « Copier une partie » : le message en grand, on sélectionne ce qu'on veut, un seul bouton en bas sous le pouce.
/// Sans sélection, le bouton copie tout.
Future<void> showCopyPart(BuildContext context, String text) async {
  final picked = await showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    enableDrag: false, // étirer la sélection vers le bas ne doit pas fermer le panneau
    builder: (_) => _CopyPart(text: text),
  );
  if (picked == null) return;
  await Clipboard.setData(ClipboardData(text: picked));
  if (context.mounted) toast(context, 'Copié');
}

class _CopyPart extends StatefulWidget {
  final String text;
  const _CopyPart({required this.text});
  @override
  State<_CopyPart> createState() => _CopyPartState();
}

class _CopyPartState extends State<_CopyPart> {
  String _part = '';

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 8, 0),
              child: Row(children: [
                const Expanded(child: Text('Copier une partie', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600))),
                IconButton(tooltip: 'Fermer', icon: const Icon(Icons.close_rounded), onPressed: () => Navigator.pop(context)),
              ]),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text('Appui long sur un mot, puis étire la sélection.', style: TextStyle(fontSize: 13, color: muted)),
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
                child: SelectableText(
                  widget.text,
                  style: const TextStyle(fontSize: 19, height: 1.45),
                  onSelectionChanged: (s, _) {
                    final len = widget.text.length;
                    final part = s.isValid ? widget.text.substring(math.min(s.start, len), math.min(s.end, len)) : '';
                    if (part != _part) setState(() => _part = part);
                  },
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
              // le bouton fait partie de la zone de texte : le toucher n'efface pas la sélection
              child: TextFieldTapRegion(
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50)),
                  icon: const Icon(Icons.copy_rounded),
                  label: Text(_part.isEmpty ? 'Tout copier' : 'Copier la sélection'),
                  onPressed: () => Navigator.pop(context, _part.isEmpty ? widget.text : _part),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
