import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/app.dart';
import '../common/widgets.dart';

/// Ce qu'on partage d'un contact : nom, numéros, e-mails (fiche + identités connues).
class SharedCard {
  final String name;
  final List<String> phones;
  final List<String> emails;
  const SharedCard(this.name, this.phones, this.emails);

  static SharedCard of(Contact c, {AppStore? via}) {
    final s = via ?? store;
    return SharedCard(
      c.name,
      s.phonesOf(c),
      [for (final e in s.cardList(c.key, 'emails')) '${e['v']}'].where((e) => e.contains('@')).toList(),
    );
  }

  bool get isEmpty => phones.isEmpty && emails.isEmpty;

  /// Fiche vCard 3.0 : s'ouvre dans l'appli Contacts de n'importe quel téléphone.
  String vcard() {
    String esc(String s) => s.replaceAll('\\', '\\\\').replaceAll(',', '\\,').replaceAll(';', '\\;').replaceAll('\n', ' ');
    final parts = name.trim().split(RegExp(r'\s+'));
    final first = parts.isEmpty ? '' : parts.first;
    final last = parts.length > 1 ? parts.sublist(1).join(' ') : '';
    return [
      'BEGIN:VCARD',
      'VERSION:3.0',
      'FN:${esc(name)}',
      'N:${esc(last)};${esc(first)};;;',
      for (final p in phones) 'TEL;TYPE=CELL:$p',
      for (final e in emails) 'EMAIL:$e',
      'END:VCARD',
      '',
    ].join('\r\n');
  }

  /// Version texte, lisible partout (Messenger, Instagram… n'acceptent pas les fiches).
  String text() => [
        '👤 $name',
        for (final p in phones) '📞 $p',
        for (final e in emails) '✉️ $e',
      ].join('\n');

  String get fileName => '${name.replaceAll(RegExp(r'[^\p{L}\p{N}\- ]+', unicode: true), '').trim().replaceAll(' ', '_')}.vcf';
}

AppStore get _store => store;

/// Réseaux qui transmettent une fiche (.vcf) telle quelle ; ailleurs on envoie le texte.
bool sendsVcard(Network? n) =>
    n == null || n == Network.whatsapp || n == Network.sms || n == Network.signal || n == Network.telegram || n == Network.matrix;

/// Envoie la fiche d'un contact dans une conversation : fiche .vcf (enregistrable d'un toucher), ou texte.
Future<void> sendContactCard(RoomInfo room, SharedCard card, {String? replyTo, AppStore? via}) async {
  final store = via ?? _store;
  if (sendsVcard(store.networkOf(room))) {
    await store.sendFile(room, Uint8List.fromList(utf8.encode(card.vcard())), 'text/vcard', card.fileName, replyTo: replyTo);
  } else {
    await store.sendText(room, card.text(), replyTo: replyTo);
  }
}

/// Choisir un contact (recherche par nom). null si on annule.
Future<Contact?> pickContact(BuildContext context, {String title = 'Choisir un contact'}) {
  return showModalBottomSheet<Contact>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _ContactPicker(title: title),
  );
}

class _ContactPicker extends StatefulWidget {
  final String title;
  const _ContactPicker({required this.title});
  @override
  State<_ContactPicker> createState() => _ContactPickerState();
}

class _ContactPickerState extends State<_ContactPicker> {
  final _q = TextEditingController();

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final q = AppStore.normalize(_q.text);
    final all = store.contacts().where((c) => !c.rooms.any(store.isGroup)).toList()
      ..sort((a, b) => b.lastTs.compareTo(a.lastTs));
    final list = q.isEmpty ? all : all.where((c) => AppStore.normalize(c.name).contains(q)).toList();
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.75,
      child: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Text(widget.title, style: Theme.of(context).textTheme.titleMedium),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: TextField(
            controller: _q,
            autofocus: !kIsWeb && defaultTargetPlatform != TargetPlatform.android,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              hintText: 'Rechercher',
              prefixIcon: const Icon(Icons.search),
              suffixIcon: _q.text.isEmpty
                  ? null
                  : IconButton(
                      icon: const Icon(Icons.close),
                      onPressed: () => setState(_q.clear),
                    ),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(24)),
              isDense: true,
            ),
          ),
        ),
        Expanded(
          child: ListView.builder(
            itemCount: list.length,
            itemBuilder: (_, i) => ListTile(
              leading: ContactAvatar(contact: list[i], radius: 20),
              title: Text(list[i].name),
              onTap: () => Navigator.pop(context, list[i]),
            ),
          ),
        ),
      ]),
    );
  }
}

/// Bouton « Partager » d'une fiche : dans une conversation de l'appli, ou vers une autre appli.
Future<void> shareContact(BuildContext context, Contact c) async {
  final card = SharedCard.of(c);
  if (card.isEmpty) {
    toast(context, 'Aucun numéro ni e-mail à partager pour ${c.name}');
    return;
  }
  final android = !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  final where = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
          child: Text(card.text(), style: TextStyle(color: Theme.of(ctx).colorScheme.onSurfaceVariant)),
        ),
        ListTile(
          leading: const Icon(Icons.chat_bubble_outline),
          title: const Text('Envoyer à quelqu\'un'),
          onTap: () => Navigator.pop(ctx, 'chat'),
        ),
        ListTile(
          leading: Icon(android ? Icons.share_outlined : Icons.copy_rounded),
          title: Text(android ? 'Partager avec une autre appli' : 'Copier'),
          onTap: () => Navigator.pop(ctx, 'other'),
        ),
      ]),
    ),
  );
  if (!context.mounted || where == null) return;
  if (where == 'other') {
    if (android) {
      try {
        await const MethodChannel('fr.louis.messagerie/snap').invokeMethod('shareText', {'text': card.text()});
        return;
      } catch (_) {}
    }
    await Clipboard.setData(ClipboardData(text: card.text()));
    if (context.mounted) toast(context, 'Fiche de ${c.name} copiée');
    return;
  }
  final to = await pickContact(context, title: 'Envoyer la fiche de ${c.name} à…');
  if (to == null || !context.mounted) return;
  final rooms = [...to.rooms]..sort((a, b) => b.lastTs.compareTo(a.lastTs));
  if (rooms.isEmpty) return;
  try {
    await sendContactCard(rooms.first, card);
    if (context.mounted) toast(context, 'Fiche de ${c.name} envoyée à ${to.name}');
  } catch (_) {
    if (context.mounted) toast(context, 'Envoi impossible, réessaie');
  }
}
