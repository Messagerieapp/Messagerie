import 'package:flutter/material.dart';
import 'package:flutter_contacts/flutter_contacts.dart' as fc;

import '../../core/app.dart';
import '../../core/settings.dart';
import '../common/widgets.dart';
import 'device_contacts.dart';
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
        if (DeviceContacts.available)
          ListTile(
            leading: const Icon(Icons.contacts_outlined),
            title: const Text('Depuis mes contacts du téléphone'),
            subtitle: const Text('Pas besoin de connaître le numéro'),
            onTap: () => Navigator.pop(ctx, 'book'),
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
  String? prefill;
  if (choice == 'book') {
    prefill = await pickPhoneFromDevice(context, hint: c.name);
    if (prefill == null || !context.mounted) return;
  }
  await _addPhone(context, c, prefill: prefill);
}

/// Carnet du téléphone (contacts Google) : on choisit une personne, puis son numéro s'il y en a plusieurs.
Future<String?> pickPhoneFromDevice(BuildContext context, {String? hint}) async {
  if (!await DeviceContacts.hasPermission() && !await DeviceContacts.requestPermission()) {
    if (context.mounted) toast(context, 'Autorise l\'accès aux contacts pour choisir dans ton carnet');
    return null;
  }
  List<fc.Contact> all;
  try {
    all = await fc.FlutterContacts.getAll(properties: {fc.ContactProperty.name, fc.ContactProperty.phone});
  } catch (_) {
    if (context.mounted) toast(context, 'Lecture du carnet impossible');
    return null;
  }
  all = all.where((x) => x.phones.isNotEmpty).toList()
    ..sort((a, b) => (a.displayName ?? '').toLowerCase().compareTo((b.displayName ?? '').toLowerCase()));
  if (!context.mounted) return null;
  final person = await showDialog<fc.Contact>(context: context, builder: (_) => _DevicePicker(all: all, hint: hint));
  if (person == null || !context.mounted) return null;
  final numbers = <String>[];
  for (final p in person.phones) {
    if (!numbers.any((n) => ContactsData.cardValueKey('phones', n) == ContactsData.cardValueKey('phones', p.number))) {
      numbers.add(p.number);
    }
  }
  if (numbers.length == 1) return numbers.first;
  return showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Text('Quel numéro de ${person.displayName ?? ''} ?', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
        for (final n in numbers)
          ListTile(leading: const Icon(Icons.phone_outlined), title: Text(n), onTap: () => Navigator.pop(ctx, n)),
        const SizedBox(height: 8),
      ]),
    ),
  );
}

class _DevicePicker extends StatefulWidget {
  final List<fc.Contact> all;
  final String? hint;
  const _DevicePicker({required this.all, this.hint});
  @override
  State<_DevicePicker> createState() => _DevicePickerState();
}

class _DevicePickerState extends State<_DevicePicker> {
  late String _q = (widget.hint ?? '').split(' ').first;
  late final _ctrl = TextEditingController(text: _q);

  @override
  Widget build(BuildContext context) {
    final q = AppStore.normalize(_q);
    final list = widget.all.where((x) => q.isEmpty || AppStore.normalize(x.displayName ?? '').contains(q)).toList();
    return AlertDialog(
      title: const Text('Mes contacts'),
      content: SizedBox(
        width: 400,
        height: 460,
        child: Column(children: [
          TextField(
            controller: _ctrl,
            autofocus: true,
            decoration: const InputDecoration(hintText: 'Rechercher', prefixIcon: Icon(Icons.search)),
            onChanged: (v) => setState(() => _q = v),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: list.isEmpty
                ? const Center(child: Text('Aucun contact trouvé'))
                : ListView.builder(
                    itemCount: list.length,
                    itemBuilder: (context, i) => ListTile(
                      leading: CircleAvatar(child: Text((list[i].displayName ?? '?').characters.first.toUpperCase())),
                      title: Text(list[i].displayName ?? ''),
                      subtitle: Text(list[i].phones.first.number),
                      onTap: () => Navigator.pop(context, list[i]),
                    ),
                  ),
          ),
        ]),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Annuler'))],
    );
  }
}

Future<void> _addPhone(BuildContext context, Contact c, {String? prefill}) async {
  final ctrl = TextEditingController(text: prefill ?? '');
  String net = 'whatsapp';
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setD) => AlertDialog(
        title: const Text('Numéro de téléphone'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          if (DeviceContacts.available)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                icon: const Icon(Icons.contacts_outlined),
                label: const Text('Choisir dans mes contacts'),
                onPressed: () async {
                  final n = await pickPhoneFromDevice(ctx, hint: c.name);
                  if (n != null) setD(() => ctrl.text = n);
                },
              ),
            ),
          TextField(
            controller: ctrl,
            autofocus: prefill == null,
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
  final number = ctrl.text.replaceAll(RegExp(r'[^0-9+]'), '').replaceFirst(RegExp(r'^00'), '+').replaceFirst(RegExp(r'^0'), '+33');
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
