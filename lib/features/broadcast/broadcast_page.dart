import 'package:flutter/material.dart';

import '../../core/app.dart';
import '../chat/conversation.dart';
import '../chat/schedule.dart';
import '../common/widgets.dart';
import '../contacts/device_contacts.dart';
import '../contacts/tags.dart';
import 'broadcast.dart';

String _people(int n) => '$n personne${n > 1 ? 's' : ''}';

String _when(DateTime d) {
  final now = DateTime.now();
  final days = DateTime.utc(d.year, d.month, d.day).difference(DateTime.utc(now.year, now.month, now.day)).inDays;
  final day = switch (days) {
    -1 => 'hier',
    0 => 'aujourd\'hui',
    1 => 'demain',
    _ => 'le ${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}',
  };
  return '$day à ${d.hour}h${d.minute.toString().padLeft(2, '0')}';
}

/// « Message à plusieurs » : mes groupes d'envoi. Toucher un groupe = lui écrire.
class BroadcastPage extends StatelessWidget {
  const BroadcastPage({super.key});

  Future<void> _new(BuildContext context) async {
    final id = await Navigator.of(context).push<String>(MaterialPageRoute(builder: (_) => const SendGroupEditPage()));
    if (id != null && context.mounted) _open(context, id);
  }

  void _open(BuildContext context, String id) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => BroadcastComposePage(groupId: id)));

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Mailing')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _new(context),
        icon: const Icon(Icons.add),
        label: const Text('Nouveau groupe'),
      ),
      body: ListenableBuilder(
        listenable: store,
        builder: (context, _) {
          final groups = store.sendGroups;
          return ListView(padding: const EdgeInsets.only(bottom: 96), children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: Text('Écris une fois : chacun reçoit le message dans sa propre conversation, sans voir les autres. Ton accueil reste propre : seules les conversations de ceux qui répondent remontent.'),
            ),
            if (groups.isEmpty)
              const Padding(
                padding: EdgeInsets.fromLTRB(32, 48, 32, 0),
                child: Column(children: [
                  Text('🎉', style: TextStyle(fontSize: 48)),
                  SizedBox(height: 12),
                  Text('Crée ton premier groupe, par exemple « Nouvel an ».', textAlign: TextAlign.center),
                ]),
              ),
            for (final g in groups)
              ListTile(
                leading: PlainAvatar(name: g.name, radius: 22),
                title: Text(g.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text(
                    [
                      _people(recipientsOf(g).length),
                      if (g.log.isNotEmpty) '${_when(DateTime.fromMillisecondsSinceEpoch(g.log.last.at))} : ${g.log.last.text}',
                    ].join(' · '),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => _open(context, g.id),
              ),
          ]);
        },
      ),
    );
  }
}

/// Créer ou modifier un groupe : son nom et ses membres. Renvoie son identifiant.
class SendGroupEditPage extends StatefulWidget {
  final SendGroup? group;
  const SendGroupEditPage({super.key, this.group});
  @override
  State<SendGroupEditPage> createState() => _SendGroupEditPageState();
}

class _SendGroupEditPageState extends State<SendGroupEditPage> {
  late final _name = TextEditingController(text: widget.group?.name ?? '');
  final _q = TextEditingController();
  final _members = <String, SendMember>{}; // clé du contact -> membre
  final _missing = <SendMember>[]; // conversations introuvables pour l'instant : jamais retirées en silence
  final _phones = <String, (String, String)>{}; // contacts du répertoire sans conversation : numéro court -> (nom, numéro)
  bool _saving = false;
  String? _progress;

  /// Contacts du téléphone sans conversation : (clé, nom, numéro), un mobile de préférence.
  List<(String, String, String)> get _book {
    final out = <(String, String, String)>[];
    final seen = <String>{};
    for (final d in DeviceContacts.unlinked) {
      final nums = [for (final p in d.phones) p.number].where((n) => ContactsData.cardValueKey('phones', n).length >= 9).toList();
      if (nums.isEmpty) continue;
      final n = nums.firstWhere((n) => RegExp(r'^[67]').hasMatch(ContactsData.cardValueKey('phones', n)), orElse: () => nums.first);
      final k = ContactsData.cardValueKey('phones', n);
      if (seen.add(k)) out.add((k, (d.displayName ?? '').trim().isEmpty ? n : d.displayName!, n));
    }
    return out;
  }

  Future<void> _loadBook({bool ask = false}) async {
    if (!DeviceContacts.available) return;
    if (ask && !await DeviceContacts.requestPermission()) return;
    await DeviceContacts.sync();
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    _loadBook();
    final g = widget.group;
    if (g == null) return;
    for (final r in recipientsOf(g)) {
      _members[r.contact.key] = r.member;
    }
    final known = {for (final c in store.contacts(focus: false)) for (final r in c.rooms) r.id};
    _missing.addAll(g.members.where((m) => !known.contains(m.roomId)));
  }

  @override
  void dispose() {
    _name.dispose();
    _q.dispose();
    super.dispose();
  }

  void _add(Contact c) {
    final room = store.sendRoomOf(c);
    if (room != null) _members.putIfAbsent(c.key, () => SendMember(room.id, name: c.name));
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    final name = _name.text.trim();
    final g = SendGroup(
      id: widget.group?.id ?? 'g${DateTime.now().microsecondsSinceEpoch}',
      name: name.isEmpty ? 'Mon groupe' : name,
      members: [..._members.values, ..._missing],
      log: store.sendGroups.where((x) => x.id == widget.group?.id).firstOrNull?.log ?? const [],
    );
    // enregistré tout de suite : la préparation des contacts du répertoire peut prendre un moment
    var ok = await store.saveSendGroup(g);
    final failed = <String>[];
    if (ok && _phones.isNotEmpty) {
      final added = <SendMember>[];
      final list = _phones.values.toList();
      for (final (i, (who, number)) in list.indexed) {
        if (mounted) setState(() => _progress = 'Préparation ${i + 1} sur ${list.length} : $who');
        final room = await store.openForMailing(who, number);
        room == null ? failed.add(who) : added.add(SendMember(room.id, name: who));
      }
      if (added.isNotEmpty) {
        ok = await store.saveSendGroup(SendGroup(id: g.id, name: g.name, log: g.log, members: [...g.members, ...added]));
      }
    }
    if (!mounted) return;
    setState(() {
      _saving = false;
      _progress = null;
    });
    if (!ok) return toast(context, 'Pas de connexion au serveur, réessaie dans un instant');
    if (failed.isNotEmpty) {
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('${_people(failed.length)} pas ajoutée${failed.length > 1 ? 's' : ''}'),
          content: SingleChildScrollView(
              child: Text('${failed.join(', ')}\n\nImpossible d\'ouvrir une conversation par WhatsApp ou par SMS. '
                  'Vérifie qu\'ils sont connectés dans Réglages → Mes réseaux. Les autres sont bien dans le groupe.')),
          actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('OK'))],
        ),
      );
      if (!mounted) return;
    }
    Navigator.of(context).pop(g.id);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final all = store.contacts(focus: false).where((c) => c.rooms.isNotEmpty).toList();
    final q = AppStore.normalize(_q.text);
    final list = q.isEmpty ? all : all.where((c) => AppStore.normalize(c.name).contains(q)).toList();
    final book = _book.where((b) => q.isEmpty || AppStore.normalize(b.$2).contains(q) || b.$3.replaceAll(' ', '').contains(_q.text.trim())).toList();
    final total = _members.length + _phones.length;
    // raccourci : toute une étiquette d'un coup (« Famille »), sans les conversations de groupe
    final tags = [
      for (final t in allTags())
        if (t != 'perso') (t, all.where((c) => store.hasTag(c, t) && !c.rooms.any(store.isGroup)).toList()),
    ].where((e) => e.$2.isNotEmpty).toList();
    return Scaffold(
      appBar: AppBar(title: Text(widget.group == null ? 'Nouveau groupe' : 'Modifier le groupe')),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
          child: TextField(
            controller: _name,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(labelText: 'Nom du groupe', hintText: 'Ex. Nouvel an'),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
          child: TextField(
            controller: _q,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              hintText: 'Rechercher un contact',
              prefixIcon: const Icon(Icons.search),
              suffixIcon: clearSearch(_q, onCleared: () => setState(() {})),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(24)),
              isDense: true,
            ),
          ),
        ),
        if (tags.isNotEmpty && q.isEmpty)
          SizedBox(
            height: 44,
            child: ChipCarousel(children: [
              for (final (t, people) in tags)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: FilterChip(
                    avatar: Icon(tagIcon(t), size: 18, color: tagColor(t)),
                    label: Text('${tagName(t)} (${people.length})'),
                    selected: people.every((c) => _members.containsKey(c.key)),
                    onSelected: (on) => setState(() {
                      for (final c in people) {
                        on ? _add(c) : _members.remove(c.key);
                      }
                    }),
                  ),
                ),
            ]),
          ),
        Expanded(
          child: ListView.builder(
            itemCount: list.length + 1 + book.length,
            itemBuilder: (_, i) {
              if (i == list.length) return _bookHeader(book.length);
              if (i > list.length) {
                final (k, name, number) = book[i - list.length - 1];
                final on = _phones.containsKey(k);
                return ListTile(
                  leading: PlainAvatar(name: name, radius: 20),
                  title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text(number),
                  trailing: Icon(on ? Icons.check_circle_rounded : Icons.circle_outlined,
                      color: on ? scheme.primary : scheme.outlineVariant),
                  onTap: _saving ? null : () => setState(() => on ? _phones.remove(k) : _phones[k] = (name, number)),
                );
              }
              final c = list[i];
              final on = _members.containsKey(c.key);
              return ListTile(
                leading: ContactAvatar(contact: c, radius: 20),
                title: Text(c.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: c.rooms.any(store.isGroup) ? const Text('Conversation de groupe') : null,
                trailing: Icon(on ? Icons.check_circle_rounded : Icons.circle_outlined,
                    color: on ? scheme.primary : scheme.outlineVariant),
                onTap: () => setState(() => on ? _members.remove(c.key) : _add(c)),
              );
            },
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              if (_progress != null) ...[
                Text(_progress!, maxLines: 1, overflow: TextOverflow.ellipsis),
                const SizedBox(height: 6),
                const LinearProgressIndicator(),
                const SizedBox(height: 8),
              ],
              FilledButton(
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                onPressed: total == 0 || _saving ? null : _save,
                child: Text(total == 0 ? 'Choisis des personnes' : 'Enregistrer (${_people(total)})'),
              ),
            ]),
          ),
        ),
      ]),
    );
  }
}

/// Titre de la partie « répertoire du téléphone », ou comment y accéder.
extension on _SendGroupEditPageState {
  Widget _bookHeader(int count) {
    if (!DeviceContacts.available) {
      return const Padding(
        padding: EdgeInsets.fromLTRB(20, 16, 20, 16),
        child: Text('Les contacts de ton répertoire s\'ajoutent depuis le téléphone.', textAlign: TextAlign.center),
      );
    }
    if (DeviceContacts.lastRead < 0) {
      return ListTile(
        leading: const Icon(Icons.contacts_outlined),
        title: const Text('Ajouter ceux du répertoire du téléphone'),
        subtitle: const Text('Touche pour autoriser l\'accès aux contacts'),
        onTap: () => _loadBook(ask: true),
      );
    }
    if (count == 0) return const SizedBox.shrink();
    return const Padding(
      padding: EdgeInsets.fromLTRB(20, 16, 20, 4),
      child: Text('RÉPERTOIRE DU TÉLÉPHONE (par WhatsApp, sinon SMS)', style: TextStyle(fontSize: 12, letterSpacing: 0.5)),
    );
  }
}

/// Écrire à un groupe : le message, qui le reçoit et par quel réseau, puis le suivi de l'envoi.
class BroadcastComposePage extends StatefulWidget {
  final String groupId;
  final Broadcaster? sender; // tests
  const BroadcastComposePage({super.key, required this.groupId, this.sender});
  @override
  State<BroadcastComposePage> createState() => _BroadcastComposePageState();
}

class _BroadcastComposePageState extends State<BroadcastComposePage> {
  final _text = TextEditingController();
  bool _asking = false;

  Broadcaster get _sender => widget.sender ?? Broadcaster.instance;
  String get _tag => 'envoi-${widget.groupId}';
  SendGroup? get _group => store.sendGroups.where((g) => g.id == widget.groupId).firstOrNull;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _insertFirstName() {
    final v = _text.value;
    final sel = v.selection.isValid ? v.selection : TextSelection.collapsed(offset: v.text.length);
    final before = v.text.substring(0, sel.start), after = v.text.substring(sel.end);
    final add = '${before.isEmpty || before.endsWith(' ') || before.endsWith('\n') ? '' : ' '}$kFirstName';
    _text.value = TextEditingValue(
        text: '$before$add$after', selection: TextSelection.collapsed(offset: before.length + add.length));
    setState(() {});
  }

  Future<bool> _confirm(String title, String text, String action, {String no = 'Annuler'}) async =>
      await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(title),
          content: SingleChildScrollView(child: Text(text)),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(no)),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(action)),
          ],
        ),
      ) ??
      false;

  Future<void> _send(List<Recipient> to, {bool later = false}) async {
    if (_asking) return;
    _asking = true;
    try {
      final text = _text.text;
      DateTime? at;
      if (later) {
        at = await pickScheduleTime(context);
        if (at == null || !mounted) return;
      }
      final ok = await _confirm(at == null ? 'Envoyer à ${_people(to.length)} ?' : 'Programmer pour ${_people(to.length)} ?',
          '${personalize(text, to.first.contact)}${at == null ? '' : '\n\nEnvoi ${_when(at)}.'}', at == null ? 'Envoyer' : 'Programmer');
      if (!ok || !mounted) return;
      // noté avant l'envoi : c'est ce qui garde les conversations hors de l'accueil
      final noted = await store.logMailing(widget.groupId, MailingLog.of(at ?? DateTime.now(), text, to.map((r) => r.room.id)));
      if (!mounted) return;
      if (!noted) return toast(context, 'Pas de connexion au serveur, réessaie dans un instant');
      if (at == null) {
        _text.clear();
        setState(() {});
        _sender.start(widget.groupId, [for (final r in to) (r.room, r.contact.name, personalize(text, r.contact))]);
        return;
      }
      final done = await store.scheduleMany([for (final r in to) (r.room, personalize(text, r.contact))], at, tag: _tag);
      if (!mounted) return;
      if (!done) return toast(context, 'Pas de connexion au serveur, réessaie dans un instant');
      _text.clear();
      setState(() {});
      toast(context, 'Programmé ${_when(at)}');
    } finally {
      _asking = false;
    }
  }

  Future<void> _retry(SendGroup g, BroadcastRun run) async {
    if (g.log.isNotEmpty) await store.logMailing(g.id, MailingLog(DateTime.now().millisecondsSinceEpoch, g.log.last.text, g.log.last.rooms));
    await _sender.retry(g.id);
  }

  static DateTime _startOf(List<OutboxItem> l) =>
      DateTime.fromMillisecondsSinceEpoch(l.map((x) => x.at ?? 0).reduce((a, b) => a < b ? a : b));

  /// Le texte tel qu'il a été écrit, avec {prénom}.
  String _rawText(SendGroup g, List<OutboxItem> l) {
    final at = _startOf(l).millisecondsSinceEpoch;
    for (final x in g.log.reversed) {
      final rx = l.first;
      if (x.at <= at && at - x.at < 10 * 60000 && x.matches(rx.roomId, at, rx.text)) return x.text;
    }
    return l.first.text;
  }

  static const _tooLate = 'Trop tard ou pas de connexion : rien n\'a été changé';

  Future<void> _cancelPlanned(String batch, int n) async {
    if (!await _confirm('Annuler l\'envoi programmé ?', 'Rien ne partira pour ${n > 1 ? 'ces $n personnes' : 'cette personne'}.', 'Annuler l\'envoi', no: 'Garder')) return;
    final ok = await store.cancelTagged(batch);
    if (mounted) toast(context, ok ? 'Envoi annulé' : _tooLate);
  }

  Future<void> _editPlanned(SendGroup g, String batch, List<OutboxItem> items) async {
    final r = await editScheduled(context, text: _rawText(g, items), at: _startOf(items));
    if (r == null || !mounted) return;
    final (text, at) = r;
    final moved = at.difference(_startOf(items)).abs() > const Duration(seconds: 1);
    // noté d'abord : les conversations restent hors de l'accueil avec le nouveau texte aussi
    if (!await store.logMailing(g.id, MailingLog.of(at, text, items.map((x) => x.roomId)))) {
      if (mounted) toast(context, _tooLate);
      return;
    }
    final byRoom = {
      for (final c in store.contacts(includeTrash: true))
        for (final x in c.rooms) x.id: c
    };
    final ok = await store.changeTagged(
        batch, (id) => byRoom[id] == null ? text.replaceAll(kFirstName, '').trim() : personalize(text, byRoom[id]!),
        at: moved ? at : null);
    if (mounted) toast(context, ok ? 'Modifié, envoi ${_when(at)}' : _tooLate);
  }

  Future<void> _delete(SendGroup g) async {
    if (!await _confirm('Supprimer « ${g.name} » ?', 'Tes contacts et vos conversations restent. Seul le groupe disparaît.', 'Supprimer')) return;
    final ok = await store.deleteSendGroup(g.id);
    if (!mounted) return;
    ok ? Navigator.of(context).pop() : toast(context, 'Pas de connexion au serveur, réessaie dans un instant');
  }

  /// Une autre messagerie pour cette personne, retenue pour les prochaines fois.
  Future<void> _via(SendGroup g, Recipient r, RoomInfo room) async {
    final ok = await store.saveSendGroup(SendGroup(id: g.id, name: g.name, log: g.log, members: [
      for (final m in g.members) identical(m, r.member) ? SendMember(room.id, name: r.contact.name, fixed: true) : m,
    ]));
    if (!ok && mounted) toast(context, 'Pas de connexion au serveur, réessaie dans un instant');
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([store, _sender]),
        builder: (context, _) {
          final g = _group;
          if (g == null) return Scaffold(appBar: AppBar(), body: const Center(child: Text('Ce groupe n\'existe plus.')));
          final to = recipientsOf(g);
          final run = _sender.runOf(g.id);
          // un même groupe peut avoir plusieurs envois programmés : un par lot (« envoi-g1.<lot>.<numéro> »)
          final planned = <String, List<OutboxItem>>{};
          for (final x in store.outboxTagged(_tag)) {
            (planned[x.id.substring(0, x.id.lastIndexOf('.'))] ??= []).add(x);
          }
          final busy = run?.busy ?? false;
          final ready = _text.text.trim().isNotEmpty && to.isNotEmpty && !busy;
          final preview = to.where((r) => personalize(_text.text, r.contact) != _text.text.trim()).firstOrNull;
          return Scaffold(
            appBar: AppBar(
              title: Text(g.name),
              actions: [
                IconButton(
                  tooltip: 'Modifier le groupe',
                  icon: const Icon(Icons.group_add_outlined),
                  onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => SendGroupEditPage(group: g))),
                ),
                IconButton(
                    tooltip: 'Supprimer le groupe', icon: const Icon(Icons.delete_outline), onPressed: busy ? null : () => _delete(g)),
              ],
            ),
            body: Column(children: [
              Expanded(
                child: ListView(children: [
                  if (run != null) _RunCard(run: run, onRetry: () => _retry(g, run), onClose: () => _sender.clear(g.id)),
                  for (final e in planned.entries)
                    Card(
                      margin: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                      child: Column(children: [
                        ListTile(
                          leading: const Icon(Icons.schedule_send),
                          title: Text('Programmé pour ${_people(e.value.length)}, ${_when(_startOf(e.value))}'),
                          subtitle: Text(_rawText(g, e.value), maxLines: 4, overflow: TextOverflow.ellipsis),
                          onTap: () => _editPlanned(g, e.key, e.value),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(8, 0, 8, 4),
                          child: Wrap(alignment: WrapAlignment.end, spacing: 8, children: [
                            TextButton(onPressed: () => _cancelPlanned(e.key, e.value.length), child: const Text('Annuler l\'envoi')),
                            FilledButton.tonalIcon(
                                onPressed: () => _editPlanned(g, e.key, e.value),
                                icon: const Icon(Icons.edit_outlined, size: 18),
                                label: const Text('Modifier')),
                          ]),
                        ),
                      ]),
                    ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                    child: Text('${_people(to.length)}, chacune dans sa conversation',
                        style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
                  ),
                  for (final r in to) _tile(g, r, run),
                ]),
              ),
              SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    if (preview != null)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(4, 0, 4, 6),
                        child: Text('Pour ${preview.contact.name} : ${personalize(_text.text, preview.contact)}',
                            maxLines: 2, overflow: TextOverflow.ellipsis),
                      ),
                    TextField(
                      controller: _text,
                      onChanged: (_) => setState(() {}),
                      minLines: 1,
                      maxLines: 5,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: InputDecoration(
                        hintText: 'Ex. Bonne année !!!!',
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(20)),
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(children: [
                      ActionChip(
                          avatar: const Icon(Icons.person_outline, size: 18), label: const Text('Prénom'), onPressed: _insertFirstName),
                      const Spacer(),
                      IconButton(
                          tooltip: 'Programmer l\'envoi',
                          icon: const Icon(Icons.schedule_send),
                          onPressed: ready ? () => _send(to, later: true) : null),
                      const SizedBox(width: 4),
                      FilledButton.icon(
                          onPressed: ready ? () => _send(to) : null,
                          icon: const Icon(Icons.send_rounded),
                          label: Text(busy ? 'Envoi…' : 'Envoyer')),
                    ]),
                  ]),
                ),
              ),
            ]),
          );
        },
      );

  Widget _tile(SendGroup g, Recipient r, BroadcastRun? run) {
    final scheme = Theme.of(context).colorScheme;
    final net = store.networkOf(r.room) ?? Network.matrix;
    final state = run?.items.where((i) => r.contact.rooms.any((x) => x.id == i.roomId)).firstOrNull?.state;
    final sent = g.log.where((l) => l.at <= DateTime.now().millisecondsSinceEpoch).lastOrNull?.at;
    final answered = sent != null && r.contact.rooms.any((x) => x.timeline.any((m) => !m.mine && m.ts > sent));
    final status = switch (state) {
      SendState.sent => Icon(Icons.check_circle_rounded, color: scheme.primary, semanticLabel: 'Envoyé'),
      SendState.failed => Icon(Icons.error_outline, color: scheme.error, semanticLabel: 'Non envoyé'),
      SendState.waiting => Icon(Icons.schedule, color: scheme.outline, semanticLabel: 'En attente'),
      null => null,
    };
    return ListTile(
      leading: ContactAvatar(contact: r.contact, radius: 20, showNetworks: false),
      title: Text(r.contact.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(answered ? 'A répondu' : 'Par ${net.label}',
          style: answered ? TextStyle(color: scheme.primary, fontWeight: FontWeight.w600) : null),
      onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ConversationPage(contactKey: r.contact.key))),
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        ?status,
        if (r.contact.rooms.length > 1)
          PopupMenuButton<RoomInfo>(
            tooltip: 'Changer de réseau',
            icon: const Icon(Icons.swap_horiz),
            onSelected: (x) => _via(g, r, x),
            itemBuilder: (_) => [
              for (final x in r.contact.rooms)
                PopupMenuItem(value: x, child: Text('${(store.networkOf(x) ?? Network.matrix).label} · ${store.roomName(x)}')),
            ],
          ),
      ]),
    );
  }
}

class _RunCard extends StatelessWidget {
  final BroadcastRun run;
  final VoidCallback onRetry;
  final VoidCallback onClose;
  const _RunCard({required this.run, required this.onRetry, required this.onClose});

  @override
  Widget build(BuildContext context) {
    final total = run.items.length, sent = run.count(SendState.sent), failed = run.count(SendState.failed);
    return Card(
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      child: Column(children: [
        ListTile(
          leading: Text(run.busy ? '📤' : (failed > 0 ? '⚠️' : '🎉'), style: const TextStyle(fontSize: 26)),
          title: Text(run.busy ? 'Envoi en cours : ${sent + failed} sur $total' : 'Envoyé à $sent sur $total'),
          subtitle: run.busy
              ? const Text('Reste dans l\'appli jusqu\'à la fin. Si tu la fermes, l\'envoi reprend quand tu la rouvres.')
              : failed > 0
                  ? Text('$failed pas parti${failed > 1 ? 's' : ''} : ${run.items.where((i) => i.state == SendState.failed).map((i) => i.name).join(', ')}')
                  : null,
          trailing: run.busy
              ? null
              : failed > 0
                  ? FilledButton.tonal(onPressed: onRetry, child: const Text('Réessayer'))
                  : IconButton(tooltip: 'Fermer', icon: const Icon(Icons.close), onPressed: onClose),
        ),
        if (run.busy) LinearProgressIndicator(value: (sent + failed) / total),
      ]),
    );
  }
}
