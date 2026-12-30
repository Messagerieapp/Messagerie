import 'dart:async';
import 'dart:math' as math;

import 'sender_colors.dart';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/app.dart';
import '../../core/presence.dart';
import '../notifications/notifications.dart';
import '../common/widgets.dart';
import '../contacts/contact_page.dart';
import '../contacts/reach.dart';
import '../desktop/desktop.dart';
import '../media/open_file.dart';
import 'composer.dart';
import '../share/share_in.dart';
import 'message_actions.dart';
import 'message_bubble.dart';
import 'link_preview.dart';
import 'checklist.dart';
import 'collapsible.dart';
import 'floating_note.dart';
import 'bubble.dart';
import 'chat_background.dart';
import 'conversation_media.dart';

class ConversationPage extends StatefulWidget {
  final String contactKey;
  final String? jumpTo; // ouvrir directement sur ce message (messages importants)
  const ConversationPage({super.key, required this.contactKey, this.jumpTo});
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
    jumpTo: _key == widget.contactKey ? widget.jumpTo : null,
  );
}

/// Une conversation qui fusionne toutes les identités (réseaux) d'une même personne.
class ConversationView extends StatefulWidget {
  final String contactKey;
  final ValueChanged<String> onKeyChanged;
  final bool standalone;
  final String? jumpTo;
  const ConversationView(
      {super.key, required this.contactKey, required this.onKeyChanged, this.standalone = false, this.jumpTo});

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
  // sélection de plusieurs messages (appui long → Sélectionner plusieurs)
  final Set<String> _sel = {};

  @override
  void initState() {
    super.initState();
    ConversationView.openKey = widget.contactKey;
    WidgetsBinding.instance.addObserver(this);
    Presence.back.addListener(_markReadIfShown);
    _scroll.addListener(() {
      if (_scroll.position.pixels > _scroll.position.maxScrollExtent - 300) _loadMore();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // « Me le rappeler » : la conversation est rouverte, le rappel arrivé à l'heure a fait son travail
      if (store.reminderDue(widget.contactKey)) unawaited(store.setReminder(widget.contactKey, null));
      final c = store.contactByKey(widget.contactKey);
      if (c != null && store.mergedTimeline(c).length < 25) _loadMore();
      if (widget.jumpTo != null) _jumpTo(widget.jumpTo!, notFound: 'Message trop ancien pour l\'afficher ici');
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // retour dans l'appli sur cette conversation : ce qui est arrivé entre-temps est lu maintenant
    if (state == AppLifecycleState.resumed) {
      Presence.touch(); // fenêtre reprise (clic dessus) : l'utilisateur est là
      _markReadIfShown();
    }
  }

  /// Marque lu seulement si l'appli est vraiment à l'écran : appli réduite (PC) ou en arrière-plan,
  /// les messages qui arrivent restent non lus et leur notification reste affichée.
  void _markReadIfShown() {
    if (!mounted) return;
    final st = WidgetsBinding.instance.lifecycleState;
    if (st == AppLifecycleState.hidden || st == AppLifecycleState.paused || st == AppLifecycleState.detached) return;
    if (Desktop.inTray) return; // PC : fenêtre rangée près de l'horloge
    if (FloatingNote.inPip.value) return; // téléphone : seule la mini-fenêtre est à l'écran
    // PC / web : fenêtre en arrière-plan ou personne devant depuis 2 min → reste non lu (le téléphone notifie)
    if (!Presence.userHere) return;
    final c = store.contactByKey(widget.contactKey);
    if (c != null) store.markRead(c);
  }

  @override
  void dispose() {
    if (ConversationView.openKey == widget.contactKey) ConversationView.openKey = null;
    WidgetsBinding.instance.removeObserver(this);
    Presence.back.removeListener(_markReadIfShown);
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
        await Scrollable.ensureVisible(
          ctx,
          alignment: 0.4,
          duration: const Duration(milliseconds: 350),
          curve: Curves.easeInOut,
        );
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
          const Padding(
            padding: EdgeInsets.all(12),
            child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
          )
        else if (_searchCtl.text.trim().isNotEmpty)
          Center(
            child: Text(_hits.isEmpty ? 'Aucun' : '${_hit + 1}/${_hits.length}', style: TextStyle(color: muted)),
          ),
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

  void _toggleSel(Iterable<String> ids) => setState(() {
    if (ids.every(_sel.contains)) {
      _sel.removeAll(ids);
    } else {
      _sel.addAll(ids);
    }
  });

  /// Échap (PC) : quitte la sélection, la recherche, la réponse, puis la conversation ouverte seule.
  void _escape() {
    if (_sel.isNotEmpty) return setState(_sel.clear);
    if (_searching) {
      _searchCtl.clear();
      return setState(() {
        _searching = false;
        _hits = [];
      });
    }
    if (_replyTo != null) return setState(() => _replyTo = null);
    if (widget.standalone) Navigator.of(context).maybePop();
  }

  PreferredSizeWidget _selectionBar(List<Msg> timeline) {
    final picked = timeline.where((m) => _sel.contains(m.eventId) && !m.pending && !m.deleted).toList();
    final allStarred = picked.isNotEmpty && picked.every((m) => store.isStarred(m.eventId));
    final canDelete = picked.isNotEmpty && picked.every((m) => m.mine && !m.eventId.startsWith('local-'));
    return AppBar(
      leading: IconButton(tooltip: 'Annuler', icon: const Icon(Icons.close), onPressed: () => setState(_sel.clear)),
      title: Text('${_sel.length} sélectionné${_sel.length > 1 ? 's' : ''}'),
      actions: [
        IconButton(
          tooltip: 'Copier',
          icon: const Icon(Icons.copy_rounded),
          onPressed: picked.isEmpty
              ? null
              : () async {
                  final c = store.contactByKey(widget.contactKey);
                  final text = picked.length == 1
                      ? (picked.first.caption ?? picked.first.body)
                      : picked
                            .map((m) {
                              final room = store.rooms[m.roomId];
                              final who = m.mine
                                  ? 'Moi'
                                  : (room == null ? (c?.name ?? '') : store.senderName(room, m.sender));
                              return '[${formatDay(m.ts)} ${formatTime(m.ts)}] $who : ${m.caption ?? m.body}';
                            })
                            .join('\n');
                  await Clipboard.setData(ClipboardData(text: text));
                  if (!mounted) return;
                  setState(_sel.clear);
                  toast(context, picked.length == 1 ? 'Copié' : '${picked.length} messages copiés');
                },
        ),
        IconButton(
          tooltip: allStarred ? 'Retirer des importants' : 'Important',
          icon: Icon(allStarred ? Icons.star_rounded : Icons.star_outline_rounded),
          onPressed: picked.isEmpty
              ? null
              : () async {
                  for (final m in picked) {
                    if (store.isStarred(m.eventId) == allStarred) await store.toggleStar(m);
                  }
                  if (!mounted) return;
                  setState(_sel.clear);
                  toast(context, allStarred ? 'Retirés des messages importants' : 'Ajoutés aux messages importants ⭐');
                },
        ),
        IconButton(
          tooltip: 'Transférer',
          icon: const Icon(Icons.shortcut_rounded),
          onPressed: picked.where((m) => m.msgtype != 'm.notice').isEmpty
              ? null
              : () {
                  final list = picked.where((m) => m.msgtype != 'm.notice').toList();
                  setState(_sel.clear);
                  Navigator.of(context).push(MaterialPageRoute(builder: (_) => ShareInPage(forwardMany: list)));
                },
        ),
        if (canDelete)
          IconButton(
            tooltip: 'Supprimer',
            icon: const Icon(Icons.delete_outline),
            onPressed: () async {
              final ok = await confirm(
                context,
                picked.length == 1 ? 'Supprimer ce message ?' : 'Supprimer ces ${picked.length} messages ?',
                'Ils seront supprimés pour toi et pour la personne, si le réseau le permet.',
                ok: 'Supprimer',
                danger: true,
              );
              if (!ok || !mounted) return;
              setState(_sel.clear);
              var failed = 0;
              for (final m in picked) {
                if (!await store.deleteMessage(m)) failed++;
              }
              if (failed > 0 && mounted)
                toast(
                  context,
                  '$failed message${failed > 1 ? 's' : ''} non supprimé${failed > 1 ? 's' : ''} (connexion ?)',
                );
            },
          ),
      ],
    );
  }

  void _reply(Msg m) {
    if (mounted)
      setState(() {
        _replyTo = m;
        _sendRoomId = m.roomId; // la réponse part sur le même réseau
      });
    _composerKey.currentState?.focus.requestFocus();
  }

  /// Résumé d'un groupe : les derniers messages partent, en un toucher, dans l'appli Claude.
  bool _dragging = false;

  Future<void> _sendDropped(List<DropItem> files, RoomInfo room) async {
    final replyTo = _replyTo?.eventId;
    if (_replyTo != null) setState(() => _replyTo = null);
    for (final f in files) {
      try {
        if (f is DropItemDirectory) continue;
        final name = f.name;
        // vidéo : envoyée par morceaux, avec sa vignette
        if (mimeForName(name, f.mimeType).startsWith('video/') && f.path.isNotEmpty) {
          await store.sendMedia(room, f, mime: mimeForName(name, f.mimeType), name: name, replyTo: replyTo);
          continue;
        }
        final bytes = await f.readAsBytes();
        if (bytes.isEmpty) continue;
        final String mime = mimeForName(name, f.mimeType);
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
        '${hm(m.ts)} ${m.mine ? 'Moi' : store.senderName(store.rooms[m.roomId] ?? c.rooms.first, m.sender)} : ${m.isAudio ? '(message vocal)' : m.body.replaceAll('\n', ' ')}',
    ];
    final text =
        'Résume cette conversation de groupe « ${c.name} » en quelques points simples : '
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
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ContactPage(contactKey: c.key, onKeyChanged: widget.onKeyChanged),
      ),
    );
  }

  /// Bandeau du message épinglé : en-tête (aller au message, désépingler) et le contenu complet.
  Widget _pinnedBar(Contact c, Msg pin) {
    final jumpId = pin.eventId;
    final scheme = Theme.of(context).colorScheme;
    final fg = scheme.onSurface;
    var list = pin.msgtype == 'm.text' ? parseChecklist(pin.body) : null;
    // liste épinglée : toujours sa dernière version (mise à jour par n'importe qui)
    if (list != null) {
      final last = latestListVersion(pin, list);
      if (last != pin) {
        pin = last;
        list = parseChecklist(last.body) ?? list;
      }
    }
    final Widget content = list != null
        ? ChecklistCard(key: ValueKey('pinlist-${pin.eventId}'), msg: pin, data: list, fg: fg)
        : Text(
            pin.caption ?? pin.body,
            style: TextStyle(color: fg, fontSize: 15, height: 1.3),
          );
    return Material(
      color: scheme.surfaceContainerHigh,
      elevation: 1,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 2, 4, 6),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Row(children: [
            Icon(Icons.push_pin_rounded, size: 16, color: scheme.primary),
            const SizedBox(width: 6),
            Expanded(
              child: InkWell(
                borderRadius: BorderRadius.circular(6),
                onTap: () => _jumpTo(jumpId, notFound: 'Message trop ancien pour l\'afficher ici'),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text('Épinglé · voir dans la conversation',
                      style: TextStyle(fontSize: 12.5, color: scheme.primary, fontWeight: FontWeight.w600)),
                ),
              ),
            ),
            IconButton(
              tooltip: 'Garder en mini-fenêtre',
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.picture_in_picture_alt_rounded, size: 18),
              onPressed: () => FloatingNote.show(pin),
            ),
            IconButton(
              tooltip: 'Désépingler',
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.close, size: 18),
              onPressed: () => store.setPinnedMsg(c.key, null),
            ),
          ]),
          Padding(
            padding: const EdgeInsets.only(right: 10),
            child: CollapsibleBox(key: ValueKey('pin-${pin.eventId}'), color: scheme.primary, child: content),
          ),
        ]),
      ),
    );
  }

  /// Messages posés sur le fond choisi. Le fond garde la hauteur de l'écran : il ne bouge pas quand le
  /// clavier s'ouvre.
  Widget _onBackground(Contact c, Widget list) {
    final bg = ChatBg.of(c.key);
    return Stack(
      children: [
        Positioned(top: 0, left: 0, right: 0, height: MediaQuery.sizeOf(context).height, child: ChatBackground(bg)),
        Positioned.fill(child: OnBackground(active: bg != null, child: list)),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final c = store.contactByKey(widget.contactKey);
        if (c == null) {
          return Scaffold(
            appBar: AppBar(),
            body: const Center(child: Text('Conversation introuvable')),
          );
        }
        // pas de notification pour la conversation ouverte
        store.visibleRooms.removeAll(_visible);
        final now = c.rooms.map((r) => r.id).toSet();
        // conversation vue : ses notifications de réactions s'effacent
        final fresh = now.difference(_visible);
        if (fresh.isNotEmpty) unawaited(Notifications.instance.clearReactions(fresh));
        _visible = now;
        store.visibleRooms.addAll(_visible);

        final timeline = store.mergedTimeline(c);
        // « Envoyé » / « Lu » sous mon dernier message, s'il est le dernier de la conversation
        Msg? lastMine;
        String? lastStatus;
        if (timeline.isNotEmpty && timeline.last.mine && !timeline.last.pending && !timeline.last.failed) {
          lastMine = timeline.last;
          final r = store.rooms[lastMine.roomId];
          final readers = r != null && store.isGroup(r) ? store.readersOf(lastMine) : const <(String, int)>[];
          if (readers.isNotEmpty) {
            // groupe : qui l'a lu (prénoms), comme WhatsApp / Messenger
            final names = readers.map((x) => x.$1.split(' ').first).toList();
            lastStatus = 'Lu par ${names.take(3).join(', ')}${names.length > 3 ? ' +${names.length - 3}' : ''}';
          } else if (r != null && r.othersReadMsgTs >= lastMine.ts) {
            lastStatus = 'Lu${r.othersReadAt > 0 ? ' · ${formatTime(r.othersReadAt)}' : ''}';
          } else {
            lastStatus = 'Envoyé';
          }
        }
        // nouveau message, ou conversation encore non lue sur le serveur (accusé refusé, autre appareil)
        if (timeline.length != _lastCount ||
            c.rooms.any((r) => r.unread > 0)) {
          _lastCount = timeline.length;
          WidgetsBinding.instance.addPostFrameCallback((_) => _markReadIfShown());
        }
        final sendRoom = c.rooms.where((r) => r.id == _sendRoomId).firstOrNull ?? _defaultSendRoom(c, timeline);
        final groupChat = c.rooms.any(store.isGroup);

        // messages disparus de la conversation (supprimés) : plus dans la sélection
        if (_sel.isNotEmpty) _sel.retainWhere((id) => timeline.any((m) => m.eventId == id));
        return PopScope(
          // retour (téléphone) pendant une sélection : on quitte la sélection, pas la conversation
          canPop: _sel.isEmpty,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop && _sel.isNotEmpty) setState(_sel.clear);
          },
          child: CallbackShortcuts(
            bindings: {const SingleActivator(LogicalKeyboardKey.escape): _escape},
            child: Focus(
              autofocus: true,
              child: Scaffold(
                appBar: _sel.isNotEmpty
                    ? _selectionBar(timeline)
                    : _searching
                    ? _searchBar()
                    : AppBar(
                        automaticallyImplyLeading: widget.standalone,
                        titleSpacing: widget.standalone ? 0 : 16,
                        title: InkWell(
                          borderRadius: BorderRadius.circular(8),
                          onTap: () => _openContact(c),
                          child: Row(
                            children: [
                              ContactAvatar(contact: c, radius: 18),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(c.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                                    if (store.typingIn(c).isNotEmpty)
                                      Text(
                                        groupChat
                                            ? '${store.typingIn(c).map((n) => n.split(' ').first).join(', ')} écrit…'
                                            : 'écrit…',
                                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                          color: Theme.of(context).colorScheme.primary,
                                          fontStyle: FontStyle.italic,
                                        ),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      )
                                    else
                                      Text(
                                        [
                                          ...c.rooms.map((r) => _roomLabel(c, r)),
                                          if (groupChat && store.membersLabel(c).isNotEmpty) store.membersLabel(c),
                                        ].join(' · '),
                                        style: Theme.of(context).textTheme.bodySmall,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                  ],
                                ),
                              ),
                            ],
                          ),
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
                          // Android : conversation en mini-fenêtre par-dessus toutes les applis (dans la
                          // mini-fenêtre : la rouvrir dans l'appli en grand)
                          if (Bubble.inBubble)
                            IconButton(
                              tooltip: 'Ouvrir dans l\'appli',
                              icon: const Icon(Icons.open_in_full_rounded),
                              onPressed: Bubble.expand,
                            )
                          else if (Bubble.supported)
                            IconButton(
                              tooltip: 'Mini-fenêtre par-dessus les applis',
                              icon: const Icon(Icons.picture_in_picture_alt_outlined),
                              onPressed: () => Bubble.open(context, c),
                            ),
                          IconButton(
                            tooltip: 'Rechercher dans la conversation',
                            icon: const Icon(Icons.search_rounded),
                            onPressed: () => setState(() => _searching = true),
                          ),
                          // ⋮ : médias de la conversation, fiche (le nom en haut l'ouvre aussi)
                          PopupMenuButton<String>(
                            tooltip: 'Plus',
                            icon: const Icon(Icons.more_vert_rounded),
                            onSelected: (v) {
                              if (v == 'media') {
                                Navigator.of(context)
                                    .push(MaterialPageRoute(builder: (_) => ConversationMediaPage(contactKey: c.key)));
                              } else if (v == 'fond') {
                                Navigator.of(context)
                                    .push(MaterialPageRoute(builder: (_) => BackgroundPage(contactKey: c.key, name: c.name)));
                              } else if (v == 'contact') {
                                _openContact(c);
                              }
                            },
                            itemBuilder: (_) => [
                              PopupMenuItem(
                                value: 'media',
                                child: ListTile(
                                  contentPadding: EdgeInsets.zero,
                                  leading: const Icon(Icons.perm_media_outlined),
                                  title: Text(groupChat ? 'Médias du groupe' : 'Médias de la conversation'),
                                  subtitle: const Text('Photos, vidéos, documents, liens'),
                                ),
                              ),
                              const PopupMenuItem(
                                value: 'fond',
                                child: ListTile(
                                  contentPadding: EdgeInsets.zero,
                                  leading: Icon(Icons.wallpaper_rounded),
                                  title: Text('Fond de conversation'),
                                ),
                              ),
                              PopupMenuItem(
                                value: 'contact',
                                child: ListTile(
                                  contentPadding: EdgeInsets.zero,
                                  leading: const Icon(Icons.info_outline_rounded),
                                  title: Text(groupChat ? 'Infos du groupe' : 'Fiche contact'),
                                ),
                              ),
                            ],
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
                  child: Stack(
                    children: [
                      Column(
                        children: [
                          // message ou liste épinglé en haut : reste visible quand on fait défiler.
                          // En entier s'il est court ; au-delà d'un tiers de l'écran : réduit, « Tout afficher ».
                          if (store.pinnedMsgOf(c) case final pin?) _pinnedBar(c, pin),
                          Expanded(
                            child: _onBackground(c, ListView.builder(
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
                                          ? const SizedBox(
                                              width: 20,
                                              height: 20,
                                              child: CircularProgressIndicator(strokeWidth: 2),
                                            )
                                          : c.rooms.any((r) => r.hasMoreHistory)
                                          ? TextButton(onPressed: _loadMore, child: const Text('Messages plus anciens'))
                                          : const SizedBox.shrink(),
                                    ),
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
                                final item = AnimatedContainer(
                                  key: _keys.putIfAbsent(m.eventId, GlobalKey.new),
                                  duration: const Duration(milliseconds: 300),
                                  decoration: BoxDecoration(
                                    color: lit ? myColor(net).withValues(alpha: 0.22) : Colors.transparent,
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                  child: Column(
                                    children: [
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
                                            : groupChat &&
                                                  !m.mine &&
                                                  (prev == null || prev.sender != m.sender || newDay)
                                            ? store.senderName(room, m.sender)
                                            : null,
                                        personColor: groupChat && !m.mine
                                            ? senderColor(room, m.sender, myColor(net))
                                            : null,
                                        onSenderTap: groupChat && !m.mine
                                            ? () => pickSenderColor(context, room, m.sender, myColor(net))
                                            : null,
                                        showNetworkLabel:
                                            c.rooms.length > 1 && (prev == null || prev.roomId != m.roomId || newDay),
                                        onLongPress: () => showMessageActions(
                                          context,
                                          msg: m,
                                          network: net,
                                          contact: c,
                                          onSelect: () => _toggleSel([
                                            for (final p in pile ?? [m]) p.eventId,
                                          ]),
                                          onReply: () => _reply(m),
                                          onEdit: () => _composerKey.currentState?.startEdit(m),
                                          onResend: () => resendVia(context, c, m, roomLabel: (r) => _roomLabel(c, r)),
                                        ),
                                        onDoubleTap: () => store.toggleReaction(m, '❤️'),
                                        onSwipeReply: () => _reply(m),
                                        onResendVia: () => resendVia(context, c, m, roomLabel: (r) => _roomLabel(c, r)),
                                        photoGroup: pile,
                                        status: identical(m, lastMine) ? lastStatus : null,
                                        onReplyTap: m.replyTo == null ? null : () => _jumpTo(m.replyTo!),
                                      ),
                                    ],
                                  ),
                                );
                                if (_sel.isEmpty) return item;
                                // sélection : toucher coche / décoche (une pile de photos se coche d'un coup)
                                final ids = [
                                  for (final p in pile ?? [m]) p.eventId,
                                ];
                                final on = _sel.contains(m.eventId);
                                final scheme = Theme.of(context).colorScheme;
                                return GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onTap: () => _toggleSel(ids),
                                  child: Container(
                                    decoration: BoxDecoration(
                                      color: on ? scheme.primary.withValues(alpha: 0.12) : null,
                                      borderRadius: BorderRadius.circular(14),
                                    ),
                                    child: Row(
                                      crossAxisAlignment: CrossAxisAlignment.end,
                                      children: [
                                        Padding(
                                          padding: const EdgeInsets.fromLTRB(2, 0, 6, 10),
                                          child: Icon(
                                            on ? Icons.check_circle_rounded : Icons.radio_button_unchecked,
                                            size: 22,
                                            color: on ? scheme.primary : scheme.outline,
                                          ),
                                        ),
                                        Expanded(child: AbsorbPointer(child: item)),
                                      ],
                                    ),
                                  ),
                                );
                              },
                            )),
                          ),
                          Composer(
                            key: _composerKey,
                            contact: c,
                            sendRoom: sendRoom,
                            onSendRoomChanged: (r) => setState(() => _sendRoomId = r.id),
                            replyTo: _replyTo,
                            onCancelReply: () => setState(() => _replyTo = null),
                            onRestoreReply: _reply,
                            roomLabel: (r) => _roomLabel(c, r),
                          ),
                        ],
                      ),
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
                              child: Text(
                                'Dépose ici pour envoyer à ${c.name}',
                                style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
                              ),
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
      },
    );
  }
}

bool _pileable(Msg m) =>
    m.isImage && sharedUrlOf(m) == null && m.mxc != null && !m.deleted && !m.failed && m.replyTo == null && m.mimetype != 'image/gif';

/// Deux photos qui vont dans la même pile : même personne, même conversation, à moins de 3 minutes.
bool _samePile(Msg a, Msg b) =>
    _pileable(a) && _pileable(b) && a.sender == b.sender && a.roomId == b.roomId && (b.ts - a.ts).abs() <= 180000;
