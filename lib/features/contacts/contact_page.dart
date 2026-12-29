import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/app.dart';
import '../agenda/agenda.dart';
import '../agenda/birthday_agenda.dart';
import '../chat/conversation_media.dart';
import 'mute.dart';
import 'share_contact.dart';
import '../common/widgets.dart';
import '../../core/models.dart';
import '../../core/settings.dart';
import 'blocked_page.dart';
import 'device_contacts.dart';
import '../mail/mail_page.dart';
import '../mail/mail_service.dart';
import 'add_identity.dart';
import 'reach.dart';
import 'tags.dart';

/// Fiche contact : infos (téléphones, e-mails, anniversaire, société…), identités sur chaque réseau,
/// pro / perso. Lecture tranquille par défaut ; rien ne se supprime sans toucher « Modifier » d'abord.
class ContactPage extends StatefulWidget {
  final String contactKey;
  final ValueChanged<String> onKeyChanged;
  final VoidCallback? onMessage; // ouverte depuis Contacts : « Message » ouvre la conversation
  const ContactPage({super.key, required this.contactKey, required this.onKeyChanged, this.onMessage});
  @override
  State<ContactPage> createState() => _ContactPageState();
}

class _ContactPageState extends State<ContactPage> {
  bool _editing = false;
  late Map<String, dynamic> _card;
  final Map<String, TextEditingController> _text = {};
  String? _birthdayError;

  String get contactKey => widget.contactKey;

  TextEditingController _ctrl(String field) =>
      _text.putIfAbsent(field, () => TextEditingController(
          text: field == 'birthday' ? birthdayToInput(_card[field] as String?) : (_card[field] as String?) ?? ''));

  void _startEdit() {
    _card = Map<String, dynamic>.from(store.cardOf(contactKey));
    for (final f in ['phones', 'emails']) {
      _card[f] = store.cardList(contactKey, f);
    }
    _text.clear();
    _birthdayError = null;
    setState(() => _editing = true);
  }

  Future<void> _finishEdit() async {
    // seulement si le champ a été affiché (liste défilante) : sinon la date reste telle quelle
    final typed = _text['birthday']?.text.trim();
    final before = _card['birthday'] as String?;
    var birthday = before;
    if (typed != null && typed != birthdayToInput(before)) {
      birthday = typed.isEmpty ? null : birthdayFromInput(typed);
      if (typed.isNotEmpty && birthday == null) {
        setState(() => _birthdayError = 'Date à vérifier : jour/mois/année, par exemple 12/05/1990');
        toast(context, 'Anniversaire à vérifier : jour/mois/année');
        return;
      }
    }
    for (final e in _text.entries) {
      if (e.key != 'birthday') _card[e.key] = e.value.text.trim();
    }
    final changed = birthday != before;
    _card['birthday'] = birthday;
    if (changed) _card['birthdayManual'] = birthday != null;
    await store.saveCard(contactKey, _card);
    if (mounted) setState(() => _editing = false);
    if (changed) await _birthdayToAgenda(added: birthday != null);
  }

  /// L'anniversaire saisi à la main part dans l'agenda Google, répété chaque année.
  Future<void> _birthdayToAgenda({required bool added}) async {
    final ok = await BirthdayAgenda.syncStore(ask: added);
    if (!mounted || !added) return;
    toast(
        context,
        ok
            ? 'Anniversaire ajouté à ton agenda, chaque année'
            : Agenda.isAndroid
                ? 'Anniversaire enregistré. Pour l\'avoir aussi dans ton agenda : Réglages › Autorisations › Agenda'
                : 'Anniversaire enregistré. Il ira dans ton agenda à la prochaine ouverture sur ton téléphone');
  }

  /// E-mails échangés avec ce contact (Gmail relié), sinon l'appli e-mail du téléphone.
  Future<void> _mails(String name, String email) async {
    await store.loadMailConfig();
    if (!mounted) return;
    if (MailService.supported && store.mailConfig != null) {
      openMail(context, withEmail: email, name: name);
    } else {
      openUrl(context, Uri.parse('mailto:$email'));
    }
  }

  Future<void> _addValue(String field) async {
    final c = store.contactByKey(contactKey)!;
    final ctrl = TextEditingController();
    final isPhone = field == 'phones';
    final v = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(isPhone ? 'Ajouter un numéro' : 'Ajouter un e-mail'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          keyboardType: isPhone ? TextInputType.phone : TextInputType.emailAddress,
          decoration: InputDecoration(hintText: isPhone ? '06 12 34 56 78' : 'prenom@exemple.fr'),
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text), child: const Text('Ajouter')),
        ],
      ),
    );
    if (v == null || v.trim().isEmpty || !mounted) return;
    final list = List<Map<String, dynamic>>.from(_card[field] as List? ?? const []);
    final k = ContactsData.cardValueKey(field, v);
    if (list.any((x) => ContactsData.cardValueKey(field, x['v']) == k)) {
      toast(context, 'Déjà dans cette fiche');
      return;
    }
    // un identifiant n'appartient qu'à une seule fiche
    final owner = store.ownerOf(field, v, except: c.key);
    if (owner != null) {
      final move = await confirm(context, 'Déjà utilisé',
          '${v.trim()} est déjà dans la fiche de ${owner.name}. Le déplacer vers ${c.name} ?', ok: 'Déplacer');
      if (!move) return;
      final other = Map<String, dynamic>.from(store.cardOf(owner.key));
      other[field] = store.cardList(owner.key, field).where((x) => ContactsData.cardValueKey(field, x['v']) != k).toList();
      await store.saveCard(owner.key, other);
    }
    if (mounted) setState(() => _card[field] = [...list, {'v': v.trim()}]);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final c = store.contactByKey(contactKey);
        if (c == null) return Scaffold(appBar: AppBar());
        final scheme = Theme.of(context).colorScheme;
        final card = _editing ? _card : store.cardOf(c.key);
        final phones = _editing ? List<Map<String, dynamic>>.from(_card['phones'] as List? ?? const []) : store.cardList(c.key, 'phones');
        final emails = _editing ? List<Map<String, dynamic>>.from(_card['emails'] as List? ?? const []) : store.cardList(c.key, 'emails');
        final roomPhones = store.phonesOf(c).where((p) => !phones.any((x) => ContactsData.cardValueKey('phones', x['v']) == ContactsData.cardValueKey('phones', p)));
        final subtitle = [card['job'], card['company']].whereType<String>().where((x) => x.isNotEmpty).join(' · ');
        return Scaffold(
          backgroundColor: scheme.surfaceContainerLowest,
          appBar: AppBar(
            backgroundColor: scheme.surfaceContainerLowest,
            actions: [
              _editing
                  ? TextButton(onPressed: _finishEdit, child: const Text('OK', style: TextStyle(fontWeight: FontWeight.w700)))
                  : TextButton(onPressed: _startEdit, child: const Text('Modifier')),
            ],
          ),
          body: ListView(padding: const EdgeInsets.only(bottom: 32), children: [
            Center(
              child: GestureDetector(
                onTap: _editing ? () => _chooseAvatar(context, c) : null,
                child: Stack(children: [
                  ContactAvatar(contact: c, radius: 52, showNetworks: false),
                  if (_editing)
                    const Positioned(
                        right: 0, bottom: 0, child: CircleAvatar(radius: 16, child: Icon(Icons.photo_camera_outlined, size: 18))),
                ]),
              ),
            ),
            const SizedBox(height: 10),
            Center(
              child: _editing
                  ? TextButton.icon(
                      onPressed: () => _rename(context, c),
                      icon: const Icon(Icons.edit_outlined, size: 18),
                      label: Text(c.name, style: Theme.of(context).textTheme.headlineSmall))
                  : Text(c.name, style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w600)),
            ),
            if (subtitle.isNotEmpty && !_editing)
              Center(child: Text(subtitle, style: TextStyle(color: scheme.onSurfaceVariant))),
            if (card['birthday'] != null && !_editing)
              Center(
                child: Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text('${isBirthdayToday(card['birthday'] as String?) ? '🎉 Anniversaire aujourd\'hui · ' : '🎂 '}${formatBirthday(card['birthday'] as String?)}'),
                ),
              ),
            const SizedBox(height: 14),
            if (!_editing)
              Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                _Action(icon: Icons.chat_bubble_rounded, label: 'Message', onTap: widget.onMessage ?? () => Navigator.pop(context)),
                _Action(icon: Icons.call_rounded, label: 'Appeler', onTap: () => callContact(context, c)),
                _Action(
                  icon: store.isFavorite(c.key) ? Icons.star_rounded : Icons.star_outline_rounded,
                  color: store.isFavorite(c.key) ? Colors.amber : null,
                  label: 'Favori',
                  onTap: () => store.toggleFavorite(c.key),
                ),
                _Action(
                  icon: store.mutedUntil(c.key) != null ? Icons.notifications_off_rounded : Icons.notifications_rounded,
                  label: store.mutedUntil(c.key) != null ? 'Coupé' : 'Silence',
                  onTap: () async {
                    await muteMenu(context, c);
                    if (mounted) setState(() {});
                  },
                ),
                if (emails.isNotEmpty)
                  _Action(icon: Icons.mail_rounded, label: 'E-mail', onTap: () => _mails(c.name, '${emails.first['v']}')),
                if (!c.rooms.any(store.isGroup))
                  _Action(icon: Icons.ios_share_rounded, label: 'Partager', onTap: () => shareContact(context, c)),
              ]),

            // ---------- Téléphones ----------
            if (phones.isNotEmpty || roomPhones.isNotEmpty || _editing) ...[
              const _Header('Téléphone'),
              _Group(children: [
                for (final (i, p) in phones.indexed)
                  _ValueRow(
                    icon: Icons.call_outlined,
                    value: '${p['v']}',
                    pro: p['pro'] == true,
                    editing: _editing,
                    onTap: () => openUrl(context, Uri.parse(telUri('${p['v']}'))),
                    onPro: !store.proSplit ? null : (v) {
                      phones[i]['pro'] = v;
                      if (_editing) {
                        if (mounted) setState(() => _card['phones'] = phones);
                      } else {
                        store.saveCard(c.key, {...store.cardOf(c.key), 'phones': phones});
                      }
                    },
                    onDelete: () => setState(() => _card['phones'] = [...phones]..removeAt(i)),
                  ),
                if (!_editing)
                  for (final p in roomPhones)
                    _ValueRow(icon: Icons.call_outlined, value: p, editing: false, onTap: () => openUrl(context, Uri.parse(telUri(p)))),
                if (_editing) _AddRow(label: 'Ajouter un numéro', onTap: () => _addValue('phones')),
              ]),
            ],

            // ---------- E-mails ----------
            if (emails.isNotEmpty || _editing) ...[
              const _Header('E-mail'),
              _Group(children: [
                for (final (i, e) in emails.indexed)
                  _ValueRow(
                    icon: Icons.mail_outline,
                    value: '${e['v']}',
                    pro: e['pro'] == true,
                    editing: _editing,
                    onTap: () => writeMail(context, '${e['v']}'),
                    onPro: !store.proSplit ? null : (v) {
                      emails[i]['pro'] = v;
                      if (_editing) {
                        if (mounted) setState(() => _card['emails'] = emails);
                      } else {
                        store.saveCard(c.key, {...store.cardOf(c.key), 'emails': emails});
                      }
                    },
                    onDelete: () => setState(() => _card['emails'] = [...emails]..removeAt(i)),
                  ),
                if (_editing) _AddRow(label: 'Ajouter un e-mail', onTap: () => _addValue('emails')),
              ]),
            ],

            // ---------- Participants (groupes) ----------
            if (c.rooms.any(store.isGroup) && !_editing) ...[
              _Header('Participants (${store.groupMembers(c.rooms.firstWhere(store.isGroup)).length + 1})'),
              _Group(children: [
                for (final u in store.groupMembers(c.rooms.firstWhere(store.isGroup)))
                  _member(context, c.rooms.firstWhere(store.isGroup), u),
                const ListTile(leading: CircleAvatar(radius: 18, child: Icon(Icons.person_rounded, size: 18)), title: Text('Toi')),
                ListTile(
                  leading: const Icon(Icons.edit_outlined),
                  title: const Text('Renommer le groupe'),
                  onTap: () => _rename(context, c),
                ),
              ]),
            ],

            // ---------- Photos, liens et fichiers de la conversation ----------
            if (!_editing && c.rooms.isNotEmpty) ...[
              const SizedBox(height: 18),
              _Group(children: [
                ListTile(
                  leading: Icon(Icons.perm_media_outlined, color: Theme.of(context).colorScheme.primary),
                  title: const Text('Photos, liens et fichiers'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => Navigator.of(context)
                      .push(MaterialPageRoute(builder: (_) => ConversationMediaPage(contactKey: c.key))),
                ),
              ]),
            ],

            // ---------- Identités (réseaux) ----------
            _Header('Messageries (${c.rooms.length})'),
            _Group(children: [
              for (final r in c.rooms) _identity(context, c, r),
              if (!c.rooms.any(store.isGroup)) _AddRow(label: 'Ajouter une identité', onTap: () => addIdentity(context, c)),
            ]),

            // ---------- Infos ----------
            if (_editing) ...[
              const _Header('Infos'),
              _Group(children: [
                _Field(
                  label: 'Anniversaire (jour/mois/année)',
                  hint: '12/05/1990, ou 12/05 sans l\'année',
                  error: _birthdayError,
                  controller: _ctrl('birthday'),
                  keyboard: TextInputType.datetime,
                  formatters: const [BirthdayInputFormatter()],
                ),
                _Field(label: 'Société', controller: _ctrl('company')),
                _Field(label: 'Poste', controller: _ctrl('job')),
                _Field(label: 'Adresse', controller: _ctrl('address')),
                _Field(label: 'Notes', controller: _ctrl('notes'), lines: 3),
              ]),
            ] else if (['address', 'notes'].any((f) => (card[f] as String?)?.isNotEmpty == true)) ...[
              const _Header('Infos'),
              _Group(children: [
                if ((card['address'] as String?)?.isNotEmpty == true)
                  ListTile(
                    leading: const Icon(Icons.place_outlined),
                    title: Text(card['address'] as String),
                    onTap: () => openUrl(context, Uri.parse('https://maps.google.com/?q=${Uri.encodeComponent(card['address'] as String)}')),
                  ),
                if ((card['notes'] as String?)?.isNotEmpty == true)
                  ListTile(leading: const Icon(Icons.notes), title: Text(card['notes'] as String)),
              ]),
            ],

            // ---------- Étiquette ----------
            const _Header('Étiquette'),
            _Group(children: [
              Builder(builder: (context) {
                final tags = {
                  ...store.tagsOf(c.key, rooms: c.rooms),
                  if (c.rooms.any((r) => store.isProRoom(r, contactKey: c.key))) 'pro',
                };
                final t = tags.firstOrNull;
                return ListTile(
                  leading: Icon(t == null ? Icons.label_outline : tagIcon(t), color: t == null ? null : tagColor(t)),
                  title: t == null
                      ? const Text('Aucune')
                      : Wrap(spacing: 6, runSpacing: 4, children: [for (final x in tags) TagBadge(x)]),
                  subtitle: const Text('Pro, Perso, Famille ou la tienne : pour filtrer en un clic'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () async {
                    final v = await pickTags(context, current: tags, title: c.name);
                    if (v != null) await store.setTags(c.key, v);
                  },
                );
              }),
            ]),

            // ---------- Pro / perso ----------
            if (c.rooms.any((r) => store.isProRoom(r, contactKey: c.key)) || data.exceptions.contains(c.key)) ...[
              const _Header('Mode Off travail'),
              _Group(children: [
                SwitchListTile.adaptive(
                  title: const Text('Toujours me prévenir'),
                  subtitle: const Text('Exception : ses messages pro passent même en « Off travail »'),
                  value: data.exceptions.contains(c.key),
                  onChanged: (v) => store.setException(c.key, v),
                ),
              ]),
            ],

            if (DeviceContacts.available && card['deviceId'] == null && !_editing) ...[
              const SizedBox(height: 20),
              _Group(children: [
                ListTile(
                  leading: const Icon(Icons.person_add_alt_1_outlined),
                  title: const Text('Ajouter aux contacts du téléphone'),
                  subtitle: const Text('Il apparaîtra aussi dans Google Contacts'),
                  onTap: () async {
                    final id = await DeviceContacts.create(c.name, {...card, 'phones': [...phones, for (final p in roomPhones) {'v': p}]});
                    if (id != null) {
                      await store.saveCard(c.key, {...store.cardOf(c.key), 'deviceId': id});
                      if (context.mounted) toast(context, '${c.name} ajouté aux contacts');
                    } else if (context.mounted) {
                      toast(context, 'Autorise l\'accès aux contacts pour l\'ajouter');
                    }
                  },
                ),
              ]),
            ],

            const SizedBox(height: 24),
            _Group(children: [
              ListTile(
                title: const Text('Mettre à la corbeille', textAlign: TextAlign.center),
                onTap: () async {
                  final ok = await confirm(context, 'Mettre à la corbeille ?',
                      'La conversation avec ${c.name} sera cachée. Tu pourras la restaurer à tout moment depuis la Corbeille.',
                      ok: 'Mettre à la corbeille');
                  if (!ok) return;
                  await store.moveToTrash(c.key);
                  if (context.mounted) {
                    Navigator.of(context).popUntil((r) => r.isFirst);
                    toast(context, '${c.name} est dans la corbeille');
                  }
                },
              ),
              ListTile(
                title: Text('Bloquer (pubs, indésirable)', textAlign: TextAlign.center, style: TextStyle(color: scheme.error)),
                onTap: () => blockContact(context, c),
              ),
            ]),
          ]),
        );
      },
    );
  }

  ContactsData get data => store.data;

  Widget _identity(BuildContext context, Contact c, RoomInfo r) {
    final net = store.networkOf(r) ?? Network.matrix;
    final pro = store.isProRoom(r, contactKey: c.key);
    final url = profileUrl(r);
    return ListTile(
      leading: CircleAvatar(radius: 16, backgroundColor: net.color, child: Icon(net.icon, color: Colors.white, size: 16)),
      title: Text(store.roomName(r), maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(net.label, style: TextStyle(color: net.color, fontWeight: FontWeight.w600)),
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        if (store.proSplit) _ProChip(pro: pro, onTap: () => store.setRoomPro(r.id, !data.proRooms.contains(r.id))),
        if (url != null && !_editing)
          IconButton(tooltip: 'Voir le profil', icon: const Icon(Icons.open_in_new, size: 20), onPressed: () => openUrl(context, url)),
        // retirer une identité du contact : toujours visible dès qu'il y en a plusieurs
        if (c.rooms.length > 1)
          IconButton(
            tooltip: 'Retirer cette identité',
            icon: Icon(_editing ? Icons.remove_circle : Icons.remove_circle_outline, color: Colors.red),
            onPressed: () async {
              final ok = await confirm(context, 'Retirer cette identité ?',
                  '« ${store.roomName(r)} » (${net.label}) ne fera plus partie de ${c.name} et redeviendra une conversation à part.',
                  ok: 'Retirer');
              if (!ok) return;
              await store.unlinkRoom(r.id);
              if (store.contactByKey(c.key) == null) {
                final other = c.rooms.firstWhere((x) => x.id != r.id);
                widget.onKeyChanged(store.contactKeyOf(other));
              }
              if (context.mounted) toast(context, 'Identité retirée');
            },
          ),
      ]),
    );
  }

  Widget _member(BuildContext context, RoomInfo room, String userId) {
    final other = store.contactOfUser(userId);
    final name = store.senderName(room, userId);
    return ListTile(
      leading: other != null
          ? ContactAvatar(contact: other, radius: 18, showNetworks: false)
          : PlainAvatar(name: name, mxc: room.memberAvatars[userId], radius: 18),
      title: Text(other?.name ?? name),
      trailing: other == null ? null : const Icon(Icons.chevron_right),
      onTap: other == null
          ? null
          : () => Navigator.of(context).push(MaterialPageRoute(
              builder: (_) => ContactPage(contactKey: other.key, onKeyChanged: (_) {}))),
    );
  }

  Future<void> _rename(BuildContext context, Contact c) async {
    final group = c.rooms.any(store.isGroup);
    final ctrl = TextEditingController(text: c.name);
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(group ? 'Renommer le groupe' : 'Renommer'),
        content: TextField(controller: ctrl, autofocus: true, onSubmitted: (v) => Navigator.pop(ctx, v)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text), child: const Text('OK')),
        ],
      ),
    );
    if (name == null) return;
    if (!group) {
      await store.renameContact(c.key, name);
      return;
    }
    final sent = await store.renameGroup(c, name);
    if (context.mounted && name.trim().isNotEmpty) {
      toast(context, sent.isEmpty
          ? 'Groupe renommé dans l\'appli'
          : 'Groupe renommé, aussi sur ${sent.map((n) => n.label).toSet().join(' et ')}');
    }
  }

  Future<void> _chooseAvatar(BuildContext context, Contact c) async {
    final choices = store.avatarChoices(c);
    final current = store.data.avatars[c.key];
    await showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Photo de profil', style: Theme.of(ctx).textTheme.titleMedium),
            const SizedBox(height: 12),
            Wrap(spacing: 14, runSpacing: 14, children: [
              for (final (net, mxc) in choices)
                _AvatarChoice(
                  selected: current == mxc || (current == null && choices.first.$2 == mxc),
                  label: net.label,
                  color: net.color,
                  child: PlainAvatar(name: c.name, mxc: mxc, radius: 32),
                  onTap: () {
                    store.setAvatar(c.key, mxc);
                    Navigator.pop(ctx);
                  },
                ),
              _AvatarChoice(
                selected: current == 'none',
                label: 'Initiales',
                child: PlainAvatar(name: c.name, radius: 32),
                onTap: () {
                  store.setAvatar(c.key, 'none');
                  Navigator.pop(ctx);
                },
              ),
              _AvatarChoice(
                selected: false,
                label: 'Ma photo',
                child: CircleAvatar(radius: 32, child: Icon(Icons.add_photo_alternate_outlined)),
                onTap: () async {
                  Navigator.pop(ctx);
                  final img = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 512, maxHeight: 512);
                  if (img == null) return;
                  final bytes = await img.readAsBytes();
                  await store.uploadCustomAvatar(c.key, bytes, img.mimeType ?? 'image/jpeg');
                },
              ),
            ]),
          ]),
        ),
      ),
    );
  }
}

class _AvatarChoice extends StatelessWidget {
  final bool selected;
  final String label;
  final Color? color;
  final Widget child;
  final VoidCallback onTap;
  const _AvatarChoice({required this.selected, required this.label, required this.child, required this.onTap, this.color});
  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Container(
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: selected ? Theme.of(context).colorScheme.primary : Colors.transparent, width: 3),
          ),
          child: child,
        ),
        const SizedBox(height: 4),
        Text(label, style: TextStyle(fontSize: 12, color: color, fontWeight: FontWeight.w600)),
      ]),
    );
  }
}

class _Action extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final Color? color;
  const _Action({required this.icon, required this.label, required this.onTap, this.color});
  @override
  Widget build(BuildContext context) {
    // jusqu'à 5 actions : elles se partagent la largeur (jamais de débordement sur un petit écran)
    return Flexible(
      child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 110),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Column(children: [
            Icon(icon, color: color ?? Theme.of(context).colorScheme.primary),
            const SizedBox(height: 4),
            Text(label,
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelMedium),
          ]),
        ),
      ),
      ),
    );
  }
}


class _ProChip extends StatelessWidget {
  final bool pro;
  final VoidCallback onTap;
  const _ProChip({required this.pro, required this.onTap});
  @override
  Widget build(BuildContext context) {
    final c = pro ? const Color(0xFF5856D6) : Theme.of(context).colorScheme.outline;
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: pro ? c.withValues(alpha: 0.12) : null,
          border: Border.all(color: c.withValues(alpha: 0.6)),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Text(pro ? 'Pro' : 'Perso', style: TextStyle(fontSize: 12, color: c, fontWeight: FontWeight.w600)),
      ),
    );
  }
}

class _ValueRow extends StatelessWidget {
  final IconData icon;
  final String value;
  final bool pro;
  final bool editing;
  final VoidCallback onTap;
  final ValueChanged<bool>? onPro;
  final VoidCallback? onDelete;
  const _ValueRow(
      {required this.icon,
      required this.value,
      this.pro = false,
      required this.editing,
      required this.onTap,
      this.onPro,
      this.onDelete});
  @override
  Widget build(BuildContext context) {
    return ListTile(
      leading: editing && onDelete != null
          ? IconButton(icon: const Icon(Icons.remove_circle, color: Colors.red), onPressed: onDelete)
          : Icon(icon, color: Theme.of(context).colorScheme.primary),
      title: Text(value),
      onTap: editing ? null : onTap,
      trailing: onPro == null
          ? null
          : _ProChip(pro: pro, onTap: () => onPro!(!pro)),
    );
  }
}

class _AddRow extends StatelessWidget {
  final String label;
  final VoidCallback onTap;
  const _AddRow({required this.label, required this.onTap});
  @override
  Widget build(BuildContext context) => ListTile(
        leading: const Icon(Icons.add_circle, color: Color(0xFF34C759)),
        title: Text(label),
        onTap: onTap,
      );
}

class _Field extends StatelessWidget {
  final String label;
  final TextEditingController controller;
  final TextInputType? keyboard;
  final int lines;
  final String? hint;
  final String? error;
  final List<TextInputFormatter>? formatters;
  const _Field({required this.label, required this.controller, this.keyboard, this.lines = 1, this.hint, this.error, this.formatters});
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
        child: TextField(
          controller: controller,
          keyboardType: keyboard,
          minLines: 1,
          maxLines: lines,
          inputFormatters: formatters,
          decoration: InputDecoration(labelText: label, hintText: hint, errorText: error, errorMaxLines: 2, border: InputBorder.none),
        ),
      );
}

class _Group extends StatelessWidget {
  final List<Widget> children;
  const _Group({required this.children});
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final items = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      if (i > 0) items.add(Divider(height: 1, indent: 56, color: scheme.outlineVariant.withValues(alpha: 0.5)));
      items.add(children[i]);
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Material(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        child: Column(children: items),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  final String title;
  const _Header(this.title);
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(32, 22, 32, 6),
        child: Text(title.toUpperCase(),
            style: TextStyle(fontSize: 12.5, letterSpacing: 0.4, color: Theme.of(context).colorScheme.onSurfaceVariant)),
      );
}
