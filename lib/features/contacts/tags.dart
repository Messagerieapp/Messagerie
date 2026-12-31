import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/app.dart';
import '../common/widgets.dart';
import '../common/scroll_memory.dart';

/// Étiquettes d'un contact : Pro, Perso, Famille, plus autant d'étiquettes personnalisées que tu veux.
const builtinTags = ['pro', 'perso', 'famille'];
const _builtinNames = {'pro': 'Pro', 'perso': 'Perso', 'famille': 'Famille'};
const _builtinIcons = {'pro': Icons.work_outline, 'perso': Icons.person_outline, 'famille': Icons.family_restroom};
const _builtinColors = {'pro': Color(0xFF0A84FF), 'perso': Color(0xFF30D158), 'famille': Color(0xFFFF9F0A)};

/// Icônes proposées pour une étiquette personnalisée.
const tagIconChoices = <String, IconData>{
  'label': Icons.label_outline,
  'heart': Icons.favorite_border,
  'friends': Icons.people_outline,
  'home': Icons.home_outlined,
  'school': Icons.school_outlined,
  'sport': Icons.sports_soccer,
  'music': Icons.music_note_outlined,
  'travel': Icons.flight_outlined,
  'shop': Icons.shopping_bag_outlined,
  'health': Icons.local_hospital_outlined,
  'car': Icons.directions_car_outlined,
  'star': Icons.star_border,
  'game': Icons.sports_esports_outlined,
  'pet': Icons.pets,
  'food': Icons.restaurant_outlined,
  'money': Icons.euro,
  'build': Icons.build_outlined,
  'church': Icons.church_outlined,
  'party': Icons.celebration_outlined,
  'baby': Icons.child_care,
};

/// Couleurs proposées (style iOS).
const tagColorChoices = <int>[
  0xFF0A84FF, 0xFF30D158, 0xFFFF9F0A, 0xFFFF453A, 0xFFBF5AF2, 0xFFFF375F,
  0xFF64D2FF, 0xFFFFD60A, 0xFF5E5CE6, 0xFFAC8E68, 0xFF8E8E93, 0xFF32D74B,
];

Map<String, dynamic>? _custom(String id) => store.data.customTags.where((t) => t['id'] == id).firstOrNull;

/// Toutes les étiquettes, dans l'ordre : Pro, Perso, Famille, puis les tiennes.
List<String> allTags() => [
      for (final t in builtinTags)
        if (store.proSplit || t == 'famille') t,
      for (final t in store.data.customTags) '${t['id']}',
    ];

bool tagExists(String id) => builtinTags.contains(id) || _custom(id) != null;
String tagName(String id) => _builtinNames[id] ?? '${_custom(id)?['name'] ?? 'Étiquette'}';
Color tagColor(String id) => _builtinColors[id] ?? Color((_custom(id)?['color'] as num?)?.toInt() ?? 0xFF8E8E93);
IconData tagIcon(String id) => _builtinIcons[id] ?? tagIconChoices[_custom(id)?['icon']] ?? Icons.label_outline;

/// Choix des étiquettes (cumulables : Ami + Famille + Pro…). Renvoie l'ensemble choisi, ou null si annulé.
Future<Set<String>?> pickTags(BuildContext context, {Set<String> current = const {}, String? title, String done = 'OK'}) {
  final sel = {...current};
  return showModalBottomSheet<Set<String>>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.85),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 8, 4),
              child: Row(children: [
                Expanded(
                  child: Text(title ?? 'Étiquettes',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
                ),
                FilledButton(onPressed: () => Navigator.pop(ctx, sel), child: Text(done)),
              ]),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 4),
              child: Align(alignment: Alignment.centerLeft, child: Text('Coche-en autant que tu veux.')),
            ),
            Flexible(
              child: ListView(shrinkWrap: true, children: [
                for (final t in allTags())
                  CheckboxListTile(
                    secondary: Icon(tagIcon(t), color: tagColor(t)),
                    title: Text(tagName(t)),
                    value: sel.contains(t),
                    onChanged: (v) => set(() => v == true ? sel.add(t) : sel.remove(t)),
                  ),
                ListTile(
                  leading: const Icon(Icons.add_circle_outline),
                  title: const Text('Nouvelle étiquette…'),
                  onTap: () async {
                    final id = await editTag(ctx);
                    if (id != null) set(() => sel.add(id));
                  },
                ),
                const SizedBox(height: 8),
              ]),
            ),
          ]),
        ),
      ),
    ),
  );
}

/// Création ou modification d'une étiquette personnalisée : nom, couleur, icône. Renvoie son id.
Future<String?> editTag(BuildContext context, {String? id}) async {
  final cur = id == null ? null : _custom(id);
  final name = TextEditingController(text: '${cur?['name'] ?? ''}');
  var color = (cur?['color'] as num?)?.toInt() ?? tagColorChoices[(store.data.customTags.length + 3) % tagColorChoices.length];
  var icon = '${cur?['icon'] ?? 'label'}';
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) => AlertDialog(
        title: Text(id == null ? 'Nouvelle étiquette' : 'Modifier l\'étiquette'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            TextField(
              controller: name,
              autofocus: id == null,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(labelText: 'Nom', hintText: 'Ex. Amis, Foot, École…'),
              onChanged: (_) => set(() {}),
            ),
            const SizedBox(height: 16),
            const Text('Couleur'),
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final c in tagColorChoices)
                GestureDetector(
                  onTap: () => set(() => color = c),
                  child: CircleAvatar(
                    radius: 15,
                    backgroundColor: Color(c),
                    child: c == color ? const Icon(Icons.check, size: 18, color: Colors.white) : null,
                  ),
                ),
            ]),
            const SizedBox(height: 16),
            const Text('Icône'),
            const SizedBox(height: 8),
            Wrap(spacing: 4, runSpacing: 4, children: [
              for (final e in tagIconChoices.entries)
                IconButton(
                  isSelected: e.key == icon,
                  style: IconButton.styleFrom(
                      backgroundColor: e.key == icon ? Color(color).withValues(alpha: 0.2) : null),
                  icon: Icon(e.value, color: e.key == icon ? Color(color) : null),
                  onPressed: () => set(() => icon = e.key),
                ),
            ]),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
          FilledButton(
            onPressed: name.text.trim().isEmpty ? null : () => Navigator.pop(ctx, true),
            child: const Text('Enregistrer'),
          ),
        ],
      ),
    ),
  );
  if (ok != true) return null;
  return store.saveCustomTag(id: id, name: name.text.trim(), color: color, icon: icon);
}

/// Ordre des puces de l'accueil : « all » (Tout), « unread » (Non lus) puis les étiquettes, dans l'ordre choisi.
/// Une puce nouvelle (ex. Non lus) arrive juste après « Tout », bien visible, sans défaire l'ordre choisi.
List<String> chipOrder() {
  final all = ['all', 'unread', 'mailing', ...allTags()];
  final saved = store.data.tagOrder.where(all.contains).toList();
  final out = [...saved, ...all.where((x) => !saved.contains(x) && x != 'unread' && x != 'mailing')];
  if (!out.contains('unread')) {
    final i = out.indexOf('all');
    out.insert(i < 0 ? 0 : i + 1, 'unread');
  }
  if (!out.contains('mailing')) out.add('mailing');
  return out;
}

/// Puces qui ne sont pas des étiquettes : Tout, Non lus, Mailing (envois groupés).
bool isSpecialChip(String id) => id == 'all' || id == 'unread' || id == 'mailing';
String chipName(String id) => id == 'all' ? 'Tout' : (id == 'unread' ? 'Non lus' : (id == 'mailing' ? 'Mailing' : tagName(id)));
IconData chipIcon(String id) =>
    id == 'all' ? Icons.all_inclusive : (id == 'unread' ? Icons.mark_chat_unread_rounded : (id == 'mailing' ? Icons.forward_to_inbox_outlined : tagIcon(id)));

/// Réglages → Étiquettes : ordre (glisser), affichage sur l'accueil (œil), contacts (toucher), ajouter/modifier/supprimer.
class TagsPage extends StatelessWidget {
  const TagsPage({super.key});

  Future<void> _delete(BuildContext context, String t) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Supprimer « ${tagName(t)} » ?'),
        content: const Text('Les contacts restent, ils perdent seulement cette étiquette.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Supprimer')),
        ],
      ),
    );
    if (ok == true) await store.deleteCustomTag(t);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Étiquettes')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => editTag(context),
        icon: const Icon(Icons.add),
        label: const Text('Ajouter'),
      ),
      body: ListenableBuilder(
        listenable: store,
        builder: (context, _) {
          final order = chipOrder();
          final hidden = store.data.hiddenChips;
          final contacts = store.contacts(focus: false);
          int count(String t) => contacts.where((c) => store.hasTag(c, t)).length;
          return Column(children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: Text(
                  'Glisse ≡ pour changer l\'ordre des puces de l\'accueil. L\'œil les affiche ou les masque. Touche une étiquette pour ajouter (+) ou retirer (−) des contacts.'),
            ),
            Expanded(
              child: RememberScroll(id: 'etiquettes', builder: (sc) => ReorderableListView(scrollController: sc,
                buildDefaultDragHandles: false,
                padding: const EdgeInsets.only(bottom: 90),
                onReorder: (from, to) {
                  final list = [...order];
                  if (to > from) to--;
                  list.insert(to, list.removeAt(from));
                  store.setChipLayout(order: list);
                },
                children: [
                  for (var i = 0; i < order.length; i++)
                    ListTile(
                      key: ValueKey(order[i]),
                      leading: isSpecialChip(order[i])
                          ? CircleAvatar(child: Icon(chipIcon(order[i])))
                          : CircleAvatar(
                              backgroundColor: tagColor(order[i]).withValues(alpha: 0.18),
                              child: Icon(tagIcon(order[i]), color: tagColor(order[i]))),
                      title: Text(chipName(order[i])),
                      subtitle: Text(order[i] == 'all'
                          ? 'Toutes les conversations'
                          : order[i] == 'unread'
                          ? 'Seulement les conversations à lire'
                          : order[i] == 'mailing'
                          ? 'Le même message à plusieurs personnes'
                          : order[i] == 'perso'
                              ? '${count(order[i])} contact(s), par défaut ceux qui n\'ont aucune autre étiquette'
                              : '${count(order[i])} contact(s)'),
                      onTap: isSpecialChip(order[i])
                          ? null
                          : () => Navigator.of(context)
                              .push(MaterialPageRoute(builder: (_) => TagMembersPage(tag: order[i]))),
                      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                        IconButton(
                          tooltip: hidden.contains(order[i]) ? 'Afficher sur l\'accueil' : 'Masquer de l\'accueil',
                          icon: Icon(hidden.contains(order[i]) ? Icons.visibility_off_outlined : Icons.visibility_outlined),
                          onPressed: () => store.setChipLayout(
                              hidden: hidden.contains(order[i])
                                  ? (List<String>.from(hidden)..remove(order[i]))
                                  : [...hidden, order[i]]),
                        ),
                        if (!isSpecialChip(order[i]) && !builtinTags.contains(order[i]))
                          PopupMenuButton<String>(
                            onSelected: (v) => v == 'edit' ? editTag(context, id: order[i]) : _delete(context, order[i]),
                            itemBuilder: (_) => const [
                              PopupMenuItem(value: 'edit', child: Text('Modifier')),
                              PopupMenuItem(value: 'delete', child: Text('Supprimer')),
                            ],
                          ),
                        ReorderableDragStartListener(
                          index: i,
                          child: const Padding(padding: EdgeInsets.all(8), child: Icon(Icons.drag_handle)),
                        ),
                      ]),
                    ),
                ],
              )),
            ),
          ]);
        },
      ),
    );
  }
}

/// Les contacts d'une étiquette : − pour retirer, + pour en ajouter.
class TagMembersPage extends StatefulWidget {
  final String tag;
  const TagMembersPage({super.key, required this.tag});
  @override
  State<TagMembersPage> createState() => _TagMembersPageState();
}

class _TagMembersPageState extends State<TagMembersPage> {
  final _qc = TextEditingController();
  bool _adding = false;
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final t = widget.tag;
    return Scaffold(
      appBar: AppBar(
        title: Text(_adding ? 'Ajouter à ${tagName(t)}' : tagName(t)),
        actions: [
          if (!_adding)
            IconButton(tooltip: 'Ajouter des contacts', icon: const Icon(Icons.add), onPressed: () => setState(() => _adding = true))
          else
            TextButton(onPressed: () => setState(() => _adding = false), child: const Text('OK')),
        ],
      ),
      body: ListenableBuilder(
        listenable: store,
        builder: (context, _) {
          final q = AppStore.normalize(_q);
          final list = store
              .contacts(focus: false)
              .where((c) => store.hasTag(c, t) != _adding)
              .where((c) => q.isEmpty || AppStore.normalize(c.name).contains(q))
              .toList()
            ..sort((a, b) => AppStore.normalize(a.name).compareTo(AppStore.normalize(b.name)));
          return Column(children: [
            if (!_adding && t != 'all') ...[
              SwitchListTile.adaptive(
                secondary: const Icon(Icons.visibility_off_outlined),
                title: const Text('Masquer dans « Tout »'),
                subtitle: const Text('Ces conversations restent visibles dans leur étiquette'),
                value: store.tagFlag(t, 'hideAll'),
                onChanged: (v) => store.setTagFlag(t, 'hideAll', v),
              ),
              SwitchListTile.adaptive(
                secondary: const Icon(Icons.notifications_off_outlined),
                title: const Text('Pas de notifications'),
                subtitle: const Text('Les messages arrivent, sans te déranger'),
                value: store.tagFlag(t, 'mute'),
                onChanged: (v) => store.setTagFlag(t, 'mute', v),
              ),
              const Divider(height: 1),
            ],
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
              child: TextField(
                controller: _qc,
                decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.search),
                    hintText: 'Rechercher un contact',
                    suffixIcon: clearSearch(_qc, onCleared: () => setState(() => _q = ''))),
                onChanged: (v) => setState(() => _q = v),
              ),
            ),
            if (t == 'perso')
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 4, 16, 4),
                child: Text('Par défaut, Perso montre les contacts sans autre étiquette. Retirer un contact de Perso le passe en Pro.'),
              ),
            Expanded(
              child: list.isEmpty
                  ? Center(child: Text(_adding ? 'Tous tes contacts ont déjà cette étiquette' : 'Aucun contact. Touche + pour en ajouter.'))
                  : ListView.builder(
                      itemCount: list.length,
                      itemBuilder: (_, i) {
                        final c = list[i];
                        return ListTile(
                          leading: ContactAvatar(contact: c, radius: 20, showNetworks: false),
                          title: Text(c.name),
                          trailing: _adding
                              ? IconButton(
                                  tooltip: 'Ajouter',
                                  icon: Icon(Icons.add_circle, color: tagColor(t)),
                                  onPressed: () => store.addTagTo(c.key, t),
                                )
                              : IconButton(
                                  tooltip: 'Retirer',
                                  icon: const Icon(Icons.remove_circle, color: Colors.red),
                                  onPressed: () => store.removeTagFrom(c.key, t),
                                ),
                        );
                      },
                    ),
            ),
          ]);
        },
      ),
    );
  }
}

/// Accueil, appui long sur une puce : les puces gigotent (comme sur iPhone) et se déplacent du doigt.
class ChipReorderBar extends StatefulWidget {
  final VoidCallback onDone;
  const ChipReorderBar({super.key, required this.onDone});
  @override
  State<ChipReorderBar> createState() => _ChipReorderBarState();
}

class _ChipReorderBarState extends State<ChipReorderBar> with SingleTickerProviderStateMixin {
  late final AnimationController _wiggle =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 260))..repeat(reverse: true);

  @override
  void dispose() {
    _wiggle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final hidden = store.data.hiddenChips;
    final visible = chipOrder().where((x) => !hidden.contains(x)).toList();
    return Row(children: [
      Padding(
        padding: const EdgeInsets.only(left: 8, right: 4),
        child: Tooltip(
          message: 'Glisse pour voir les autres puces, appui long sur une puce pour la déplacer',
          child: FilledButton(
            style: FilledButton.styleFrom(visualDensity: VisualDensity.compact),
            onPressed: widget.onDone,
            child: const Text('OK'),
          ),
        ),
      ),
      Expanded(
        child: ReorderableListView(
          scrollDirection: Axis.horizontal,
          buildDefaultDragHandles: false,
          proxyDecorator: (child, _, _) => Material(color: Colors.transparent, child: child),
          onReorder: (from, to) {
            final list = [...visible];
            if (to > from) to--;
            list.insert(to, list.removeAt(from));
            store.setChipLayout(order: [...list, ...hidden]);
          },
          children: [
            for (var i = 0; i < visible.length; i++)
              // appui court puis glisser = faire défiler pour atteindre les puces du bout ;
              // appui un peu long = attraper la puce (la barre défile seule près des bords)
              ReorderableDelayedDragStartListener(
                key: ValueKey(visible[i]),
                index: i,
                child: AnimatedBuilder(
                  animation: _wiggle,
                  builder: (_, child) => Transform.rotate(
                    angle: (i.isEven ? 1 : -1) * (_wiggle.value - 0.5) * 2 * math.pi / 90,
                    child: child,
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: Chip(
                      avatar: visible[i] == 'all' ? null : Icon(chipIcon(visible[i]), size: 18, color: Colors.amber),
                      label: Text(chipName(visible[i])),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    ]);
  }
}

/// Petite pastille colorée « Pro » / « Famille »…
class TagBadge extends StatelessWidget {
  final String tag;
  const TagBadge(this.tag, {super.key});
  @override
  Widget build(BuildContext context) {
    final c = tagColor(tag);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1.5),
      decoration: BoxDecoration(color: c.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(8)),
      child: Text(tagName(tag), style: TextStyle(fontSize: 11.5, color: c, fontWeight: FontWeight.w600)),
    );
  }
}
