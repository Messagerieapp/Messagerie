import 'package:flutter/material.dart';

import '../../core/app.dart';
import '../../core/settings.dart';
import '../common/widgets.dart';
import 'merge.dart';

/// « + » : ajouter une identité à un contact (une autre conversation, ou un numéro WhatsApp / SMS).
Future<void> addIdentity(BuildContext context, Contact c) async {
  final choice = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Text('Ajouter une identité à ${c.name}', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
        const SizedBox(height: 4),
        ListTile(
          leading: const Icon(Icons.forum_outlined),
          title: const Text('Une conversation existante'),
          subtitle: const Text('Messenger, Instagram, WhatsApp, SMS…'),
          onTap: () => Navigator.pop(ctx, 'room'),
        ),
        ListTile(
          leading: const Icon(Icons.dialpad),
          title: const Text('Un numéro de téléphone'),
          subtitle: const Text('Démarre la conversation sur WhatsApp ou par SMS'),
          onTap: () => Navigator.pop(ctx, 'phone'),
        ),
        const SizedBox(height: 8),
      ]),
    ),
  );
  if (!context.mounted || choice == null) return;
  if (choice == 'room') {
    final room = await showDialog<RoomInfo>(context: context, builder: (_) => PickRoomDialog(exclude: c));
    if (room == null) return;
    await store.linkRoom(c.key, room.id);
    if (context.mounted) toast(context, '${store.roomName(room)} ajouté à ${c.name}');
    return;
  }
  await _addPhone(context, c);
}

Future<void> _addPhone(BuildContext context, Contact c) async {
  final ctrl = TextEditingController();
  String net = 'whatsapp';
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setD) => AlertDialog(
        title: const Text('Numéro de téléphone'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
            controller: ctrl,
            autofocus: true,
            keyboardType: TextInputType.phone,
            decoration: const InputDecoration(hintText: '06 12 34 56 78', border: OutlineInputBorder()),
          ),
          const SizedBox(height: 12),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'whatsapp', label: Text('WhatsApp')),
              ButtonSegment(value: 'gmessages', label: Text('SMS')),
            ],
            selected: {net},
            onSelectionChanged: (s) => setD(() => net = s.first),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Ajouter')),
        ],
      ),
    ),
  );
  if (ok != true || !context.mounted) return;
  final number = ctrl.text.replaceAll(RegExp(r'[^0-9+]'), '').replaceFirst(RegExp(r'^0'), '+33');
  if (number.length < 8) return toast(context, 'Numéro incomplet');
  // Un numéro n'appartient qu'à une seule fiche.
  final owner = store.ownerOf('phones', number, except: c.key);
  if (owner != null) {
    final move = await confirm(context, 'Numéro déjà utilisé',
        'Ce numéro est sur la fiche de ${owner.name}. Regrouper ${owner.name} avec ${c.name} ?',
        ok: 'Regrouper');
    if (move) await store.mergeContacts([c.key, owner.key], c.name);
    return;
  }
  // le numéro va sur la fiche
  final card = Map<String, dynamic>.from(store.cardOf(c.key));
  final phones = List<Map<String, dynamic>>.from(store.cardList(c.key, 'phones'));
  if (!phones.any((p) => ContactsData.cardValueKey('phones', '${p['v']}') == ContactsData.cardValueKey('phones', number))) {
    phones.add({'v': number});
  }
  card['phones'] = phones;
  await store.saveCard(c.key, card);
  try {
    final r = await store.api!.bridge(net, 'POST', '/v3/create_dm/${Uri.encodeComponent(number)}');
    final roomId = (r['dm_room_mxid'] ?? r['room_id']) as String?;
    if (roomId != null) await store.linkRoom(c.key, roomId);
    if (context.mounted) toast(context, 'Numéro ajouté à ${c.name}');
  } catch (_) {
    if (context.mounted) {
      toast(context, 'Numéro ajouté à la fiche. La conversation ${net == 'whatsapp' ? 'WhatsApp' : 'SMS'} n\'a pas pu être créée (réseau non connecté ?)');
    }
  }
}
