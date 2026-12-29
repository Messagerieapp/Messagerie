import 'package:flutter/material.dart';

import '../../core/app.dart';
import '../contacts/device_contacts.dart';
import 'agenda.dart';
import 'birthday_agenda.dart';

/// Rendez-vous du jour dans le bandeau de l'accueil, juste sous les anniversaires.
/// Toucher un rendez-vous l'ouvre dans Google Agenda ; glisser ou ✕ l'efface pour la journée, sur tous les appareils.
class AgendaBanners extends StatefulWidget {
  const AgendaBanners({super.key});

  @override
  State<AgendaBanners> createState() => _AgendaBannersState();
}

/// Un seul bandeau : le prochain rendez-vous, puis « + 2 autres aujourd'hui » qui déplie la journée.
class _AgendaBannersState extends State<AgendaBanners> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([Agenda.instance, store]),
      builder: (context, _) {
        final a = Agenda.instance;
        if (!store.settings.agendaBanner) return const SizedBox.shrink();
        if (a.shouldOffer) return const _Offer();
        final now = DateTime.now();
        final events = a.events;
        // déjà fêtés par le bandeau « Anniversaire de … » : pas deux fois le même
        final names = events.isEmpty
            ? const <String>{}
            : {
                for (final c in store.contacts(focus: false))
                  if (isBirthdayToday(store.cardOf(c.key)['birthday'] as String?)) AppStore.normalize(c.name),
              };
        final list = [for (final e in events) if (!store.birthdayDismissed(e.key) && !isKnownBirthday(e, names)) e];
        if (list.isEmpty) return const SizedBox.shrink();
        final more = list.length - 1;
        final today = DateTime(now.year, now.month, now.day).add(const Duration(days: 1));
        final allTomorrow = list.skip(1).every((e) => !e.begin.isBefore(today));
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final e in _open ? list : list.take(1)) _EventTile(event: e, now: now),
            if (more > 0)
              InkWell(
                onTap: () => setState(() => _open = !_open),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(72, 0, 16, 8),
                  child: Row(
                    children: [
                      Text(
                        _open
                            ? 'Replier'
                            : '+ $more autre${more > 1 ? 's' : ''} ${allTomorrow ? 'demain' : 'aujourd\'hui'}',
                        style: TextStyle(color: Theme.of(context).colorScheme.primary, fontWeight: FontWeight.w600),
                      ),
                      Icon(
                        _open ? Icons.expand_less_rounded : Icons.expand_more_rounded,
                        size: 18,
                        color: Theme.of(context).colorScheme.primary,
                      ),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _EventTile extends StatelessWidget {
  final AgendaEvent event;
  final DateTime now;
  const _EventTile({required this.event, required this.now});

  void _dismiss(BuildContext context) {
    final key = event.key;
    store.dismissBirthday(key);
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.hideCurrentSnackBar();
    messenger?.showSnackBar(
      SnackBar(
        content: Text('« ${event.title} » masqué pour aujourd\'hui'),
        duration: const Duration(seconds: 4),
        action: SnackBarAction(label: 'Annuler', onPressed: () => store.undoBirthday(key)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dot = event.color == null ? scheme.primary : Color(event.color! | 0xFF000000);
    final soon = !event.allDay && event.begin.isAfter(now) && event.begin.difference(now).inMinutes < 60;
    final when = agendaWhen(event, now);
    Widget bg(Alignment al) => Container(
      color: scheme.primary.withValues(alpha: 0.12),
      alignment: al,
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.check_rounded, color: scheme.primary),
          const SizedBox(width: 6),
          Text('Vu', style: TextStyle(color: scheme.primary, fontWeight: FontWeight.w600)),
        ],
      ),
    );
    return Dismissible(
      key: ValueKey('agenda-${event.key}'),
      background: bg(Alignment.centerLeft),
      secondaryBackground: bg(Alignment.centerRight),
      onDismissed: (_) => _dismiss(context),
      child: ListTile(
        leading: SizedBox(
          width: 26,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              const Text('📅', style: TextStyle(fontSize: 24)),
              Positioned(
                right: -2,
                bottom: 0,
                child: Container(
                  width: 10,
                  height: 10,
                  decoration: BoxDecoration(
                    color: dot,
                    shape: BoxShape.circle,
                    border: Border.all(color: scheme.surface, width: 1.5),
                  ),
                ),
              ),
            ],
          ),
        ),
        title: Text(event.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: Text(
          event.location.isEmpty ? when : '$when · ${event.location}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: soon ? TextStyle(color: scheme.primary, fontWeight: FontWeight.w600) : null,
        ),
        onTap: () => Agenda.instance.open(event),
        trailing: IconButton(
          tooltip: 'Masquer pour aujourd\'hui',
          visualDensity: VisualDensity.compact,
          icon: Icon(Icons.close_rounded, size: 18, color: scheme.onSurfaceVariant),
          onPressed: () => _dismiss(context),
        ),
      ),
    );
  }
}

/// Première fois sur le téléphone : « Afficher ton agenda ici ? » en un geste.
class _Offer extends StatelessWidget {
  const _Offer();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ListTile(
      leading: const Text('📅', style: TextStyle(fontSize: 24)),
      title: const Text('Voir ton agenda ici ?'),
      subtitle: const Text('Tes rendez-vous du jour, comme les anniversaires'),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          FilledButton.tonal(onPressed: () => Agenda.instance.ask(), child: const Text('Oui')),
          IconButton(
            tooltip: 'Plus tard (Réglages › Conversations)',
            visualDensity: VisualDensity.compact,
            icon: Icon(Icons.close_rounded, size: 18, color: scheme.onSurfaceVariant),
            onPressed: () => Agenda.instance.declineOffer(),
          ),
        ],
      ),
    );
  }
}
