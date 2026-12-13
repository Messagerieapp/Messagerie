import 'package:flutter/material.dart';

import '../../core/app.dart';
import '../common/widgets.dart';

/// « Coupées jusqu'à 18:30 », « Coupées jusqu'à demain 08:00 », « Coupées ».
String mutedLabel(int until, [DateTime? now]) {
  if (until == 0) return 'Notifications coupées';
  final n = now ?? DateTime.now();
  final t = DateTime.fromMillisecondsSinceEpoch(until);
  final hm = '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
  final today = DateTime(n.year, n.month, n.day);
  final day = DateTime(t.year, t.month, t.day).difference(today).inDays;
  final when = day == 0
      ? hm
      : day == 1
          ? 'demain $hm'
          : '${t.day.toString().padLeft(2, '0')}/${t.month.toString().padLeft(2, '0')} $hm';
  return 'Coupées jusqu\'à $when';
}

/// Couper (1 h, 8 h, 1 semaine, toujours) ou réactiver les notifications d'une conversation.
Future<void> muteMenu(BuildContext context, Contact c) async {
  final until = store.mutedUntil(c.key);
  if (until != null) {
    await store.setConvMuted(c.key, on: false);
    if (context.mounted) toast(context, 'Notifications réactivées pour ${c.name}');
    return;
  }
  final d = await showModalBottomSheet<Duration?>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
          child: Text('Couper les notifications de ${c.name}',
              textAlign: TextAlign.center, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
        ),
        for (final (label, dur) in const [
          ('1 heure', Duration(hours: 1)),
          ('8 heures', Duration(hours: 8)),
          ('1 semaine', Duration(days: 7)),
          ('Toujours', Duration.zero),
        ])
          ListTile(
            leading: const Icon(Icons.notifications_off_outlined),
            title: Text(label),
            onTap: () => Navigator.pop(ctx, dur),
          ),
      ]),
    ),
  );
  if (d == null) return;
  await store.setConvMuted(c.key, d: d == Duration.zero ? null : d);
  final u = store.mutedUntil(c.key);
  if (context.mounted && u != null) toast(context, '${mutedLabel(u)} · ${c.name}');
}
