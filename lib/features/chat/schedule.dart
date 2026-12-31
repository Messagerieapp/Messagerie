import 'package:flutter/material.dart';

import '../../core/app.dart';
import '../../core/settings.dart';
import '../common/widgets.dart';

String _hm(DateTime d) => '${d.hour}h${d.minute.toString().padLeft(2, '0')}';

const _days = ['lundi', 'mardi', 'mercredi', 'jeudi', 'vendredi', 'samedi', 'dimanche'];

/// Choix rapide de l'heure d'envoi (« Demain 8h00 »…), ou date et heure au choix.
Future<DateTime?> pickScheduleTime(BuildContext context, {DateTime? initial}) async {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  DateTime at(int dayOffset, int h) => today.add(Duration(days: dayOffset, hours: h));
  final work = store.settings.nextWorkStart(now);
  final picks = <(String, DateTime)>[
    ('Dans 1 heure', now.add(const Duration(hours: 1))),
    if (now.hour < 19) ('Ce soir à 20h00', at(0, 20)),
    if (now.hour >= 17) ('Ce soir à minuit', DateTime(now.year, now.month, now.day + 1)),
    ('Demain à 8h00', at(1, 8)),
    ('Demain à 12h00', at(1, 12)),
    if (work.difference(at(1, 8)).inHours.abs() >= 1)
      ('Début de ma journée de travail (${_days[work.weekday - 1]} ${_hm(work)})', work),
    if (now.weekday != DateTime.monday) ('Lundi à 8h00', at((8 - now.weekday) % 7 == 0 ? 7 : (8 - now.weekday) % 7, 8)),
  ];
  final choice = await showModalBottomSheet<Object>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        const Padding(
          padding: EdgeInsets.only(bottom: 8),
          child: Text('Programmer l\'envoi', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
        ),
        for (final (label, d) in picks)
          ListTile(leading: const Icon(Icons.schedule_send), title: Text(label), onTap: () => Navigator.pop(ctx, d)),
        ListTile(
          leading: const Icon(Icons.edit_calendar_outlined),
          title: const Text('Choisir la date et l\'heure…'),
          onTap: () => Navigator.pop(ctx, 'custom'),
        ),
      ]),
    ),
  );
  if (choice is DateTime) return choice;
  if (choice != 'custom' || !context.mounted) return null;
  final start = initial ?? now.add(const Duration(hours: 1));
  final day = await showDatePicker(
    context: context,
    initialDate: start.isBefore(today) ? today : start,
    firstDate: today,
    lastDate: today.add(const Duration(days: 365)),
    helpText: 'Jour d\'envoi',
  );
  if (day == null || !context.mounted) return null;
  final time = await showTimePicker(
    context: context,
    initialTime: TimeOfDay.fromDateTime(start),
    helpText: 'Heure d\'envoi',
    builder: (ctx, child) => MediaQuery(data: MediaQuery.of(ctx).copyWith(alwaysUse24HourFormat: true), child: child!),
  );
  if (time == null) return null;
  final d = DateTime(day.year, day.month, day.day, time.hour, time.minute);
  if (!d.isAfter(DateTime.now())) {
    if (context.mounted) toast(context, 'Cette heure est déjà passée');
    return null;
  }
  return d;
}

/// Modifier un message programmé : texte et heure.
Future<void> editOutbox(BuildContext context, OutboxItem item) async {
  final r = await _editDialog(context, item.text, item.at == null ? null : DateTime.fromMillisecondsSinceEpoch(item.at!));
  if (r != null) await store.updateOutbox(item, text: r.$1, at: r.$2);
}

/// Même fenêtre pour un envoi à plusieurs. null : rien à changer.
Future<(String, DateTime)?> editScheduled(BuildContext context, {required String text, required DateTime at}) async {
  final r = await _editDialog(context, text, at);
  return r == null ? null : (r.$1, r.$2 ?? at);
}

Future<(String, DateTime?)?> _editDialog(BuildContext context, String initial, DateTime? at) async {
  final ctrl = TextEditingController(text: initial);
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) => AlertDialog(
        title: const Text('Message programmé'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: ctrl, maxLines: 5, minLines: 1, autofocus: true),
          const SizedBox(height: 12),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.schedule_send),
            title: Text(at == null ? 'En attente (pas d\'heure)' : '${_days[at!.weekday - 1]} ${at!.day}/${at!.month} à ${_hm(at!)}'),
            trailing: const Text('Changer'),
            onTap: () async {
              final d = await pickScheduleTime(ctx, initial: at);
              if (d != null) set(() => at = d);
            },
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Enregistrer')),
        ],
      ),
    ),
  );
  final text = ctrl.text.trim();
  return ok == true && text.isNotEmpty ? (text, at) : null;
}

/// « aujourd'hui à 18h00 », « demain à 9h00 », « vendredi 5/12 à 9h00 ».
String whenLabel(DateTime at) {
  final now = DateTime.now();
  final days = DateTime(at.year, at.month, at.day).difference(DateTime(now.year, now.month, now.day)).inDays;
  final day = switch (days) {
    0 => 'aujourd\'hui',
    1 => 'demain',
    _ => '${_days[at.weekday - 1]} ${at.day}/${at.month}',
  };
  return '$day à ${_hm(at)}';
}
