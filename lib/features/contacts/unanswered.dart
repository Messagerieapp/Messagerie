import 'package:flutter/material.dart';

import '../../core/app.dart';
import 'pub.dart';

/// Durées proposées dans Réglages › Rappel de réponse.
const replyReminderChoices = {
  '0': 'Jamais',
  '1': 'Après 1 heure',
  '3': 'Après 3 heures',
  '8': 'Après 8 heures',
  '24': 'Le lendemain',
};

/// Une question plus vieille que ça n'est plus rappelée.
const _maxAge = Duration(days: 7);

final _link = RegExp(r'(https?://|www\.)\S+', caseSensitive: false);
final _asks = RegExp(
    r"^(est[- ]ce que?|tu (peux|pourrais|viens|fais quoi|es dispo|as (vu|re[çc]u|pens[ée]|le temps))|t['’ ]?(es|as) (dispo|o[uù]|vu|re[çc]u)|peux[- ]tu|pourrais[- ]tu|quand est[- ]ce|c['’]est quand|[àa] quelle heure|combien|pourquoi|on fait quoi|qui (vient|peut))(?![\wàâéèêëîïôùûç])",
    caseSensitive: false);

/// Ce message attend-il une réponse ?
bool isQuestion(String text) {
  final t = text.replaceAll(_link, ' ').trim();
  return t.contains('?') || _asks.hasMatch(t);
}

/// Question lue, restée sans réponse.
class Unanswered {
  final Contact contact;
  final Msg question;
  Unanswered(this.contact, this.question);
}

/// Questions lues puis oubliées, la plus récente d'abord. Tous les réseaux d'une personne comptent ensemble :
/// répondre sur WhatsApp à une question posée sur Messenger suffit. Ni groupes, ni pub, ni conversations coupées.
List<Unanswered> unansweredQuestions({DateTime? now}) {
  final hours = store.settings.replyReminderHours;
  if (hours <= 0) return const [];
  final n = (now ?? DateTime.now()).millisecondsSinceEpoch;
  final newest = n - Duration(hours: hours).inMilliseconds;
  final oldest = n - _maxAge.inMilliseconds;
  final out = <Unanswered>[];
  for (final c in store.contacts()) {
    if (c.lastTs < oldest) break; // conversations triées, la plus récente d'abord
    if (c.isUnread) continue; // pas encore lue : la pastille « non lu » suffit
    final q = _pending(c, oldest, newest);
    if (q == null) continue;
    if (c.rooms.any(store.isGroup) || store.convMuted(c.key) || store.tagMuted(c) || store.hiddenInAll(c)) continue;
    if (store.reminderOf(c.key) != null) continue; // « Me le rappeler » déjà posé
    // une vraie personne : on lui a déjà écrit, ou elle est en favori
    if (!store.isFavorite(c.key) && !c.rooms.any((r) => r.timeline.any((m) => m.mine))) continue;
    if (pubReason(c) != null) continue;
    out.add(Unanswered(c, q));
  }
  return out..sort((a, b) => b.question.ts.compareTo(a.question.ts));
}

/// Dernière question reçue depuis mon dernier message (ou ma dernière réaction).
Msg? _pending(Contact c, int oldest, int newest) {
  var mine = 0;
  for (final r in c.rooms) {
    for (final m in r.timeline.reversed) {
      if (m.mine && !m.deleted && !m.failed) {
        if (m.ts > mine) mine = m.ts;
        break;
      }
    }
  }
  Msg? best;
  for (final r in c.rooms) {
    if (store.networkOf(r)?.viaPhone ?? true) continue; // plus de réponse possible d'ici
    final done = store.data.replyDone[r.id] ?? 0;
    for (final m in r.timeline.reversed) {
      if (m.ts <= mine || m.ts <= done || m.ts < oldest) break;
      if (m.mine || m.deleted || m.msgtype != 'm.text') continue;
      // j'ai réagi (👍) à ce message : c'est une réponse, à tout ce qui précède aussi
      if (r.reactions.values.any((x) => x.targetId == m.eventId && x.sender == store.myUserId)) break;
      if (m.ts > newest || !isQuestion(m.body)) continue;
      if (best == null || m.ts > best.ts) best = m;
      break;
    }
  }
  return best;
}

/// « il y a 4 h », « hier », « il y a 3 jours ».
String askedAgo(int ts, DateTime now) {
  final at = DateTime.fromMillisecondsSinceEpoch(ts);
  final days = DateTime.utc(now.year, now.month, now.day).difference(DateTime.utc(at.year, at.month, at.day)).inDays;
  if (days <= 0) {
    final h = now.difference(at).inHours;
    return h < 1 ? 'il y a moins d\'une heure' : 'il y a $h h';
  }
  return days == 1 ? 'hier' : 'il y a $days jours';
}

/// Bandeau de l'accueil : une question, puis « + 2 autres » qui déplie le reste.
class UnansweredBanner extends StatefulWidget {
  final void Function(String contactKey) onOpen;
  const UnansweredBanner({super.key, required this.onOpen});

  @override
  State<UnansweredBanner> createState() => _UnansweredBannerState();
}

class _UnansweredBannerState extends State<UnansweredBanner> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final list = unansweredQuestions();
        if (list.isEmpty) return const SizedBox.shrink();
        final more = list.length - 1;
        final color = Theme.of(context).colorScheme.primary;
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final u in _open ? list.take(10) : list.take(1)) _Tile(item: u, onOpen: () => widget.onOpen(u.contact.key)),
            if (more > 0)
              InkWell(
                onTap: () => setState(() => _open = !_open),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(72, 0, 16, 8),
                  child: Row(
                    children: [
                      Text(
                        _open ? 'Replier' : '+ $more autre${more > 1 ? 's' : ''} sans réponse',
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

class _Tile extends StatelessWidget {
  final Unanswered item;
  final VoidCallback onOpen;
  const _Tile({required this.item, required this.onOpen});

  void _dismiss(BuildContext context) {
    final room = item.question.roomId;
    store.dismissReply(room, item.question.ts);
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.hideCurrentSnackBar();
    messenger?.showSnackBar(
      SnackBar(
        content: Text('Rappel effacé (${item.contact.name})'),
        duration: const Duration(seconds: 4),
        action: SnackBarAction(label: 'Annuler', onPressed: () => store.undoReply(room)),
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
          Text('Pas besoin', style: TextStyle(color: scheme.primary, fontWeight: FontWeight.w600)),
        ],
      ),
    );
    final text = item.question.body.replaceAll('\n', ' ').trim();
    return Dismissible(
      key: ValueKey('reponse-${item.question.eventId}'),
      background: bg(Alignment.centerLeft),
      secondaryBackground: bg(Alignment.centerRight),
      onDismissed: (_) => _dismiss(context),
      child: ListTile(
        leading: const Text('💬', style: TextStyle(fontSize: 24)),
        title: Text('Tu n\'as pas répondu à ${item.contact.name}', maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: Text('${askedAgo(item.question.ts, DateTime.now())} · « $text »', maxLines: 1, overflow: TextOverflow.ellipsis),
        onTap: onOpen,
        trailing: IconButton(
          tooltip: 'Effacer ce rappel',
          visualDensity: VisualDensity.compact,
          icon: Icon(Icons.close_rounded, size: 18, color: scheme.onSurfaceVariant),
          onPressed: () => _dismiss(context),
        ),
      ),
    );
  }
}
