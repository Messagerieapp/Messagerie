import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_contacts/flutter_contacts.dart' as fc;

import '../../core/app.dart';
import '../broadcast/broadcast_page.dart';
import '../chat/conversation.dart';
import '../../core/diag.dart';
import '../../core/matrix_api.dart';
import '../../core/store.dart';
import '../common/widgets.dart';
import 'birthday_banner.dart';
import 'device_contacts.dart';
import 'reach.dart';
import 'tags.dart';
import '../tidy/analysis.dart';

/// Tous mes contacts : ceux avec qui j'échange (fiches Messagerie) et ceux du téléphone / Google.
class DirectoryPage extends StatefulWidget {
  final ValueChanged<String> onOpenCard;
  const DirectoryPage({super.key, required this.onOpenCard});
  @override
  State<DirectoryPage> createState() => _DirectoryPageState();
}

class _DirectoryPageState extends State<DirectoryPage> {
  final _qc = TextEditingController();
  String _q = '';
  bool _loading = false;
  bool _all = false; // « Tous » : aussi les contacts venus des messageries (numéros, entreprises…)
  String? _filter; // filtre de tri (numéros seuls, alphabet étranger…)
  bool _showHidden = false;

  static const _filters = <String, String>{
    'noname': 'Numéros seuls',
    'script': 'Autre alphabet',
    'foreign': 'Numéro étranger',
    'lang': 'Pas en français',
    'auto': 'Entreprises et services',
    'old': 'Rien depuis 6 mois',
    'never': 'Jamais écrit',
    'single': 'Un seul réseau',
  };

  static const _fr = ['33', '262', '590', '594', '596', '687', '689', '508', '681'];

  static bool _match(String f, Contact c) {
    switch (f) {
      case 'noname':
        return _noName(c);
      case 'script':
        return nonLatinScript(c.name) != null;
      case 'foreign':
        return store.phonesOf(c).any((p) {
          final d = p.replaceAll(RegExp(r'[^0-9+]'), '');
          if (!d.startsWith('+') && !d.startsWith('00')) return false;
          final n = d.replaceFirst(RegExp(r'^(\+|00)'), '');
          return !_fr.any(n.startsWith);
        });
      case 'lang':
        final l = guessLanguage(textOf(c, max: 40));
        return l != null && l != 'français';
      case 'auto':
        final r = weirdNumberReason(c);
        return r != null && r != 'Numéro étranger';
      case 'old':
        final last = c.lastMsg;
        return last == null || DateTime.now().millisecondsSinceEpoch - last.ts > 183 * 86400000;
      case 'never':
        return !store.mergedTimeline(c).any((m) => m.mine);
      case 'single':
        return store.networksOf(c).length <= 1;
    }
    return false;
  }

  /// Vrai contact : dans le carnet du téléphone, ou favori.
  static bool _inBook(Contact c, Set<String> linkedKeys) =>
      linkedKeys.contains(c.key) || store.isFavorite(c.key);

  static bool _noName(Contact c) => !RegExp(r'[A-Za-zÀ-ÿ]').hasMatch(c.name);

  Future<void> _hide(Contact c) async {
    await store.dismissAll(['dir:${c.key}']);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('${c.name} masqué des contacts'),
        action: SnackBarAction(label: 'Annuler', onPressed: () => store.restoreDismissed(['dir:${c.key}'])),
      ));
    }
  }

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    if (!DeviceContacts.available) return;
    setState(() => _loading = true);
    await DeviceContacts.sync();
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _create() async {
    final name = TextEditingController();
    final phone = TextEditingController();
    final email = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Nouveau contact'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: name, autofocus: true, textCapitalization: TextCapitalization.words, decoration: const InputDecoration(labelText: 'Prénom et nom')),
          TextField(controller: phone, keyboardType: TextInputType.phone, decoration: const InputDecoration(labelText: 'Téléphone')),
          TextField(controller: email, keyboardType: TextInputType.emailAddress, decoration: const InputDecoration(labelText: 'E-mail')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Créer')),
        ],
      ),
    );
    if (ok != true || name.text.trim().isEmpty || !mounted) return;
    if (phone.text.trim().isNotEmpty) {
      final owner = store.ownerOf('phones', phone.text);
      if (owner != null) {
        toast(context, 'Ce numéro est déjà dans la fiche de ${owner.name}');
        widget.onOpenCard(owner.key);
        return;
      }
    }
    final card = {
      if (phone.text.trim().isNotEmpty) 'phones': [{'v': phone.text.trim()}],
      if (email.text.trim().isNotEmpty) 'emails': [{'v': email.text.trim()}],
    };
    if (DeviceContacts.available) {
      final id = await DeviceContacts.create(name.text, card);
      if (mounted) toast(context, id != null ? 'Contact créé (aussi dans Google Contacts)' : 'Contact non créé : autorise l\'accès aux contacts');
      await _refresh();
    } else if (mounted) {
      toast(context, 'La création de contacts se fait depuis le téléphone');
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final q = AppStore.normalize(_q);
        final linkedKeys = DeviceContacts.linked.values.toSet();
        // sans accès au carnet (PC, navigateur) : on montre tout, il n'y a rien pour trier
        final filtering = !_all && _filter == null && linkedKeys.isNotEmpty; // un filtre de tri cherche partout
        final everyone = store
            .contacts(focus: false)
            .where((c) => c.rooms.isNotEmpty && !store.isGroup(c.rooms.first))
            .where((c) => !store.isDismissed('dir:${c.key}'))
            .toList();
        final hiddenCount = filtering ? everyone.where((c) => !_inBook(c, linkedKeys)).length : 0;
        final noName = _all && _filter == null ? everyone.where(_noName).toList() : const <Contact>[];
        final hidden = store
            .contacts(focus: false)
            .where((c) => c.rooms.isNotEmpty && store.isDismissed('dir:${c.key}'))
            .toList();
        final mine = everyone
            .where((c) => !filtering || _inBook(c, linkedKeys))
            .where((c) => _filter == null || _match(_filter!, c))
            .where((c) => q.isEmpty || AppStore.normalize(c.name).contains(q))
            .toList()
          ..sort((a, b) => AppStore.normalize(a.name).compareTo(AppStore.normalize(b.name)));
        final phoneOnly = DeviceContacts.unlinked.where((d) => q.isEmpty || AppStore.normalize(d.displayName ?? '').contains(q)).toList();
        final birthdays = mine.where((c) => isBirthdayToday(store.cardOf(c.key)['birthday'] as String?) && !store.birthdayDismissed(c.key)).toList();
        return Scaffold(
          appBar: AppBar(
            title: const Text('Contacts', style: TextStyle(fontWeight: FontWeight.w700)),
            actions: [
              if (DeviceContacts.available) IconButton(tooltip: 'Nouveau contact', icon: const Icon(Icons.person_add_alt_1), onPressed: _create),
            ],
          ),
          body: ListView(children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
              child: TextField(
                controller: _qc,
                onChanged: (v) => setState(() => _q = v),
                decoration: InputDecoration(
                  hintText: 'Rechercher un contact',
                  prefixIcon: const Icon(Icons.search),
                  suffixIcon: clearSearch(_qc, onCleared: () => setState(() => _q = '')),
                  isDense: true,
                  filled: true,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide.none),
                ),
              ),
            ),
            if (_loading) const LinearProgressIndicator(minHeight: 2),
            if (DeviceContacts.available && !_loading && DeviceContacts.unlinked.isEmpty && mine.isEmpty)
              ListTile(
                leading: const Icon(Icons.contacts_outlined),
                title: const Text('Afficher les contacts du téléphone'),
                subtitle: const Text('Numéros, e-mails et anniversaires complètent les fiches'),
                onTap: () async {
                  await DeviceContacts.requestPermission();
                  await _refresh();
                },
              ),
            for (final c in birthdays)
              BirthdayBanner(
                contact: c,
                emojiSize: 28,
                onOpen: () {
                  Navigator.pop(context);
                  widget.onOpenCard('chat:${c.key}');
                },
              ),
            if (linkedKeys.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
                child: SegmentedButton<bool>(
                  showSelectedIcon: false,
                  segments: [
                    const ButtonSegment(value: false, label: Text('Mon carnet')),
                    ButtonSegment(value: true, label: Text(hiddenCount > 0 ? 'Tous (+$hiddenCount)' : 'Tous')),
                  ],
                  selected: {_all},
                  onSelectionChanged: (v) => setState(() => _all = v.first),
                ),
              ),
            if (q.isEmpty)
              ListTile(
                leading: const Icon(Icons.forward_to_inbox_outlined),
                title: const Text('Mailing'),
                subtitle: const Text('Le même message, chacun le reçoit séparément'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const BroadcastPage())),
              ),
            // tri rapide : un filtre, puis tout masquer d'un coup
            SizedBox(
              height: 44,
              child: ChipCarousel(children: [
                for (final e in _filters.entries)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: FilterChip(
                      label: Text(e.value),
                      selected: _filter == e.key,
                      onSelected: (v) => setState(() => _filter = v ? e.key : null),
                    ),
                  ),
              ]),
            ),
            if (_filter != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                child: Row(children: [
                  Expanded(child: Text('${mine.length} contact${mine.length > 1 ? 's' : ''}', style: const TextStyle(fontWeight: FontWeight.w600))),
                  if (mine.isNotEmpty)
                    FilledButton.tonalIcon(
                      icon: const Icon(Icons.visibility_off_outlined),
                      label: const Text('Tout masquer'),
                      onPressed: () async {
                        final keys = mine.map((c) => 'dir:${c.key}').toList();
                        await store.dismissAll(keys);
                        if (!context.mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                          content: Text('${keys.length} contacts masqués'),
                          action: SnackBarAction(label: 'Annuler', onPressed: () => store.restoreDismissed(keys)),
                        ));
                      },
                    ),
                ]),
              ),
            if (noName.length > 1)
              ListTile(
                leading: const Icon(Icons.visibility_off_outlined),
                title: Text('Masquer les ${noName.length} numéros sans nom'),
                subtitle: const Text('Les conversations restent, seule la liste des contacts est allégée'),
                onTap: () async {
                  await store.dismissAll(noName.map((c) => 'dir:${c.key}'));
                  if (context.mounted) toast(context, '${noName.length} numéros masqués');
                },
              ),
            for (final c in mine)
              ListTile(
                onLongPress: () => _hide(c),
                leading: ContactAvatar(contact: c, radius: 22),
                title: Text(c.name),
                subtitle: Text([
                  ...[store.cardOf(c.key)['job'], store.cardOf(c.key)['company']].whereType<String>(),
                  if (store.phonesOf(c).isNotEmpty) store.phonesOf(c).first,
                ].join(' · '), maxLines: 1, overflow: TextOverflow.ellipsis),
                onTap: () => widget.onOpenCard(c.key),
              ),
            if (hidden.isNotEmpty && _filter == null && q.isEmpty) ...[
              ListTile(
                leading: const Icon(Icons.visibility_off_outlined),
                title: Text('Contacts masqués (${hidden.length})'),
                trailing: Icon(_showHidden ? Icons.expand_less : Icons.expand_more),
                onTap: () => setState(() => _showHidden = !_showHidden),
              ),
              if (_showHidden) ...[
                ListTile(
                  dense: true,
                  title: const Text('Tout réafficher'),
                  leading: const Icon(Icons.restore),
                  onTap: () => store.restoreDismissed(hidden.map((c) => 'dir:${c.key}')),
                ),
                for (final c in hidden)
                  ListTile(
                    leading: ContactAvatar(contact: c, radius: 18),
                    title: Text(c.name),
                    trailing: TextButton(
                        onPressed: () => store.restoreDismissed(['dir:${c.key}']), child: const Text('Réafficher')),
                  ),
              ],
            ],
            if (phoneOnly.isNotEmpty && _filter == null) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 20, 16, 6),
                child: Text('DANS LE TÉLÉPHONE, SANS CONVERSATION',
                    style: TextStyle(fontSize: 12.5, color: Theme.of(context).colorScheme.onSurfaceVariant)),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
                child: Text('Touche un contact pour le classer Pro, Perso ou Famille.',
                    style: TextStyle(fontSize: 12.5, color: Theme.of(context).colorScheme.onSurfaceVariant)),
              ),
              for (final d in phoneOnly) _DeviceTile(d: d),
            ],
            const SizedBox(height: 40),
          ]),
        );
      },
    );
  }
}

class _DeviceTile extends StatelessWidget {
  final fc.Contact d;
  const _DeviceTile({required this.d});
  @override
  Widget build(BuildContext context) {
    final card = DeviceContacts.cardFrom(d);
    final phones = (card['phones'] as List?)?.map((p) => '${p['v']}').toList() ?? const <String>[];
    final tags = {for (final p in phones) ...store.tagsOfPhone(p)};
    Future<void> choose() async {
      if (phones.isEmpty) return;
      final t = await pickTags(context, current: tags, title: d.displayName);
      if (t != null) await store.setPhoneTags(phones, t);
    }

    return ListTile(
      // toucher = écrire (comme dans toutes les messageries) ; appui long = étiquettes
      onTap: phones.isEmpty ? null : () => startChat(context, d.displayName ?? '', phones.first),
      onLongPress: choose,
      leading: PlainAvatar(name: d.displayName ?? '?', radius: 22),
      title: Wrap(spacing: 6, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
        Text(d.displayName ?? ''),
        for (final t in tags) TagBadge(t),
      ]),
      subtitle: Text([
        if (phones.isNotEmpty) phones.first,
        if (card['birthday'] != null) '🎂 ${formatBirthday(card['birthday'] as String?)}',
      ].join(' · ')),
      trailing: phones.isEmpty
          ? null
          : Row(mainAxisSize: MainAxisSize.min, children: [
              IconButton(tooltip: 'Appeler', icon: const Icon(Icons.call_outlined), onPressed: () => openUrl(context, Uri.parse(telUri(phones.first)))),
              IconButton(
                tooltip: 'Écrire',
                icon: const Icon(Icons.chat_bubble_outline),
                onPressed: () => startChat(context, d.displayName ?? '', phones.first),
              ),
            ]),
    );
  }
}

/// Démarrer une conversation avec un numéro : celle qui existe déjà si on en a une, sinon une
/// nouvelle sur WhatsApp ou par SMS (via les passerelles du serveur). On voit toujours ce qui se passe.
Future<void> startChat(BuildContext context, String name, String phone) async {
  final number = phone.replaceAll(RegExp(r'[^0-9+]'), '').replaceFirst(RegExp(r'^00'), '+').replaceFirst(RegExp(r'^0'), '+33');
  void open(String key) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ConversationPage(contactKey: key)));
  final existing = store.chatForPhone(number);
  final choice = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Text('Écrire à $name', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
        if (existing != null)
          ListTile(
            leading: const Icon(Icons.chat_bubble_rounded),
            title: const Text('Ouvrir notre conversation'),
            subtitle: Text(existing.name),
            onTap: () => Navigator.pop(ctx, 'open'),
          ),
        ListTile(
            leading: const Icon(Icons.phone_in_talk_rounded, color: Color(0xFF25D366)),
            title: const Text('Sur WhatsApp'),
            onTap: () => Navigator.pop(ctx, 'whatsapp')),
        ListTile(
            leading: const Icon(Icons.sms_rounded, color: Color(0xFF8E8E93)),
            title: const Text('Par SMS'),
            onTap: () => Navigator.pop(ctx, 'gmessages')),
        const SizedBox(height: 8),
      ]),
    ),
  );
  if (choice == null || !context.mounted) return;
  if (choice == 'open') return open(existing!.key);
  final net = choice == 'whatsapp' ? 'WhatsApp' : 'SMS';
  // la passerelle peut mettre quelques secondes : on le montre au lieu de laisser croire que rien ne se passe
  final nav = Navigator.of(context, rootNavigator: true);
  var waiting = true;
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => PopScope(
      canPop: false,
      child: AlertDialog(
        content: Row(children: [
          const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5)),
          const SizedBox(width: 16),
          Expanded(child: Text('Ouverture de la conversation $net…')),
        ]),
      ),
    ),
  );
  void done() {
    if (waiting) {
      waiting = false;
      nav.pop();
    }
  }

  String? roomId;
  String? error;
  try {
    final r = await store.api!.bridge(choice, 'POST', '/v3/create_dm/${Uri.encodeComponent(number)}');
    roomId = (r['dm_room_mxid'] ?? r['dm_room_id'] ?? r['room_id']) as String?;
  } on MatrixException catch (e) {
    error = e.status == 404 && e.errcode == 'M_NOT_FOUND'
        ? '$number n\'est pas sur $net'
        : e.message.isNotEmpty
            ? e.message
            : 'erreur ${e.status}';
  } catch (e) {
    error = 'pas de réponse du serveur';
  }
  if (error != null) {
    done();
    Diag.count('ecrire_echec');
    if (!context.mounted) return;
    final other = choice == 'whatsapp' ? 'SMS' : 'WhatsApp';
    final retry = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Conversation $net impossible'),
        content: Text('$error.\n\nVérifie que $net est connecté (Réglages → Mes réseaux), ou essaie par $other.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Fermer')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text('Essayer par $other')),
        ],
      ),
    );
    if (retry == true && context.mounted) {
      // même chemin, autre réseau
      final r2 = choice == 'whatsapp' ? 'gmessages' : 'whatsapp';
      return _createAndOpen(context, r2, number, name);
    }
    return;
  }
  final found = await _waitRoom(roomId);
  done();
  if (!context.mounted) return;
  if (found == null) {
    toast(context, 'Conversation créée : elle apparaît dans la liste dans un instant');
    return;
  }
  open(found.key);
}

/// Deuxième essai (autre réseau), sans redemander.
Future<void> _createAndOpen(BuildContext context, String bridge, String number, String name) async {
  final net = bridge == 'whatsapp' ? 'WhatsApp' : 'SMS';
  try {
    final r = await store.api!.bridge(bridge, 'POST', '/v3/create_dm/${Uri.encodeComponent(number)}');
    final found = await _waitRoom((r['dm_room_mxid'] ?? r['dm_room_id'] ?? r['room_id']) as String?);
    if (!context.mounted) return;
    if (found == null) return toast(context, 'Conversation $net créée : elle apparaît dans la liste dans un instant');
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => ConversationPage(contactKey: found.key)));
  } catch (e) {
    if (context.mounted) toast(context, 'Conversation $net impossible aussi : $e');
  }
}

/// La conversation créée par la passerelle arrive en invitation, l'appli la rejoint : on attend (20 s au plus).
Future<Contact?> _waitRoom(String? roomId) async {
  if (roomId == null) return null;
  for (var i = 0; i < 40; i++) {
    final c = store.contacts(focus: false).where((c) => c.rooms.any((r) => r.id == roomId)).firstOrNull;
    if (c != null) return c;
    if (i == 4) unawaited(store.acceptInvites());
    await Future.delayed(const Duration(milliseconds: 500));
  }
  return null;
}
