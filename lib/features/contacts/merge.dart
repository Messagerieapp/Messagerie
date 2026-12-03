import 'package:flutter/material.dart';

import '../../core/app.dart';
import '../common/widgets.dart';

/// Une ligne « identité » : réseau en couleur + nom sur ce réseau.
class IdentityRow extends StatelessWidget {
  final RoomInfo room;
  final Widget? trailing;
  const IdentityRow({super.key, required this.room, this.trailing});
  @override
  Widget build(BuildContext context) {
    final net = store.networkOf(room) ?? Network.matrix;
    return ListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      leading:
          CircleAvatar(radius: 16, backgroundColor: net.color, child: Icon(net.icon, color: Colors.white, size: 16)),
      title: Text(store.roomName(room), maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(net.label, style: TextStyle(color: net.color, fontWeight: FontWeight.w600)),
      trailing: trailing,
    );
  }
}

String suggestName(List<Contact> contacts) {
  final names = contacts.map((c) => c.name).toList();
  final real = names.where((n) => !AppStore.looksLikePhone(n)).toList();
  if (real.isEmpty) return names.first;
  // Le nom le plus complet, en préférant l'orthographe avec accents (« Loïc Martin »).
  real.sort((a, b) {
    final acc = (b.runes.any((r) => r > 127) ? 1 : 0) - (a.runes.any((r) => r > 127) ? 1 : 0);
    return acc != 0 ? acc : b.length.compareTo(a.length);
  });
  return real.first;
}

/// Fenêtre de regroupement : nom du contact + aperçu des identités réunies.
class MergeDialog extends StatefulWidget {
  final List<Contact> contacts;
  const MergeDialog({super.key, required this.contacts});
  @override
  State<MergeDialog> createState() => _MergeDialogState();
}

class _MergeDialogState extends State<MergeDialog> {
  late final TextEditingController _name = TextEditingController(text: suggestName(widget.contacts));
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    final rooms = [for (final c in widget.contacts) ...c.rooms];
    return AlertDialog(
      title: const Text('Regrouper en un seul contact'),
      content: SizedBox(
        width: 380,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          TextField(
            controller: _name,
            autofocus: true,
            decoration: const InputDecoration(labelText: 'Nom du contact', border: OutlineInputBorder()),
          ),
          const SizedBox(height: 16),
          Text('Identités réunies (${rooms.length})', style: Theme.of(context).textTheme.labelLarge),
          const SizedBox(height: 6),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 260),
            child: ListView(shrinkWrap: true, children: [for (final r in rooms) IdentityRow(room: r)]),
          ),
        ]),
      ),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('Annuler')),
        FilledButton(
          onPressed: _busy
              ? null
              : () async {
                  setState(() => _busy = true);
                  final nav = Navigator.of(context);
                  try {
                    final key = await store.mergeContacts(widget.contacts.map((c) => c.key).toList(), _name.text);
                    nav.pop(key);
                  } catch (e) {
                    if (mounted) setState(() => _busy = false);
                  }
                },
          child: const Text('Regrouper'),
        ),
      ],
    );
  }
}

/// Choisir une conversation (identité) à ajouter à un contact.
class PickRoomDialog extends StatefulWidget {
  final Contact exclude;
  const PickRoomDialog({super.key, required this.exclude});
  @override
  State<PickRoomDialog> createState() => _PickRoomDialogState();
}

class _PickRoomDialogState extends State<PickRoomDialog> {
  final _qc = TextEditingController();
  String _q = '';
  @override
  Widget build(BuildContext context) {
    final rooms = store.rooms.values
        .where((r) => store.networkOf(r) != null && !widget.exclude.rooms.contains(r))
        .where((r) => _q.isEmpty || AppStore.normalize(store.roomName(r)).contains(AppStore.normalize(_q)))
        .toList();
    // les conversations au même prénom d'abord (probablement la même personne), puis les plus récentes
    final first = AppStore.normalize(widget.exclude.name).split(' ').first;
    int score(RoomInfo r) => first.length >= 3 && AppStore.normalize(store.roomName(r)).split(' ').first == first ? 0 : 1;
    rooms.sort((a, b) {
      final s = score(a) - score(b);
      return s != 0 ? s : b.lastTs.compareTo(a.lastTs);
    });
    return AlertDialog(
      title: Text('Ajouter à « ${widget.exclude.name} »'),
      content: SizedBox(
        width: 400,
        height: 460,
        child: Column(children: [
          TextField(
            controller: _qc,
            autofocus: true,
            decoration: InputDecoration(
                hintText: 'Rechercher une conversation',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: clearSearch(_qc, onCleared: () => setState(() => _q = ''))),
            onChanged: (v) => setState(() => _q = v),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: ListView.builder(
              itemCount: rooms.length,
              itemBuilder: (context, i) => InkWell(
                onTap: () => Navigator.pop(context, rooms[i]),
                child: IdentityRow(room: rooms[i]),
              ),
            ),
          ),
        ]),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Annuler'))],
    );
  }
}
