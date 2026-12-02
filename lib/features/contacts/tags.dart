import 'package:flutter/material.dart';

/// Étiquettes simples d'un contact : Pro, Perso, Famille.
const tagOrder = ['pro', 'perso', 'famille'];
const tagNames = {'pro': 'Pro', 'perso': 'Perso', 'famille': 'Famille'};
const tagIcons = {'pro': Icons.work_outline, 'perso': Icons.person_outline, 'famille': Icons.family_restroom};
const tagColors = {'pro': Color(0xFF0A84FF), 'perso': Color(0xFF30D158), 'famille': Color(0xFFFF9F0A)};

/// Résultat du choix : « none » = retirer l'étiquette, null = annulé.
Future<String?> pickTag(BuildContext context, {String? current, String? title}) {
  return showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text(title ?? 'Étiquette', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
        ),
        for (final t in tagOrder)
          ListTile(
            leading: Icon(tagIcons[t], color: tagColors[t]),
            title: Text(tagNames[t]!),
            trailing: current == t ? const Icon(Icons.check_rounded) : null,
            onTap: () => Navigator.pop(ctx, t),
          ),
        ListTile(
          leading: const Icon(Icons.label_off_outlined),
          title: const Text('Aucune étiquette'),
          trailing: current == null ? const Icon(Icons.check_rounded) : null,
          onTap: () => Navigator.pop(ctx, 'none'),
        ),
        const SizedBox(height: 8),
      ]),
    ),
  );
}

/// Petite pastille colorée « Pro » / « Famille »…
class TagBadge extends StatelessWidget {
  final String tag;
  const TagBadge(this.tag, {super.key});
  @override
  Widget build(BuildContext context) {
    final c = tagColors[tag] ?? Colors.grey;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1.5),
      decoration: BoxDecoration(color: c.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(8)),
      child: Text(tagNames[tag] ?? tag, style: TextStyle(fontSize: 11.5, color: c, fontWeight: FontWeight.w600)),
    );
  }
}
