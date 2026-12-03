import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/app.dart';
import '../common/widgets.dart';
import '../tidy/analysis.dart';

/// Pub : repérage des expéditeurs commerciaux (Domino's, numéros courts, « STOP au 36… »), fait sur le
/// téléphone uniquement. On propose l'étiquette Pub, on ne l'impose jamais.

const _pubNames = {'pub', 'pubs', 'publicite', 'publicites', 'promo', 'promos', 'marketing'};

/// L'étiquette Pub existante (une étiquette personnalisée nommée Pub, Promo…), sinon null.
String? pubTagId() {
  for (final t in store.data.customTags) {
    if (_pubNames.contains(AppStore.normalize('${t['name']}').trim())) return '${t['id']}';
  }
  return null;
}

/// Crée l'étiquette Pub si besoin : masquée dans Tout et sans notifications (modifiable dans sa fiche).
Future<String> ensurePubTag() async {
  final have = pubTagId();
  if (have != null) return have;
  final id = await store.saveCustomTag(name: 'Pub', color: 0xFFFF453A, icon: 'shop');
  await store.setTagFlag(id, 'hideAll', true);
  await store.setTagFlag(id, 'mute', true);
  return id;
}

final _promo = RegExp(
  r'(stop\s*(au|sms|pub)|\bstop\b\s*\d{4,5}|d[ée]sinscri|unsubscribe|code\s*promo|\bpromo|soldes|r[ée]duction|offre|-\s?\d{1,2}\s?%|livraison offerte|bon plan|black friday|jusqu.?au \d)',
  caseSensitive: false,
);

/// Pourquoi ce contact ressemble à de la pub, sinon null.
String? pubReason(Contact c) {
  if (c.rooms.isEmpty || c.rooms.any(store.isGroup)) return null;
  final weird = weirdNumberReason(c);
  if (weird == 'Numéro court (service, publicité)' || weird == 'Expéditeur automatique') return weird;
  final msgs = store.mergedTimeline(c);
  if (msgs.isEmpty || msgs.any((m) => m.mine)) return null; // une vraie conversation : jamais de la pub
  final hits = msgs.where((m) => m.msgtype == 'm.text' && _promo.hasMatch(m.body)).length;
  if (hits >= 2 || (hits == 1 && msgs.length <= 3)) return 'Messages promotionnels';
  return null;
}

List<Contact>? _cache;
String _cacheStamp = '';
DateTime _cacheAt = DateTime(2000);

/// Ids de toutes les étiquettes « pub » (Pub, Promo, Publicité… s'il y en a plusieurs).
Set<String> pubTagIds() => {
      for (final t in store.data.customTags)
        if (_pubNames.contains(AppStore.normalize('${t['name']}').trim())) '${t['id']}'
    };

/// Règle stricte, vérifiée à chaque affichage (jamais depuis le cache) : on ne propose jamais un contact
/// déjà dans une étiquette pub, ni un contact refusé avec « Non ».
List<Contact> keepUntaggedPub(Iterable<Contact> raw,
        {required bool Function(Contact) alreadyPub, required Set<String> dismissed}) =>
    raw.where((c) => !alreadyPub(c) && !dismissed.contains('pub:${c.key}')).toList();

/// Expéditeurs à proposer en Pub. La détection (coûteuse) est gardée 30 s ; le filtre étiquetés / refusés
/// est refait à chaque appel.
List<Contact> pubCandidates() {
  final stamp = '${store.contacts(focus: false).length}|${store.syncCount}';
  if (_cache == null || stamp != _cacheStamp || DateTime.now().difference(_cacheAt).inSeconds >= 30) {
    _cacheStamp = stamp;
    _cacheAt = DateTime.now();
    _cache = store.contacts(focus: false).where((c) => pubReason(c) != null).toList();
  }
  final tags = pubTagIds();
  final live = {for (final c in store.contacts(focus: false)) c.key};
  return keepUntaggedPub(
    _cache!.where((c) => live.contains(c.key)),
    alreadyPub: (c) => tags.any((t) => store.hasTag(c, t)),
    dismissed: store.data.dismissed.toSet(),
  );
}

Future<void> tagAsPub(Iterable<Contact> list) async {
  final id = await ensurePubTag();
  _cache = null;
  for (final c in list.toList()) {
    await store.addTagTo(c.key, id);
  }
}

String _effect() {
  final id = pubTagId();
  final hide = id == null || store.tagFlag(id, 'hideAll');
  final mute = id == null || store.tagFlag(id, 'mute');
  if (hide && mute) return 'En Pub : hors de « Tout » et sans notification.';
  if (hide) return 'En Pub : hors de « Tout ».';
  if (mute) return 'En Pub : sans notification.';
  return 'Le ranger dans Pub ?';
}

/// Carte discrète en haut de l'accueil : « Ça ressemble à de la pub : Domino's ».
class PubSuggestionCard extends StatelessWidget {
  final List<Contact> candidates;
  const PubSuggestionCard({super.key, required this.candidates});

  @override
  Widget build(BuildContext context) {
    final c = candidates.first;
    final scheme = Theme.of(context).colorScheme;
    final more = candidates.length - 1;
    return Card(
      margin: const EdgeInsets.fromLTRB(12, 4, 12, 8),
      color: const Color(0xFFFF453A).withValues(alpha: 0.10),
      elevation: 0,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 8, 4),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            const Icon(Icons.campaign_outlined, size: 20, color: Color(0xFFFF453A)),
            const SizedBox(width: 8),
            Expanded(
              child: Text('${c.name} ressemble à de la pub',
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.titleSmall),
            ),
          ]),
          Padding(
            padding: const EdgeInsets.only(left: 28, top: 2),
            child: Text(
              '${pubReason(c) ?? ''}. ${_effect()}',
              style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
            ),
          ),
          Row(mainAxisAlignment: MainAxisAlignment.end, children: [
            TextButton(onPressed: () => store.dismissAll(['pub:${c.key}']), child: const Text('Non')),
            if (more > 0)
              TextButton(onPressed: () => tagAsPub(candidates), child: Text('Tous (${candidates.length})')),
            FilledButton.tonal(onPressed: () => tagAsPub([c]), child: const Text('Pub')),
          ]),
        ]),
      ),
    );
  }
}

/// La carte en haut de l'accueil ne s'affiche que pendant la toute première ouverture (une fois par
/// appareil) ; ensuite les suggestions restent dans le menu ⋮ → « Suggérer des contacts comme pub ».
class PubCardGate {
  static bool showThisSession = false;
  static bool _loaded = false;

  static Future<void> init() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final p = await SharedPreferences.getInstance();
      if (p.getBool('pubCardShown') == true) return;
      await p.setBool('pubCardShown', true);
      showThisSession = true;
    } catch (_) {}
  }
}

/// Toutes les suggestions Pub, depuis le menu ⋮.
class PubSuggestionsPage extends StatelessWidget {
  const PubSuggestionsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final list = pubCandidates();
        return Scaffold(
          appBar: AppBar(
            title: const Text('Suggestions Pub'),
            actions: [
              if (list.length > 1)
                TextButton(onPressed: () => tagAsPub(list), child: Text('Tout en Pub (${list.length})')),
            ],
          ),
          body: list.isEmpty
              ? const Center(
                  child: Padding(
                    padding: EdgeInsets.all(32),
                    child: Text('Aucun expéditeur ne ressemble à de la pub pour l\'instant.', textAlign: TextAlign.center),
                  ),
                )
              : ListView(children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                    child: Text(_effect(), style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
                  ),
                  for (final c in list)
                    ListTile(
                      leading: ContactAvatar(contact: c, radius: 20),
                      title: Text(c.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle: Text(pubReason(c) ?? ''),
                      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                        TextButton(onPressed: () => store.dismissAll(['pub:${c.key}']), child: const Text('Non')),
                        FilledButton.tonal(onPressed: () => tagAsPub([c]), child: const Text('Pub')),
                      ]),
                    ),
                ]),
        );
      },
    );
  }
}
