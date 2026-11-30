import 'package:flutter/material.dart';

import 'main.dart' show store, IdentityRow;
import 'store.dart';
import 'widgets.dart';

class ConversationPage extends StatefulWidget {
  final String contactKey;
  const ConversationPage({super.key, required this.contactKey});
  @override
  State<ConversationPage> createState() => _ConversationPageState();
}

class _ConversationPageState extends State<ConversationPage> {
  late String _key = widget.contactKey;
  @override
  Widget build(BuildContext context) => ConversationView(
        key: ValueKey(_key),
        contactKey: _key,
        onKeyChanged: (k) => setState(() => _key = k),
        standalone: true,
      );
}

/// Une conversation qui fusionne tous les salons (réseaux) d'une même personne.
class ConversationView extends StatefulWidget {
  final String contactKey;
  final ValueChanged<String> onKeyChanged;
  final bool standalone;
  const ConversationView(
      {super.key, required this.contactKey, required this.onKeyChanged, this.standalone = false});
  @override
  State<ConversationView> createState() => _ConversationViewState();
}

class _ConversationViewState extends State<ConversationView> {
  final _text = TextEditingController();
  final _scroll = ScrollController();
  String? _sendRoomId;
  bool _loadingMore = false;
  int _lastCount = 0;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      if (_scroll.position.pixels > _scroll.position.maxScrollExtent - 300) _loadMore();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final c = store.contactByKey(widget.contactKey);
      if (c != null && store.mergedTimeline(c).length < 25) _loadMore();
    });
  }

  @override
  void dispose() {
    _text.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _loadMore() async {
    if (_loadingMore) return;
    final c = store.contactByKey(widget.contactKey);
    if (c == null || !c.rooms.any((r) => r.hasMoreHistory)) return;
    setState(() => _loadingMore = true);
    await store.loadHistory(c);
    if (mounted) setState(() => _loadingMore = false);
  }

  RoomInfo _defaultSendRoom(Contact c, List<Msg> timeline) {
    // Par défaut : le réseau sur lequel la personne a écrit en dernier.
    for (final m in timeline.reversed) {
      if (!m.mine) {
        final r = store.rooms[m.roomId];
        if (r != null && c.rooms.contains(r)) return r;
      }
    }
    return c.rooms.first;
  }

  void _send(RoomInfo room) {
    final t = _text.text.trim();
    if (t.isEmpty) return;
    _text.clear();
    store.send(room, t);
  }

  String _roomLabel(Contact c, RoomInfo r) {
    final net = store.networkOf(r) ?? Network.matrix;
    final sameNet = c.rooms.where((x) => store.networkOf(x) == net).length;
    return sameNet > 1 ? '${net.label} · ${store.roomName(r)}' : net.label;
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final c = store.contactByKey(widget.contactKey);
        if (c == null) {
          return Scaffold(appBar: AppBar(), body: const Center(child: Text('Conversation introuvable')));
        }
        final timeline = store.mergedTimeline(c);
        if (timeline.length != _lastCount) {
          _lastCount = timeline.length;
          WidgetsBinding.instance.addPostFrameCallback((_) => store.markRead(c));
        }
        final sendRoom = c.rooms.where((r) => r.id == _sendRoomId).firstOrNull ?? _defaultSendRoom(c, timeline);
        final sendNet = store.networkOf(sendRoom) ?? Network.matrix;
        final networks = c.rooms.map(store.networkOf).whereType<Network>().toSet();

        return Scaffold(
          appBar: AppBar(
            automaticallyImplyLeading: widget.standalone,
            titleSpacing: widget.standalone ? 0 : 16,
            title: Row(children: [
              ContactAvatar(name: c.name, networks: networks, radius: 18),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(c.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                  Text(c.rooms.map((r) => _roomLabel(c, r)).join(' · '),
                      style: Theme.of(context).textTheme.bodySmall, maxLines: 1, overflow: TextOverflow.ellipsis),
                ]),
              ),
            ]),
            actions: [
              PopupMenuButton<String>(
                onSelected: (v) => _menu(v, c),
                itemBuilder: (_) => [
                  const PopupMenuItem(value: 'identities', child: Text('Identités du contact')),
                  const PopupMenuItem(value: 'link', child: Text('Ajouter une identité')),
                  const PopupMenuItem(value: 'rename', child: Text('Renommer')),
                ],
              ),
            ],
          ),
          body: Column(children: [
            Expanded(
              child: ListView.builder(
                controller: _scroll,
                reverse: true,
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                itemCount: timeline.length + 1,
                itemBuilder: (context, i) {
                  if (i == timeline.length) {
                    return Padding(
                      padding: const EdgeInsets.all(12),
                      child: Center(
                          child: _loadingMore
                              ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                              : c.rooms.any((r) => r.hasMoreHistory)
                                  ? TextButton(onPressed: _loadMore, child: const Text('Messages plus anciens'))
                                  : const SizedBox.shrink()),
                    );
                  }
                  final idx = timeline.length - 1 - i;
                  final m = timeline[idx];
                  final prev = idx > 0 ? timeline[idx - 1] : null;
                  final newDay = prev == null || formatDay(prev.ts) != formatDay(m.ts);
                  final room = store.rooms[m.roomId];
                  return Column(children: [
                    if (newDay)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        child: Text(formatDay(m.ts), style: Theme.of(context).textTheme.labelSmall),
                      ),
                    MessageBubble(
                      msg: m,
                      network: room == null ? Network.matrix : (store.networkOf(room) ?? Network.matrix),
                      senderName: room != null && store.isGroup(room) && !m.mine ? store.senderName(room, m.sender) : null,
                      showNetworkChange: prev == null || prev.roomId != m.roomId || newDay,
                    ),
                  ]);
                },
              ),
            ),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  if (c.rooms.length > 1)
                    SizedBox(
                      height: 40,
                      child: ListView(scrollDirection: Axis.horizontal, children: [
                        for (final r in c.rooms)
                          Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: _NetworkChoice(
                              label: _roomLabel(c, r),
                              network: store.networkOf(r) ?? Network.matrix,
                              selected: r.id == sendRoom.id,
                              onTap: () => setState(() => _sendRoomId = r.id),
                            ),
                          ),
                      ]),
                    ),
                  const SizedBox(height: 4),
                  Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                    Expanded(
                      child: TextField(
                        controller: _text,
                        minLines: 1,
                        maxLines: 5,
                        textCapitalization: TextCapitalization.sentences,
                        decoration: InputDecoration(
                          hintText: 'Message ${sendNet.label}',
                          isDense: true,
                          contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                          border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(24), borderSide: BorderSide(color: sendNet.color)),
                          enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(24),
                              borderSide: BorderSide(color: sendNet.color.withValues(alpha: 0.6))),
                          focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(24),
                              borderSide: BorderSide(color: sendNet.color, width: 2)),
                        ),
                        onSubmitted: (_) => _send(sendRoom),
                      ),
                    ),
                    const SizedBox(width: 6),
                    IconButton.filled(
                      style: IconButton.styleFrom(backgroundColor: sendNet.color, foregroundColor: Colors.white),
                      onPressed: () => _send(sendRoom),
                      icon: const Icon(Icons.send_rounded),
                      tooltip: 'Envoyer par ${sendNet.label}',
                    ),
                  ]),
                ]),
              ),
            ),
          ]),
        );
      },
    );
  }

  Future<void> _menu(String v, Contact c) async {
    switch (v) {
      case 'link':
        final room = await showDialog<RoomInfo>(context: context, builder: (_) => _PickRoomDialog(exclude: c));
        if (room != null) {
          await store.linkRoom(c.key, room.id);
        }
      case 'identities':
        final room = await showDialog<RoomInfo>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text('Identités de ${c.name}'),
            content: SizedBox(
              width: 380,
              child: ListView(shrinkWrap: true, children: [
                for (final r in c.rooms)
                  IdentityRow(
                    room: r,
                    trailing: c.rooms.length > 1
                        ? TextButton(onPressed: () => Navigator.pop(ctx, r), child: const Text('Séparer'))
                        : null,
                  ),
              ]),
            ),
            actions: [
              TextButton(
                onPressed: () {
                  Navigator.pop(ctx);
                  _menu('link', c);
                },
                child: const Text('Ajouter une identité'),
              ),
              FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('Fermer')),
            ],
          ),
        );
        if (room != null) {
          await store.unlinkRoom(room.id);
          if (store.contactByKey(c.key) == null) {
            final other = c.rooms.firstWhere((r) => r.id != room.id);
            widget.onKeyChanged(store.contactKeyOf(other));
          }
        }
      case 'rename':
        final ctrl = TextEditingController(text: c.name);
        final name = await showDialog<String>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Renommer'),
            content: TextField(controller: ctrl, autofocus: true),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annuler')),
              FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text), child: const Text('OK')),
            ],
          ),
        );
        if (name != null) await store.renameContact(c.key, name);
    }
  }
}

class _NetworkChoice extends StatelessWidget {
  final String label;
  final Network network;
  final bool selected;
  final VoidCallback onTap;
  const _NetworkChoice({required this.label, required this.network, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(20),
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? network.color : Colors.transparent,
          border: Border.all(color: network.color, width: 1.5),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(network.icon, size: 16, color: selected ? Colors.white : network.color),
          const SizedBox(width: 6),
          Text(label,
              style: TextStyle(color: selected ? Colors.white : network.color, fontWeight: FontWeight.w600)),
        ]),
      ),
    );
  }
}

class MessageBubble extends StatelessWidget {
  final Msg msg;
  final Network network;
  final String? senderName;
  final bool showNetworkChange;
  const MessageBubble(
      {super.key, required this.msg, required this.network, this.senderName, this.showNetworkChange = false});

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final mine = msg.mine;
    final bg = mine ? network.color : network.color.withValues(alpha: dark ? 0.25 : 0.13);
    final fg = mine ? Colors.white : Theme.of(context).colorScheme.onSurface;
    final imageUrl = msg.mxc == null ? null : store.api?.mediaUrl(msg.mxc, thumbSize: 400);

    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Column(
        crossAxisAlignment: mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          if (showNetworkChange)
            Padding(
              padding: const EdgeInsets.only(top: 6, bottom: 2, left: 8, right: 8),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(network.icon, size: 12, color: network.color),
                const SizedBox(width: 4),
                Text(network.label,
                    style: TextStyle(fontSize: 11, color: network.color, fontWeight: FontWeight.w600)),
              ]),
            ),
          Container(
            constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.75 > 520 ? 520 : MediaQuery.of(context).size.width * 0.75),
            margin: const EdgeInsets.symmetric(vertical: 2),
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.only(
                topLeft: const Radius.circular(18),
                topRight: const Radius.circular(18),
                bottomLeft: Radius.circular(mine ? 18 : 4),
                bottomRight: Radius.circular(mine ? 4 : 18),
              ),
              border: mine ? null : Border(left: BorderSide(color: network.color, width: 3)),
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              if (senderName != null)
                Text(senderName!, style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: network.color)),
              if (imageUrl != null && !msg.deleted)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: Image.network(imageUrl,
                        headers: store.api!.authHeaders,
                        width: 240,
                        fit: BoxFit.cover,
                        errorBuilder: (_, __, ___) => Text(msg.body, style: TextStyle(color: fg))),
                  ),
                )
              else
                SelectableText(msg.body,
                    style: TextStyle(
                        color: fg,
                        fontSize: 15,
                        fontStyle: msg.deleted || msg.msgtype == 'm.notice' ? FontStyle.italic : null)),
              const SizedBox(height: 2),
              Row(mainAxisSize: MainAxisSize.min, children: [
                if (msg.edited) Text('modifié · ', style: TextStyle(fontSize: 10, color: fg.withValues(alpha: 0.7))),
                Text(formatTime(msg.ts), style: TextStyle(fontSize: 10, color: fg.withValues(alpha: 0.7))),
                if (mine) ...[
                  const SizedBox(width: 4),
                  if (msg.failed)
                    GestureDetector(
                      onTap: () => store.retry(msg),
                      child: const Row(mainAxisSize: MainAxisSize.min, children: [
                        Icon(Icons.error_outline, size: 14, color: Colors.white),
                        Text(' Non envoyé, toucher pour réessayer',
                            style: TextStyle(fontSize: 10, color: Colors.white)),
                      ]),
                    )
                  else
                    Icon(msg.pending ? Icons.schedule : Icons.done, size: 13, color: fg.withValues(alpha: 0.8)),
                ],
              ]),
            ]),
          ),
        ],
      ),
    );
  }
}

class _PickRoomDialog extends StatefulWidget {
  final Contact exclude;
  const _PickRoomDialog({required this.exclude});
  @override
  State<_PickRoomDialog> createState() => _PickRoomDialogState();
}

class _PickRoomDialogState extends State<_PickRoomDialog> {
  String _q = '';
  @override
  Widget build(BuildContext context) {
    final rooms = store.rooms.values
        .where((r) => store.networkOf(r) != null && !widget.exclude.rooms.contains(r))
        .where((r) => _q.isEmpty || store.roomName(r).toLowerCase().contains(_q.toLowerCase()))
        .toList()
      ..sort((a, b) => b.lastTs.compareTo(a.lastTs));
    return AlertDialog(
      title: Text('Ajouter à « ${widget.exclude.name} »'),
      content: SizedBox(
        width: 400,
        height: 460,
        child: Column(children: [
          TextField(
            autofocus: true,
            decoration: const InputDecoration(hintText: 'Rechercher une conversation', prefixIcon: Icon(Icons.search)),
            onChanged: (v) => setState(() => _q = v),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: ListView.builder(
              itemCount: rooms.length,
              itemBuilder: (context, i) {
                final r = rooms[i];
                final net = store.networkOf(r)!;
                return ListTile(
                  leading: CircleAvatar(backgroundColor: net.color, child: Icon(net.icon, color: Colors.white, size: 18)),
                  title: Text(store.roomName(r)),
                  subtitle: Text(net.label),
                  onTap: () => Navigator.pop(context, r),
                );
              },
            ),
          ),
        ]),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Annuler'))],
    );
  }
}
