import 'package:emoji_picker_flutter/emoji_picker_flutter.dart';
import 'package:flutter/material.dart';
import 'floating_note.dart';
import 'package:flutter/services.dart';

import '../../core/app.dart';
import '../common/widgets.dart';
import '../emoji/emoji_panel.dart';
import '../contacts/add_identity.dart';
import '../share/share_in.dart';
import 'conversation.dart';

enum MessageAction { reply, private, edit, forward, star, pin, float, info, resend, copy, select, delete }

/// Appui long sur un message, façon iMessage : réactions rapides en haut, actions en dessous.
Future<void> showMessageActions(
  BuildContext context, {
  required Msg msg,
  required Network network,
  Contact? contact,
  required VoidCallback onReply,
  VoidCallback? onEdit,
  VoidCallback? onResend,
  VoidCallback? onSelect,
}) async {
  final action = await showGeneralDialog<Object>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Fermer',
    barrierColor: Colors.black.withValues(alpha: Theme.of(context).brightness == Brightness.dark ? 0.6 : 0.35),
    transitionDuration: const Duration(milliseconds: 160),
    transitionBuilder: (ctx, a, _, child) => FadeTransition(
      opacity: a,
      child: ScaleTransition(scale: Tween(begin: 0.94, end: 1.0).animate(a), child: child),
    ),
    pageBuilder: (ctx, _, _) => _ActionsSheet(msg: msg, network: network, contact: contact, canSelect: onSelect != null),
  );
  if (!context.mounted || action == null) return;
  if (action is String) {
    await store.toggleReaction(msg, action);
    return;
  }
  switch (action as MessageAction) {
    case MessageAction.reply:
      onReply();
    case MessageAction.edit:
      onEdit?.call();
    case MessageAction.private:
      final d = store.directWith(msg.sender);
      if (d != null) await Navigator.of(context).push(MaterialPageRoute(builder: (_) => ConversationPage(contactKey: d.key)));
    case MessageAction.star:
      final on = !store.isStarred(msg.eventId);
      await store.toggleStar(msg);
      if (context.mounted) toast(context, on ? 'Ajouté aux messages importants ⭐' : 'Retiré des messages importants');
    case MessageAction.info:
      await showReadInfo(context, msg);
    case MessageAction.pin:
      if (contact != null) await store.setPinnedMsg(contact.key, store.isPinnedMsg(contact, msg) ? null : msg);
    case MessageAction.float:
      // mini-fenêtre qui reste par-dessus toute l'appli
      FloatingNote.show(msg);
    case MessageAction.forward:
      await Navigator.of(context).push(MaterialPageRoute(builder: (_) => ShareInPage(forward: msg)));
    case MessageAction.resend:
      onResend?.call();
    case MessageAction.select:
      onSelect?.call();
    case MessageAction.copy:
      await Clipboard.setData(ClipboardData(text: msg.body));
      if (context.mounted) toast(context, 'Copié');
    case MessageAction.delete:
      final ok = await confirm(
        context,
        'Supprimer ce message ?',
        'Il sera supprimé pour toi et pour la personne, si le réseau le permet.',
        ok: 'Supprimer',
        danger: true,
      );
      if (!ok) return;
      final done = await store.deleteMessage(msg);
      if (!done && context.mounted) toast(context, 'Suppression impossible pour l\'instant (connexion ?). Réessaie.');
  }
}

class _ActionsSheet extends StatefulWidget {
  final Msg msg;
  final Network network;
  final Contact? contact;
  final bool canSelect;
  const _ActionsSheet({required this.msg, required this.network, this.contact, this.canSelect = false});
  @override
  State<_ActionsSheet> createState() => _ActionsSheetState();
}

class _ActionsSheetState extends State<_ActionsSheet> {
  bool _more = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final msg = widget.msg;
    final room = store.rooms[msg.roomId];
    final mineReactions = room == null
        ? <String>{}
        : room.reactionsFor(msg.eventId).entries.where((e) => e.value.containsKey(store.myUserId)).map((e) => e.key).toSet();
    final canReact = !msg.eventId.startsWith('local-') && !msg.deleted;
    return SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 380),
          child: Material(
            type: MaterialType.transparency,
            // petit écran ou emojis ouverts : le menu défile au lieu de déborder
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (canReact)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                      decoration: BoxDecoration(
                        color: scheme.brightness == Brightness.dark ? scheme.surfaceContainerHigh : scheme.surface,
                        borderRadius: BorderRadius.circular(30),
                        boxShadow: const [BoxShadow(blurRadius: 16, color: Colors.black26)],
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (final e in quickReactions)
                            InkWell(
                              borderRadius: BorderRadius.circular(22),
                              onTap: () => Navigator.pop(context, e),
                              child: Container(
                                padding: const EdgeInsets.all(6),
                                decoration: mineReactions.contains(e)
                                    ? BoxDecoration(color: widget.network.color.withValues(alpha: 0.25), shape: BoxShape.circle)
                                    : null,
                                child: Text(e, style: const TextStyle(fontSize: 28)),
                              ),
                            ),
                          IconButton(
                            tooltip: 'Plus d\'emojis',
                            icon: const Icon(Icons.add_reaction_outlined),
                            onPressed: () => setState(() => _more = !_more),
                          ),
                        ],
                      ),
                    ),
                  if (_more)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: SizedBox(
                        height: 300,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(16),
                          child: EmojiPicker(
                            onEmojiSelected: (_, emoji) => Navigator.pop(context, emoji.emoji),
                            config: Config(
                              height: 300,
                              locale: const Locale('fr'),
                              emojiViewConfig: EmojiViewConfig(
                                columns: 8,
                                emojiSizeMax: 28,
                                backgroundColor: scheme.brightness == Brightness.dark ? scheme.surfaceContainerHigh : scheme.surface,
                              ),
                              categoryViewConfig: CategoryViewConfig(
                                backgroundColor: scheme.brightness == Brightness.dark ? scheme.surfaceContainerHigh : scheme.surface,
                                indicatorColor: widget.network.color,
                                iconColorSelected: widget.network.color,
                              ),
                              bottomActionBarConfig: const BottomActionBarConfig(enabled: false),
                            ),
                          ),
                        ),
                      ),
                    ),
                  const SizedBox(height: 10),
                  // Material (et pas une simple boîte colorée) : l'effet du toucher se voit sur chaque action
                  Material(
                    color: scheme.brightness == Brightness.dark ? scheme.surfaceContainerHigh : scheme.surface,
                    borderRadius: BorderRadius.circular(16),
                    elevation: 8,
                    shadowColor: Colors.black54,
                    clipBehavior: Clip.antiAlias,
                    child: SizedBox(
                    width: 260,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (canReact) _item(context, Icons.reply_rounded, 'Répondre', MessageAction.reply),
                        if (widget.contact != null &&
                            !msg.mine &&
                            store.isGroup(store.rooms[msg.roomId] ?? widget.contact!.rooms.first) &&
                            store.directWith(msg.sender) != null)
                          _item(context, Icons.person_outline_rounded, 'Répondre en privé', MessageAction.private),
                        if (store.canEdit(msg)) _item(context, Icons.edit_outlined, 'Modifier', MessageAction.edit),
                        if (!msg.deleted && !msg.pending)
                          _item(
                            context,
                            store.isStarred(msg.eventId) ? Icons.star_rounded : Icons.star_outline_rounded,
                            store.isStarred(msg.eventId) ? 'Retirer des importants' : 'Important',
                            MessageAction.star,
                          ),
                        if (widget.contact != null && !msg.deleted && !msg.pending)
                          _item(
                            context,
                            Icons.push_pin_outlined,
                            store.isPinnedMsg(widget.contact!, msg) ? 'Désépingler' : 'Épingler en haut',
                            MessageAction.pin,
                          ),
                        if (!msg.deleted && !msg.pending && canFloat(msg))
                          _item(context, Icons.picture_in_picture_alt_rounded, 'Garder en mini-fenêtre', MessageAction.float),
                        if (!msg.deleted && !msg.pending && msg.msgtype != 'm.notice')
                          _item(context, Icons.shortcut_rounded, 'Transférer', MessageAction.forward),
                        if (msg.mine && !msg.pending && !msg.deleted)
                          _item(context, Icons.done_all_rounded, 'Lu par…', MessageAction.info),
                        if (!msg.deleted && !msg.pending) _item(context, Icons.forward_outlined, 'Renvoyer via…', MessageAction.resend),
                        if (msg.msgtype == 'm.text' && !msg.deleted) _item(context, Icons.copy_rounded, 'Copier', MessageAction.copy),
                        if (widget.canSelect && !msg.pending)
                          _item(context, Icons.checklist_rounded, 'Sélectionner plusieurs', MessageAction.select),
                        if (msg.mine && canReact)
                          _item(context, Icons.delete_outline, 'Supprimer', MessageAction.delete, color: scheme.error),
                        ListTile(
                          dense: true,
                          leading: Icon(widget.network.icon, color: widget.network.color),
                          title: Text(
                            'Via ${widget.network.label} · ${formatDay(msg.ts)} ${formatTime(msg.ts)}',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ),
                      ],
                    ),
                  ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _item(BuildContext context, IconData icon, String label, MessageAction a, {Color? color}) {
    return ListTile(
      leading: Icon(icon, color: color),
      title: Text(label, style: TextStyle(color: color)),
      onTap: () => Navigator.pop(context, a),
    );
  }
}

/// « Renvoyer via… » : les réseaux de la personne d'abord (ses identités), ou en ajouter une.
Future<void> resendVia(BuildContext context, Contact c, Msg msg, {required String Function(RoomInfo) roomLabel}) async {
  final others = c.rooms.where((r) => r.id != msg.roomId).toList();
  final same = store.rooms[msg.roomId];
  final picked = await showModalBottomSheet<Object>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Padding(
            padding: EdgeInsets.only(bottom: 8),
            child: Text('Renvoyer via…', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
          ),
          for (final r in others)
            ListTile(
              leading: CircleAvatar(
                backgroundColor: (store.networkOf(r) ?? Network.matrix).color,
                child: Icon((store.networkOf(r) ?? Network.matrix).icon, color: Colors.white),
              ),
              title: Text(roomLabel(r)),
              onTap: () => Navigator.pop(ctx, r),
            ),
          if (msg.failed && same != null)
            ListTile(
              leading: const CircleAvatar(child: Icon(Icons.refresh)),
              title: Text('Réessayer par ${(store.networkOf(same) ?? Network.matrix).label}'),
              onTap: () => Navigator.pop(ctx, same),
            ),
          if (!c.rooms.any(store.isGroup))
            ListTile(
              leading: const CircleAvatar(child: Icon(Icons.person_add_alt_1_outlined)),
              title: const Text('Un autre réseau ou numéro…'),
              subtitle: const Text('Ajoute une identité à la fiche, puis renvoie'),
              onTap: () => Navigator.pop(ctx, 'add'),
            ),
        ],
      ),
    ),
  );
  if (!context.mounted || picked == null) return;
  if (picked == 'add') {
    final before = c.rooms.map((r) => r.id).toSet();
    await addIdentity(context, c);
    final fresh = store.contactByKey(c.key) ?? c;
    final added = fresh.rooms.where((r) => !before.contains(r.id)).firstOrNull;
    if (added == null || !context.mounted) return;
    await _resendTo(context, msg, added);
    return;
  }
  await _resendTo(context, msg, picked as RoomInfo);
}

Future<void> _resendTo(BuildContext context, Msg msg, RoomInfo r) async {
  final net = (store.networkOf(r) ?? Network.matrix).label;
  if (msg.failed) {
    await store.retry(msg, via: r);
  } else {
    await store.resend(msg, r);
  }
  if (context.mounted) toast(context, 'Renvoyé via $net');
}

/// « Lu par… » : qui a lu mon message et à quelle heure ; dans un groupe, aussi qui ne l'a pas encore lu.
Future<void> showReadInfo(BuildContext context, Msg msg) {
  final room = store.rooms[msg.roomId];
  final group = room != null && store.isGroup(room);
  final readers = store.readersOf(msg);
  final oneToOne = !group && room != null && room.othersReadMsgTs >= msg.ts;
  final waiting = group ? store.notReadYet(msg) : const <String>[];
  final muted = Theme.of(context).colorScheme.onSurfaceVariant;
  String when(int ts) => '${formatDay(ts)} ${formatTime(ts)}';
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (ctx) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.7),
        child: ListView(shrinkWrap: true, children: [
          ListTile(
            leading: const Icon(Icons.done_rounded),
            title: const Text('Envoyé'),
            trailing: Text(when(msg.ts), style: TextStyle(color: muted)),
          ),
          if (!group)
            ListTile(
              leading: Icon(Icons.done_all_rounded, color: oneToOne ? Theme.of(ctx).colorScheme.primary : muted),
              title: Text(oneToOne ? 'Lu' : 'Pas encore lu'),
              trailing: oneToOne && room.othersReadAt > 0 ? Text(when(room.othersReadAt), style: TextStyle(color: muted)) : null,
            ),
          if (group) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
              child: Text('LU PAR (${readers.length})', style: TextStyle(fontSize: 12, color: muted, letterSpacing: 0.5)),
            ),
            for (final (name, at) in readers)
              ListTile(
                dense: true,
                leading: Icon(Icons.done_all_rounded, color: Theme.of(ctx).colorScheme.primary),
                title: Text(name),
                trailing: Text(when(at), style: TextStyle(color: muted)),
              ),
            if (waiting.isNotEmpty) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
                child: Text('PAS ENCORE LU (${waiting.length})', style: TextStyle(fontSize: 12, color: muted, letterSpacing: 0.5)),
              ),
              for (final name in waiting) ListTile(dense: true, leading: const Icon(Icons.schedule_rounded), title: Text(name)),
            ],
          ],
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
            child: Text('Selon ce que le réseau transmet : les SMS et les personnes qui ont désactivé les confirmations de lecture ne le disent pas.',
                style: TextStyle(fontSize: 12, color: muted)),
          ),
        ]),
      ),
    ),
  );
}
