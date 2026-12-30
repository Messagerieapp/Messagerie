import 'package:flutter/material.dart';

import '../../core/app.dart';
import '../contacts/reach.dart';
import '../mail/mail_page.dart';
import 'parcels.dart';

/// Bandeau de l'accueil : « Ton colis arrive aujourd'hui ». Toucher ouvre le message ou l'e-mail d'origine.
class ParcelBanner extends StatefulWidget {
  final void Function(String contactKey) onOpen;
  const ParcelBanner({super.key, required this.onOpen});

  @override
  State<ParcelBanner> createState() => _ParcelBannerState();
}

class _ParcelBannerState extends State<ParcelBanner> {
  bool _open = false;

  void _tap(Parcel p) {
    final room = p.roomId == null ? null : store.rooms[p.roomId];
    if (room != null) return widget.onOpen(store.contactKeyOf(room));
    if (p.mail != null) Navigator.of(context).push(MaterialPageRoute(builder: (_) => MailReadPage(item: p.mail!)));
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([store, Parcels.instance]),
      builder: (context, _) {
        final now = DateTime.now();
        final list = Parcels.instance.current(now: now);
        if (list.isEmpty) return const SizedBox.shrink();
        final more = list.length - 1;
        final color = Theme.of(context).colorScheme.primary;
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final p in _open ? list : list.take(1)) ParcelTile(parcel: p, now: now, onTap: () => _tap(p)),
            if (more > 0)
              InkWell(
                onTap: () => setState(() => _open = !_open),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(72, 0, 16, 8),
                  child: Row(
                    children: [
                      Text(
                        _open ? 'Replier' : '+ $more autre${more > 1 ? 's' : ''} colis',
                        style: TextStyle(color: color, fontWeight: FontWeight.w600),
                      ),
                      Icon(_open ? Icons.expand_less_rounded : Icons.expand_more_rounded, size: 18, color: color),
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

class ParcelTile extends StatelessWidget {
  final Parcel parcel;
  final DateTime now;
  final VoidCallback onTap;
  const ParcelTile({super.key, required this.parcel, required this.now, required this.onTap});

  void _dismiss(BuildContext context) {
    final key = parcel.key;
    store.dismissParcel(key, parcel.sent.millisecondsSinceEpoch);
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.hideCurrentSnackBar();
    messenger?.showSnackBar(
      SnackBar(
        content: Text('Colis ${parcel.carrier} effacé'),
        duration: const Duration(seconds: 4),
        action: SnackBarAction(label: 'Annuler', onPressed: () => store.undoParcel(key)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    Widget bg(Alignment a) => Container(
      color: scheme.primary.withValues(alpha: 0.12),
      alignment: a,
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.check_rounded, color: scheme.primary),
          const SizedBox(width: 6),
          Text('Reçu', style: TextStyle(color: scheme.primary, fontWeight: FontWeight.w600)),
        ],
      ),
    );
    final url = parcel.trackUrl;
    return Dismissible(
      key: ValueKey('colis-${parcel.key}-${parcel.sent.millisecondsSinceEpoch}'),
      background: bg(Alignment.centerLeft),
      secondaryBackground: bg(Alignment.centerRight),
      onDismissed: (_) => _dismiss(context),
      child: ListTile(
        leading: const Text('📦', style: TextStyle(fontSize: 24)),
        title: Text(parcelTitle(parcel, now), maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: Text(parcel.text, maxLines: 1, overflow: TextOverflow.ellipsis),
        onTap: onTap,
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            // adresse officielle de La Poste, jamais le lien du message
            if (url != null) TextButton(onPressed: () => openUrl(context, url), child: const Text('Suivre')),
            IconButton(
              tooltip: 'Effacer ce colis',
              visualDensity: VisualDensity.compact,
              icon: Icon(Icons.close_rounded, size: 18, color: scheme.onSurfaceVariant),
              onPressed: () => _dismiss(context),
            ),
          ],
        ),
      ),
    );
  }
}
