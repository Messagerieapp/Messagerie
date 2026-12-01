import 'package:flutter/material.dart';

import '../../core/app.dart';

/// Pro / perso : un bouton en haut de la liste, quatre choix clairs.
const focusModes = {
  'on': ('Tout voir', 'Rien ne m\'échappe, pro et perso', Icons.visibility_outlined),
  'auto': ('Automatique', 'Le pro se coupe en dehors de mes horaires', Icons.schedule),
  'work_off': ('Off travail', 'Le pro est coupé, sauf mes exceptions', Icons.work_off_outlined),
  'all_off': ('Totalement off', 'Le pro est coupé, exceptions comprises', Icons.do_not_disturb_on_outlined),
};

String _hm(int m) => '${m ~/ 60}h${(m % 60).toString().padLeft(2, '0')}';

/// Icône de la barre du haut : mallette barrée quand le pro est coupé.
class FocusButton extends StatelessWidget {
  const FocusButton({super.key});
  @override
  Widget build(BuildContext context) {
    final s = store.settings;
    final muted = s.proMuted(DateTime.now());
    final color = muted ? const Color(0xFF5856D6) : null;
    return IconButton(
      tooltip: 'Pro / perso : ${focusModes[s.focusMode]?.$1 ?? ''}',
      icon: Icon(muted ? Icons.work_off_rounded : Icons.work_outline_rounded, color: color),
      onPressed: () => showFocusSheet(context),
    );
  }
}

Future<void> showFocusSheet(BuildContext context) {
  return showModalBottomSheet(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (ctx) => StatefulBuilder(builder: (ctx, setSt) {
      final s = store.settings;
      final scheme = Theme.of(ctx).colorScheme;
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Text('Pro / perso', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
            const SizedBox(height: 4),
            Text('Horaires de travail : ${_hm(s.workStart)} – ${_hm(s.workEnd)}, du lundi au vendredi',
                style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13)),
            const SizedBox(height: 12),
            for (final e in focusModes.entries)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: ListTile(
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  tileColor: s.focusMode == e.key ? scheme.primaryContainer : scheme.surfaceContainerHighest.withValues(alpha: 0.4),
                  leading: Icon(e.value.$3),
                  title: Text(e.value.$1, style: const TextStyle(fontWeight: FontWeight.w600)),
                  subtitle: Text(e.value.$2),
                  trailing: s.focusMode == e.key ? Icon(Icons.check_circle, color: scheme.primary) : null,
                  onTap: () async {
                    await store.setFocusMode(e.key);
                    if (ctx.mounted) Navigator.pop(ctx);
                  },
                ),
              ),
            const SizedBox(height: 4),
            Text('Une identité devient « Pro » depuis la fiche du contact (bouton Pro / Perso).',
                textAlign: TextAlign.center, style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12)),
          ]),
        ),
      );
    }),
  );
}

/// Envoi vers une identité pro hors horaires : programmer, forcer ou mettre en attente.
/// Retourne 'schedule', 'force', 'hold' ou null (annulé).
Future<String?> askOutsideHours(BuildContext context, String name) {
  final next = store.settings.nextWorkStart(DateTime.now());
  final now = DateTime.now();
  final tomorrow = DateTime(now.year, now.month, now.day).add(const Duration(days: 1));
  final when = DateTime(next.year, next.month, next.day) == tomorrow
      ? 'demain ${_hm(next.hour * 60 + next.minute)}'
      : '${const ['lundi', 'mardi', 'mercredi', 'jeudi', 'vendredi', 'samedi', 'dimanche'][next.weekday - 1]} ${_hm(next.hour * 60 + next.minute)}';
  return showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.nightlight_round, size: 32, color: Color(0xFF5856D6)),
          const SizedBox(height: 8),
          Text('C\'est en dehors des horaires pro de $name', textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: () => Navigator.pop(ctx, 'schedule'),
            icon: const Icon(Icons.schedule_send),
            label: Padding(padding: const EdgeInsets.all(10), child: Text('Programmer pour $when')),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: () => Navigator.pop(ctx, 'hold'),
            icon: const Icon(Icons.inbox_outlined),
            label: const Padding(padding: EdgeInsets.all(10), child: Text('Mettre en attente')),
          ),
          TextButton(onPressed: () => Navigator.pop(ctx, 'force'), child: const Text('Envoyer quand même')),
        ]),
      ),
    ),
  );
}
