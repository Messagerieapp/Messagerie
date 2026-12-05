import 'dart:async';
import 'dart:math' as math;

import 'sender_colors.dart';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/app.dart';
import '../common/widgets.dart';
import '../contacts/contact_page.dart';
import '../contacts/reach.dart';
import '../desktop/desktop.dart';
import 'composer.dart';
import 'message_actions.dart';
import 'message_bubble.dart';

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

/// Une conversation qui fusionne toutes les identités (réseaux) d'une même personne.
class ConversationView extends StatefulWidget {
  final String contactKey;
  final ValueChanged<String> onKeyChanged;
  final bool standalone;
  const ConversationView({super.key, required this.contactKey, required this.onKeyChanged, this.standalone = false});

  /// Conversation à l'écran (rouverte telle quelle après une mise à jour automatique).
  static String? openKey;
  @override
  State<ConversationView> createState() => _ConversationViewState();
}

class _ConversationViewState extends State<ConversationView> with WidgetsBindingObserver {
  final _scroll = ScrollController();
  final _composerKey = GlobalKey<ComposerState>();
  String? _sendRoomId;
  Msg? _replyTo;
  bool _loadingMore = false;
  /// clés des bulles affichées (pour remonter jusqu'à un message cité) et message en surbrillance
  final Map<String, GlobalKey> _keys = {};
  String? _highlight;
  Timer? _highlightTimer;
  int _lastCount = 0;
  Set<String> _visible = {};
  // recherche dans la conversation
  bool _searching = false;
  final _searchCtl = TextEditingController();
  List<Msg> _hits = [];
  int _hit = 0;
  bool _searchBusy = false;
  Timer? _searchDebounce;

  @override
  void initState() {
    super.initState();
    ConversationView.openKey = widget.contactKey;
    WidgetsBinding.instance.addObserver(this);
    _scroll.addListener(() {
      if (_scroll.position.pixels > _scroll.position.maxScrollExtent - 300) _loadMore();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // « Me le rappeler » : la conversation est rouverte, le rappel arrivé à l'heure a fait son travail
      if (store.reminderDue(widget.contactKey)) unawaited(store.setReminder(widget.contactKey, null));
      final c = store.contactByKey(widget.contactKey);
      if (c != null && store.mergedTimeline(c).length < 25) _loadMore();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // retour dans l'appli sur cette conversation : ce qui est arrivé entre-temps est lu maintenant
    if (state == AppLifecycleState.resumed) _markReadIfShown();
  }

  /// Marque lu seulement si l'appli est vraiment à l'écran : appli réduite (PC) ou en arrière-plan,
  /// les messages qui arrivent restent non lus et leur notification reste affichée.
  void _markReadIfShown() {
    if (!mounted) return;
    final st = WidgetsBinding.instance.lifecycleState;
    if (st == AppLifecycleState.hidden || st == AppLifecycleState.paused || st == AppLifecycleState.detached) return;
    if (Desktop.inTray) return; // PC : fenêtre rangée près de l'horloge
    final c = store.contactByKey(widget.contactKey);
    if (c != null) store.markRead(c);
  }

  @override
  void dispose() {
    if (ConversationView.openKey == widget.contactKey) ConversationView.openKey = null;
    WidgetsBinding.instance.removeObserver(this);
    store.visibleRooms.removeAll(_visible);
    _highlightTimer?.cancel();
    _searchDebounce?.cancel();
    _searchCtl.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// Toucher l'aperçu d'un message cité : la conversation remonte jusqu'à lui (en chargeant
  /// l'historique si besoin) et il s'allume un instant.
  Future<void> _jumpTo(String eventId, {String notFound = 'Message d\'origine introuvable'}) async {
    for (var step = 0; step < 120 && mounted; step++) {
      final c = store.contactByKey(widget.contactKey);
      if (c == null) return;
      final timeline = store.mergedTimeline(c);
      var idx = timeline.indexWhere((m) => m.eventId == eventId);
      if (idx < 0) {
        if (!c.rooms.any((r) => r.hasMoreHistory)) break;
        await store.loadHistory(c);
        await WidgetsBinding.instance.endOfFrame;
        continue;
      }
      // une photo dans une pile s'affiche avec la plus récente de la pile
      while (idx + 1 < timeline.length && _samePile(timeline[idx], timeline[idx + 1])) {
        idx++;
      }
      final id = timeline[idx].eventId;
      final ctx = _keys[id]?.currentContext;
      if (ctx != null && ctx.mounted) {
        await Scrollable.ensureVisible(ctx, alignment: 0.4, duration: const Duration(milliseconds: 350), curve: Curves.easeInOut);
        if (!mounted) return;
        setState(() => _highlight = id);
        _highlightTimer?.cancel();
        _highlightTimer = Timer(const Duration(milliseconds: 1800), () {
          if (mounted) setState(() => _highlight = null);
        });
        return;
      }
      // pas encore affiché : on remonte d'un écran (liste à l'envers : plus ancien = plus loin)
      final pos = _scroll.position;
      if (pos.pixels >= pos.maxScrollExtent - 1) {
        if (!c.rooms.any((r) => r.hasMoreHistory)) break;
        await store.loadHistory(c);
      } else {
        _scroll.jumpTo(math.min(pos.pixels + pos.viewportDimension * 0.85, pos.maxScrollExtent));
      }
      await WidgetsBinding.instance.endOfFrame;
    }
    if (mounted) toast(context, notFound);
  }

  /// Recherche dans cette conversation (tous ses réseaux), du plus récent au plus ancien.
  void _onSearch(String q) {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 350), () async {
      final c = store.contactByKey(widget.contactKey);
      if (c == null || !mounted) return;
      if (q.trim().isEmpty) {
        setState(() => _hits = []);
        return;
      }
      setState(() => _searchBusy = true);
      final hits = await store.searchIn(c, q);
      if (!mounted || _searchCtl.text != q) return;
      setState(() {
        _hits = hits;
        _hit = 0;
        _searchBusy = false;
      });
      if (hits.isNotEmpty) _jumpTo(hits.first.eventId, notFound: 'Message trop ancien pour l\'afficher ici');
    });
  }

  void _goHit(int d) {
    if (_hits.isEmpty) return;
    setState(() => _hit = (_hit + d).clamp(0, _hits.length - 1));
    _jumpTo(_hits[_hit].eventId, notFound: 'Message trop ancien pour l\'afficher ici');
  }

  PreferredSizeWidget _searchBar() {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return AppBar(
      leading: IconButton(
        tooltip: 'Fermer la recherche',
        icon: const Icon(Icons.close),
        onPressed: () => setState(() {
          _searching = false;
          _searchCtl.clear();
          _hits = [];
        }),
      ),
      titleSpacing: 0,
      title: TextField(
        controller: _searchCtl,
        autofocus: true,
        textInputAction: TextInputAction.search,
        onChanged: _onSearch,
        onSubmitted: (_) => _goHit(1),
        decoration: const InputDecoration(hintText: 'Rechercher dans la conversation', border: InputBorder.none),
      ),
      actions: [
        if (_searchBusy)
          const Padding(padding: EdgeInsets.all(12), child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)))
        else if (_searchCtl.text.trim().isNotEmpty)
          Center(child: Text(_hits.isEmpty ? 'Aucun' : '${_hit + 1}/${_hits.length}', style: TextStyle(color: muted))),
        IconButton(
          tooltip: 'Plus ancien',
          icon: const Icon(Icons.keyboard_arrow_up_rounded),
          onPressed: _hit + 1 < _hits.length ? () => _goHit(1) : null,
        ),
        IconButton(
          tooltip: 'Plus récent',
          icon: const Icon(Icons.keyboard_arrow_down_rounded),
          onPressed: _hit > 0 ? () => _goHit(-1) : null,
        ),
      ],
    );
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

  String _roomLabel(Contact c, RoomInfo r) {
    final net = store.networkOf(r) ?? Network.matrix;
    final sameNet = c.rooms.where((x) => store.networkOf(x) == net).length;
    return sameNet > 1 ? '${net.label} · ${store.roomName(r)}' : net.label;
  }

  void _reply(Msg m) {
    if (mounted) setState(() {
      _replyTo = m;
      _sendRoomId = m.roomId; // la réponse part sur le même réseau
    });
    _composerKey.currentState?.focus.requestFocus();
  }

  /// Résumé d'un groupe : les derniers messages partent, en un toucher, dans l'appli Claude.
  bool _dragging = false;

  static const _mimes = {
    'jpg': 'image/jpeg', 'jpeg': 'image/jpeg', 'png': 'image/png', 'gif': 'image/gif', 'webp': 'image/webp',
    'heic': 'image/heic', 'bmp': 'image/bmp', 'pdf': 'application/pdf', 'mp4': 'video/mp4', 'mov': 'video/quicktime',
    'mp3': 'audio/mpeg', 'm4a': 'audio/mp4', 'ogg': 'audio/ogg', 'txt': 'text/plain', 'zip': 'application/zip',
    'doc': 'application/msword', 'docx': 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
    'xls': 'application/vnd.ms-excel', 'xlsx': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    'pptx': 'application/vnd.openxmlformats-officedocument.presentationml.presentation', 'csv': 'text/csv',
  };

  Future<void> _sendDropped(List<DropItem> files, RoomInfo room) async {
    final replyTo = _replyTo?.eventId;
    if (_replyTo != null) setState(() => _replyTo = null);
    for (final f in files) {
      try {
        if (f is DropItemDirectory) continue;
        final name = f.name;
        final bytes = await f.readAsBytes();
        if (bytes.isEmpty) continue;
        final ext = name.contains('.') ? name.split('.').last.toLowerCase() : '';
        final String mime = _mimes[ext] ?? f.mimeType ?? 'application/octet-stream';
        if (mime.startsWith('image/') && mime != 'image/heic') {
          await store.sendImage(room, bytes, mime, name, replyTo: replyTo);
        } else {
          await store.sendFile(room, bytes, mime, name, replyTo: replyTo);
        }
      } catch (_) {
        if (mounted) toast(context, 'Impossible d\'envoyer ce fichier (un dossier ?)');
      }
    }
  }

  Future<void> _summarize(Contact c) async {
    String hm(int ts) {
      final d = DateTime.fromMillisecondsSinceEpoch(ts);
      return '${d.day}/${d.month} ${d.hour}h${d.minute.toString().padLeft(2, '0')}';
    }

    final msgs = store.mergedTimeline(c).where((m) => !m.deleted && m.body.trim().isNotEmpty).toList();
    final last = msgs.length > 150 ? msgs.sublist(msgs.length - 150) : msgs;
    if (last.isEmpty) {
      toast(context, 'Rien à résumer pour l\'instant');
      return;
    }
    final lines = [
      for (final m in last)
        '${hm(m.ts)} ${m.mine ? 'Moi' : store.senderName(store.rooms[m.roomId] ?? c.rooms.first, m.sender)} : ${m.isAudio ? '(message vocal)' : m.body.replaceAll('\n', ' ')}'
    ];
    final text = 'Résume cette conversation de groupe « ${c.name} » en quelques points simples : '
        'ce qui a été dit d\'important, les décisions, et les questions qui attendent une réponse (surtout pour moi).\n\n'
        '${lines.join('\n')}';
    try {
      await const MethodChannel('fr.louis.messagerie/snap').invokeMethod('shareToClaude', {'text': text});
    } catch (_) {
      await Clipboard.setData(ClipboardData(text: text));
      if (mounted) toast(context, 'Conversation copiée : colle-la dans Claude pour la résumer');
    }
  }

  void _openContact(Contact c) {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => ContactPage(contactKey: c.key, onKeyChanged: widget.onKeyChanged),
    ));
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
        // pas de notification pour la conversation ouverte
        store.visibleRooms.removeAll(_visible);
        _visible = c.rooms.map((r) => r.id).toSet();
        store.visibleRooms.addAll(_visible);

        final timeline = store.mergedTimeline(c);
        // « Envoyé » / « Lu » sous mon dernier message, s'il est le dernier de la conversation
        Msg? lastMine;
        String? lastStatus;
        if (timeline.isNotEmpty && timeline.last.mine && !timeline.last.pending && !timeline.last.failed) {
          lastMine = timeline.last;
          final r = store.rooms[lastMine.roomId];
          if (r != null && r.othersReadMsgTs >= lastMine.ts) {
            lastStatus = 'Lu${r.othersReadAt > 0 ? ' · ${formatTime(r.othersReadAt)}' : ''}';
          } else {
            lastStatus = 'Envoyé';
          }
        }
        // nouveau message, ou conversation encore non lue sur le serveur (accusé refusé, autre appareil)
        if (timeline.length != _lastCount || c.rooms.any((r) => r.unread > 0 && r.timeline.any((m) => !m.pending && !m.eventId.startsWith('local-')))) {
          _lastCount = timeline.length;
          WidgetsBinding.instance.addPostFrameCallback((_) => _markReadIfShown());
        }
        final sendRoom = c.rooms.where((r) => r.id == _sendRoomId).firstOrNull ?? _defaultSendRoom(c, timeline);
        final groupChat = c.rooms.any(store.isGroup);

        return Scaffold(
          appBar: _searching ? _searchBar() : AppBar(
            automaticallyImplyLeading: widget.standalone,
            titleSpacing: widget.standalone ? 0 : 16,
            title: InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () => _openContact(c),
              child: Row(children: [
                ContactAvatar(contact: c, radius: 18),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(c.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                    if (store.typingIn(c).isNotEmpty)
                      Text(
                          groupChat ? '${store.typingIn(c).map((n) => n.split(' ').first).join(', ')} écrit…' : 'écrit…',
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: Theme.of(context).colorScheme.primary, fontStyle: FontStyle.italic),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis)
                    else
                    Text(
                        [
                          ...c.rooms.map((r) => _roomLabel(c, r)),
                          if (groupChat && store.membersLabel(c).isNotEmpty) store.membersLabel(c),
                        ].join(' · '),
                        style: Theme.of(context).textTheme.bodySmall, maxLines: 1, overflow: TextOverflow.ellipsis),
                  ]),
                ),
              ]),
            ),
            actions: [
              // « Ajouter une identité » : dans la fiche (place laissée au nom et à la recherche)
              GestureDetector(
                onLongPress: () => callContact(context, c, choose: true),
                child: IconButton(
                  tooltip: 'Appeler (appui long : autres numéros)',
                  icon: const Icon(Icons.call_outlined),
                  onPressed: () => callContact(context, c),
                ),
              ),
              if (groupChat)
                IconButton(
                  tooltip: 'Résumer avec Claude',
                  icon: const Icon(Icons.auto_awesome_outlined),
                  onPressed: () => _summarize(c),
                ),
              IconButton(
                tooltip: 'Rechercher dans la conversation',
                icon: const Icon(Icons.search_rounded),
                onPressed: () => setState(() => _searching = true),
              ),
              IconButton(
                tooltip: 'Fiche contact',
                icon: const Icon(Icons.info_outline_rounded),
                onPressed: () => _openContact(c),
              ),
            ],
          ),
          // PC et web : glisser une photo ou un fichier depuis l'explorateur pour l'envoyer
          body: DropTarget(
            onDragEntered: (_) => setState(() => _dragging = true),
            onDragExited: (_) => setState(() => _dragging = false),
            onDragDone: (d) {
              if (mounted) setState(() => _dragging = false);
              _sendDropped(d.files, sendRoom);
            },
            child: Stack(children: [
          Column(children: [
            // message épinglé en haut (toucher : on y va ; ✕ : on le retire)
            if (store.pinnedMsgOf(c) case final pin?)
              Material(
                color: Theme.of(context).colorScheme.surfaceContainerHigh,
                child: InkWell(
                  onTap: () => _jumpTo(pin.eventId, notFound: 'Message trop ancien pour l\'afficher ici'),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 6, 4, 6),
                    child: Row(children: [
                      Icon(Icons.push_pin_rounded, size: 18, color: Theme.of(context).colorScheme.primary),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(pin.caption ?? pin.body, maxLines: 1, overflow: TextOverflow.ellipsis),
                      ),
                      IconButton(
                        tooltip: 'Désépingler',
                        icon: const Icon(Icons.close, size: 18),
                        onPressed: () => store.setPinnedMsg(c.key, null),
                      ),
                    ]),
                  ),
                ),
              ),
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
                  // photos envoyées d'affilée : une seule pile, affichée à la place de la plus récente
                  final next = idx + 1 < timeline.length ? timeline[idx + 1] : null;
                  if (next != null && _samePile(m, next)) return const SizedBox.shrink();
                  List<Msg>? pile;
                  if (_pileable(m)) {
                    var start = idx;
                    while (start > 0 && _samePile(timeline[start - 1], timeline[start])) {
                      start--;
                    }
                    if (start < idx) pile = timeline.sublist(start, idx + 1);
                  }
                  final first = pile?.first ?? m;
                  final prev = timeline.indexOf(first) > 0 ? timeline[timeline.indexOf(first) - 1] : null;
                  final newDay = prev == null || formatDay(prev.ts) != formatDay(first.ts);
                  final room = store.rooms[m.roomId] ?? c.rooms.first;
                  final net = store.networkOf(room) ?? Network.matrix;
                  final lit = _highlight == m.eventId;
                  return AnimatedContainer(
                    key: _keys.putIfAbsent(m.eventId, GlobalKey.new),
                    duration: const Duration(milliseconds: 300),
                    decoration: BoxDecoration(
                      color: lit ? myColor(net).withValues(alpha: 0.22) : Colors.transparent,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Column(children: [
                    if (newDay)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                          decoration: BoxDecoration(
                            color: Theme.of(context).colorScheme.surfaceContainerHigh,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(formatDay(m.ts), style: Theme.of(context).textTheme.labelSmall),
                        ),
                      ),
                    MessageBubble(
                      msg: m,
                      room: room,
                      network: net,
                      // une réponse affiche toujours qui répond (au-dessus de la citation « à qui »)
                      senderName: m.replyTo != null
                          ? (m.mine ? 'Toi' : store.senderName(room, m.sender))
                          : groupChat && !m.mine && (prev == null || prev.sender != m.sender || newDay)
                              ? store.senderName(room, m.sender)
                              : null,
                      personColor: groupChat && !m.mine ? senderColor(room, m.sender, myColor(net)) : null,
                      onSenderTap: groupChat && !m.mine ? () => pickSenderColor(context, room, m.sender, myColor(net)) : null,
                      showNetworkLabel: c.rooms.length > 1 && (prev == null || prev.roomId != m.roomId || newDay),
                      onLongPress: () => showMessageActions(context,
                          msg: m,
                          network: net,
                          contact: c,
                          onReply: () => _reply(m),
                          onEdit: () => _composerKey.currentState?.startEdit(m),
                          onResend: () => resendVia(context, c, m, roomLabel: (r) => _roomLabel(c, r))),
                      onDoubleTap: () => store.toggleReaction(m, '❤️'),
                      onSwipeReply: () => _reply(m),
                      onResendVia: () => resendVia(context, c, m, roomLabel: (r) => _roomLabel(c, r)),
                      photoGroup: pile,
                      status: identical(m, lastMine) ? lastStatus : null,
                      onReplyTap: m.replyTo == null ? null : () => _jumpTo(m.replyTo!),
                    ),
                  ]),
                  );
                },
              ),
            ),
            Composer(
              key: _composerKey,
              contact: c,
              sendRoom: sendRoom,
              onSendRoomChanged: (r) => setState(() => _sendRoomId = r.id),
              replyTo: _replyTo,
              onCancelReply: () => setState(() => _replyTo = null),
              roomLabel: (r) => _roomLabel(c, r),
            ),
          ]),
          if (_dragging)
            Positioned.fill(
              child: IgnorePointer(
                child: Container(
                  margin: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: Theme.of(context).colorScheme.primary, width: 2),
                  ),
                  alignment: Alignment.center,
                  child: Text('Dépose ici pour envoyer à ${c.name}',
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
                ),
              ),
            ),
            ]),
          ),
        );
      },
    );
  }
}

bool _pileable(Msg m) =>
      m.isImage && m.mxc != null && !m.deleted && !m.failed && m.replyTo == null && m.mimetype != 'image/gif';

/// Deux photos qui vont dans la même pile : même personne, même conversation, à moins de 3 minutes.
bool _samePile(Msg a, Msg b) =>
    _pileable(a) && _pileable(b) && a.sender == b.sender && a.roomId == b.roomId && (b.ts - a.ts).abs() <= 180000;
