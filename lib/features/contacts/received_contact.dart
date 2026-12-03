import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/app.dart';
import '../../core/settings.dart';
import '../common/widgets.dart';
import 'device_contacts.dart';
import 'directory_page.dart' show startChat;
import '../chat/conversation.dart';
import 'reach.dart';

/// Numéros de téléphone dans un message (06 12 34 56 78, +33 6 12 34 56 78…).
final phoneRe = RegExp(r'(?<![\w+])(?:\+\d{2,3}[\s.]?(?:\(0\)\s?)?|0)[1-9](?:[\s.-]?\d{2}){4}(?!\d)');

/// « 06 12… » → « +336… »
String normalizePhone(String s) {
  var n = s.replaceAll(RegExp(r'\(0\)'), '').replaceAll(RegExp(r'[^0-9+]'), '');
  if (n.startsWith('00')) n = '+${n.substring(2)}';
  if (n.startsWith('0')) n = '+33${n.substring(1)}';
  return n;
}

/// Texte avec les numéros touchables (soulignés).
List<InlineSpan> phoneSpans(BuildContext context, String text) {
  final out = <InlineSpan>[];
  var i = 0;
  for (final m in phoneRe.allMatches(text)) {
    if (m.start > i) out.add(TextSpan(text: text.substring(i, m.start)));
    final number = m.group(0)!;
    out.add(TextSpan(
      text: number,
      style: const TextStyle(decoration: TextDecoration.underline),
      recognizer: TapGestureRecognizer()..onTap = () => showReceivedContact(context, ReceivedContact(phones: [number])),
    ));
    i = m.end;
  }
  if (i < text.length) out.add(TextSpan(text: text.substring(i)));
  return out;
}

class ReceivedContact {
  final String? name;
  final List<String> phones;
  final List<String> emails;
  const ReceivedContact({this.name, this.phones = const [], this.emails = const []});

  /// Lecture simple d'une fiche vCard (.vcf) : nom, numéros, e-mails (première fiche).
  static ReceivedContact? parseVcard(String raw) {
    // lignes repliées (commencent par un espace) recollées
    final text = raw.replaceAll(RegExp(r'\r?\n[ \t]'), '');
    String? name;
    String? n;
    final phones = <String>[];
    final emails = <String>[];
    for (final line in const LineSplitter().convert(text)) {
      final idx = line.indexOf(':');
      if (idx < 0) continue;
      final key = line.substring(0, idx).toUpperCase();
      final value = line.substring(idx + 1).trim();
      if (value.isEmpty) continue;
      final prop = key.split(';').first.split('.').last;
      switch (prop) {
        case 'FN':
          name ??= value.replaceAll(r'\,', ',');
        case 'N':
          final p = value.split(';');
          n ??= [if (p.length > 1) p[1], p[0]].where((x) => x.trim().isNotEmpty).join(' ');
        case 'TEL':
          phones.add(value.replaceFirst(RegExp(r'^tel:', caseSensitive: false), ''));
        case 'EMAIL':
          emails.add(value);
        case 'END':
          if (value.toUpperCase() == 'VCARD') break;
      }
      if (prop == 'END') break;
    }
    name ??= n;
    if ((name == null || name.isEmpty) && phones.isEmpty && emails.isEmpty) return null;
    return ReceivedContact(name: name, phones: phones, emails: emails);
  }

  Map<String, dynamic> get card => {
        if (phones.isNotEmpty) 'phones': [for (final p in phones) {'v': normalizePhone(p)}],
        if (emails.isNotEmpty) 'emails': [for (final e in emails) {'v': e}],
      };
}

/// Fiche reçue (vCard) dans une conversation : nom + numéro, bouton « Ajouter ».
class VcardChip extends StatefulWidget {
  final String mxc;
  final Color fg;
  const VcardChip({super.key, required this.mxc, required this.fg});
  @override
  State<VcardChip> createState() => _VcardChipState();
}

class _VcardChipState extends State<VcardChip> {
  static final Map<String, ReceivedContact?> _cache = {};
  ReceivedContact? _c;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (_cache.containsKey(widget.mxc)) {
      _c = _cache[widget.mxc];
    } else {
      try {
        final bytes = await store.api!.download(widget.mxc);
        _c = ReceivedContact.parseVcard(utf8.decode(bytes, allowMalformed: true));
      } catch (_) {}
      _cache[widget.mxc] = _c;
    }
    if (mounted) setState(() => _loading = false);
  }

  @override
  Widget build(BuildContext context) {
    final c = _c;
    final fg = widget.fg;
    return InkWell(
      onTap: c == null ? null : () => showReceivedContact(context, c),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        CircleAvatar(radius: 20, backgroundColor: fg.withValues(alpha: 0.15), child: Icon(Icons.person, color: fg)),
        const SizedBox(width: 10),
        Flexible(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text(_loading ? 'Fiche contact…' : (c?.name ?? 'Fiche contact'),
                style: TextStyle(color: fg, fontSize: 15.5, fontWeight: FontWeight.w600)),
            if (c != null && c.phones.isNotEmpty) Text(c.phones.first, style: TextStyle(color: fg.withValues(alpha: 0.85))),
            if (c != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text('Ajouter à mes contacts', style: TextStyle(color: fg, decoration: TextDecoration.underline)),
              ),
          ]),
        ),
      ]),
    );
  }
}

/// Choix pour un numéro ou une fiche reçus : nouveau contact, identité d'un contact existant, appeler, copier.
Future<void> showReceivedContact(BuildContext context, ReceivedContact rc) async {
  final phone = rc.phones.isEmpty ? null : rc.phones.first;
  final owner = phone == null ? null : store.ownerOf('phones', normalizePhone(phone));
  final v = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Text(rc.name ?? phone ?? 'Contact', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
        if (rc.name != null && phone != null) Text(phone),
        const SizedBox(height: 4),
        if (owner != null)
          ListTile(
            leading: const Icon(Icons.check_circle, color: Colors.green),
            title: Text('Déjà dans tes contacts : ${owner.name}'),
            subtitle: const Text('Ouvrir la conversation'),
            onTap: () => Navigator.pop(ctx, 'open'),
          )
        else ...[
          ListTile(
            leading: const Icon(Icons.person_add_alt_1),
            title: const Text('Nouveau contact'),
            onTap: () => Navigator.pop(ctx, 'new'),
          ),
          ListTile(
            leading: const Icon(Icons.group_add_outlined),
            title: const Text('Ajouter à un contact existant'),
            subtitle: const Text('Comme nouvelle identité (numéro, e-mail)'),
            onTap: () => Navigator.pop(ctx, 'existing'),
          ),
        ],
        if (phone != null)
          ListTile(
            leading: const Icon(Icons.chat_bubble_outline),
            title: const Text('Envoyer un message'),
            subtitle: const Text('WhatsApp ou SMS'),
            onTap: () => Navigator.pop(ctx, 'message'),
          ),
        if (phone != null)
          ListTile(leading: const Icon(Icons.call_outlined), title: const Text('Appeler'), onTap: () => Navigator.pop(ctx, 'call')),
        if (phone != null)
          ListTile(leading: const Icon(Icons.copy), title: const Text('Copier le numéro'), onTap: () => Navigator.pop(ctx, 'copy')),
        const SizedBox(height: 8),
      ]),
    ),
  );
  if (!context.mounted || v == null) return;
  switch (v) {
    case 'message':
      await startChat(context, rc.name ?? phone!, normalizePhone(phone!));
    case 'call':
      await openUrl(context, Uri.parse('tel:${normalizePhone(phone!)}'));
    case 'copy':
      await Clipboard.setData(ClipboardData(text: phone!));
      if (context.mounted) toast(context, 'Numéro copié');
    case 'open':
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => ConversationPage(contactKey: owner!.key)));
    case 'new':
      await _createNew(context, rc);
    case 'existing':
      await _addToExisting(context, rc);
  }
}

Future<void> _createNew(BuildContext context, ReceivedContact rc) async {
  final name = TextEditingController(text: rc.name ?? '');
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Nouveau contact'),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        TextField(
            controller: name,
            autofocus: rc.name == null,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(labelText: 'Prénom et nom')),
        const SizedBox(height: 8),
        for (final p in rc.phones) Text('📞 $p'),
        for (final e in rc.emails) Text('✉️ $e'),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Créer')),
      ],
    ),
  );
  if (ok != true || name.text.trim().isEmpty || !context.mounted) return;
  if (!DeviceContacts.available) {
    toast(context, 'La création de contacts se fait depuis le téléphone');
    return;
  }
  final id = await DeviceContacts.create(name.text.trim(), rc.card);
  if (id != null) await DeviceContacts.sync();
  if (context.mounted) {
    toast(context, id != null ? '${name.text.trim()} ajouté à tes contacts' : 'Contact non créé : autorise l\'accès aux contacts');
  }
}

Future<void> _addToExisting(BuildContext context, ReceivedContact rc) async {
  final c = await showDialog<Contact>(context: context, builder: (_) => const _PickContactDialog());
  if (c == null || !context.mounted) return;
  // un numéro n'appartient qu'à une fiche : si un autre contact l'a, on propose de regrouper
  for (final p in rc.phones) {
    final owner = store.ownerOf('phones', normalizePhone(p), except: c.key);
    if (owner != null) {
      final move = await confirm(context, 'Numéro déjà utilisé',
          'Ce numéro est sur la fiche de ${owner.name}. Regrouper ${owner.name} avec ${c.name} ?',
          ok: 'Regrouper');
      if (move) await store.mergeContacts([c.key, owner.key], c.name);
      return;
    }
  }
  final card = Map<String, dynamic>.from(store.cardOf(c.key));
  for (final f in ['phones', 'emails']) {
    final list = List<Map<String, dynamic>>.from(store.cardList(c.key, f));
    for (final x in (rc.card[f] as List? ?? const [])) {
      final v = '${x['v']}';
      if (!list.any((y) => ContactsData.cardValueKey(f, '${y['v']}') == ContactsData.cardValueKey(f, v))) list.add({'v': v});
    }
    card[f] = list;
  }
  await store.saveCard(c.key, card);
  if (context.mounted) toast(context, 'Ajouté à la fiche de ${c.name}');
}

class _PickContactDialog extends StatefulWidget {
  const _PickContactDialog();
  @override
  State<_PickContactDialog> createState() => _PickContactDialogState();
}

class _PickContactDialogState extends State<_PickContactDialog> {
  final _qc = TextEditingController();
  String _q = '';
  @override
  Widget build(BuildContext context) {
    final q = AppStore.normalize(_q);
    final list = store
        .contacts(focus: false)
        .where((c) => !c.rooms.any(store.isGroup))
        .where((c) => q.isEmpty || AppStore.normalize(c.name).contains(q))
        .toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return AlertDialog(
      title: const Text('Ajouter à quel contact ?'),
      content: SizedBox(
        width: 400,
        height: 460,
        child: Column(children: [
          TextField(
            controller: _qc,
            autofocus: true,
            decoration: InputDecoration(
                hintText: 'Rechercher',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: clearSearch(_qc, onCleared: () => setState(() => _q = ''))),
            onChanged: (v) => setState(() => _q = v),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: ListView.builder(
              itemCount: list.length,
              itemBuilder: (context, i) => ListTile(
                leading: ContactAvatar(contact: list[i], radius: 18),
                title: Text(list[i].name),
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
