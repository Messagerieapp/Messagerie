import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/app.dart';
import '../../core/settings.dart';
import '../common/widgets.dart';
import '../emoji/emoji_panel.dart';
import '../focus/focus.dart';
import '../gifs/gif_panel.dart';
import '../media/clipboard_paste.dart';
import '../media/files.dart';
import '../media/images.dart';
import '../media/voice.dart';
import '../settings/settings_page.dart';
import '../snapchat/snap.dart';
import 'quick_replies.dart';
import 'schedule.dart';
import 'smart_replies.dart';
import 'undo_send.dart';

enum _Panel { none, emoji, gif }

/// Zone d'écriture : choix du réseau, emojis, GIF, photo, vocal, réponse.
class Composer extends StatefulWidget {
  final Contact contact;
  final RoomInfo sendRoom;
  final ValueChanged<RoomInfo> onSendRoomChanged;
  final Msg? replyTo;
  final VoidCallback onCancelReply;
  /// Envoi annulé : le message auquel on répondait revient.
  final ValueChanged<Msg>? onRestoreReply;
  final String Function(RoomInfo) roomLabel;

  const Composer({
    super.key,
    required this.contact,
    required this.sendRoom,
    required this.onSendRoomChanged,
    required this.replyTo,
    required this.onCancelReply,
    this.onRestoreReply,
    required this.roomLabel,
  });

  @override
  State<Composer> createState() => ComposerState();
}

class ComposerState extends State<Composer> {
  final _text = TextEditingController();
  final focus = FocusNode();
  static bool get _desktop => const {TargetPlatform.windows, TargetPlatform.linux, TargetPlatform.macOS}
      .contains(defaultTargetPlatform);
  /// mentions choisies dans ce message : « @Jason » -> identifiant
  final Map<String, String> _mentions = {};
  _Panel _panel = _Panel.none;
  final _recorder = VoiceRecorder();
  bool get _recording => _recorder.recording;

  @override
  void initState() {
    super.initState();
    // brouillon laissé dans cette conversation
    _text.text = store.draftFor(widget.contact.key);
    _text.addListener(() {
      setState(() {});
      if (_editing != null) return; // texte du message en cours de modification : pas un brouillon
      if (_text.text != store.draftFor(widget.contact.key)) store.setDraft(widget.contact.key, _text.text);
      // « écrit… » chez la personne (WhatsApp, Signal, Messenger…), arrêté quand le champ se vide
      unawaited(store.sendTyping(widget.sendRoom, _text.text.trim().isNotEmpty));
    });
    focus.addListener(() {
      setState(() {});
      if (focus.hasFocus) _loadSmart();
    });
    // sur ordinateur : Entrée envoie, Maj+Entrée va à la ligne
    focus.onKeyEvent = (node, e) {
      if (!_desktop || e is! KeyDownEvent) return KeyEventResult.ignored;
      // Ctrl+V : une image ou des fichiers copiés (capture, Explorateur) partent comme photo / fichier ;
      // le texte se colle normalement
      if (e.logicalKey == LogicalKeyboardKey.keyV && HardwareKeyboard.instance.isControlPressed) {
        unawaited(pasteFilesInto(context, widget.sendRoom, replyTo: _replyId, to: widget.contact.name).then((sent) {
          if (sent) widget.onCancelReply();
        }));
        return KeyEventResult.ignored;
      }
      if (e.logicalKey != LogicalKeyboardKey.enter && e.logicalKey != LogicalKeyboardKey.numpadEnter) {
        return KeyEventResult.ignored;
      }
      if (HardwareKeyboard.instance.isShiftPressed || _text.value.composing.isValid) return KeyEventResult.ignored;
      if (_text.text.trim().isNotEmpty) _sendText();
      return KeyEventResult.handled;
    };
    _recorder.addListener(() => setState(() {}));
    QuickReplies.load().then((_) {
      if (mounted) setState(() {});
    });
  }

  Future<void> _startVoice() async {
    final ok = await _recorder.start();
    if (!ok && mounted) toast(context, 'Autorise le micro pour envoyer des messages vocaux');
  }

  Future<void> _finishVoice({bool cancel = false}) async {
    final r = await _recorder.stop(cancel: cancel);
    if (r == null) return;
    await store.sendVoice(widget.sendRoom, r.$1, 'audio/mp4', r.$2, replyTo: _replyId);
    widget.onCancelReply();
  }

  @override
  void dispose() {
    unawaited(store.sendTyping(widget.sendRoom, false)); // on quitte la conversation : plus « écrit… »
    _text.dispose();
    focus.dispose();
    _recorder.dispose();
    super.dispose();
  }

  void _toggle(_Panel p) {
    if (mounted) setState(() => _panel = _panel == p ? _Panel.none : p);
    if (_panel == _Panel.none) {
      focus.requestFocus();
    } else {
      focus.unfocus(); // le panneau remplace le clavier, comme sur iPhone
    }
  }

  String? get _replyId => widget.replyTo?.eventId;

  bool _smartLoading = false;

  /// réponses proposées par Claude pour le dernier message reçu (en plus des réponses rapides)
  Future<void> _loadSmart() async {
    if (SmartReplies.ready(widget.contact) != null || _smartLoading) return;
    setState(() => _smartLoading = true);
    await SmartReplies.fetch(widget.contact);
    if (mounted) setState(() => _smartLoading = false);
  }

  // ---------- Modifier un message envoyé ----------
  Msg? _editing;
  String _draftBeforeEdit = '';

  /// Appui long → Modifier : le texte revient dans le champ, l'envoi remplace le message.
  void startEdit(Msg m) {
    setState(() {
      _draftBeforeEdit = _editing == null ? _text.text : _draftBeforeEdit;
      _editing = m;
    });
    _text.text = m.body;
    _text.selection = TextSelection.collapsed(offset: _text.text.length);
    focus.requestFocus();
  }

  void _endEdit() {
    setState(() => _editing = null);
    _text.text = _draftBeforeEdit;
  }

  Future<void> _sendText() async {
    final t = _text.text.trim();
    if (t.isEmpty) return;
    final editing = _editing;
    if (editing != null) {
      _endEdit();
      final ok = await store.editMessage(editing, t);
      if (!ok && mounted) toast(context, 'Modification impossible pour l\'instant (connexion ?). Réessaie.');
      return;
    }
    unawaited(store.sendTyping(widget.sendRoom, false));
    final room = widget.sendRoom;
    final reply = _replyId;
    // identité pro, hors horaires : on propose de programmer pour le prochain matin
    if (store.isProRoom(room, contactKey: widget.contact.key) && !store.settings.isWorkTime(DateTime.now())) {
      final choice = await askOutsideHours(context, widget.contact.name);
      if (choice == null) return;
      _text.clear();
      widget.onCancelReply();
      if (choice == 'schedule') {
        await store.scheduleText(room, t, at: store.settings.nextWorkStart(DateTime.now()), replyTo: reply);
        if (mounted) toast(context, 'Message programmé');
        return;
      }
      if (choice == 'hold') {
        await store.scheduleText(room, t, replyTo: reply);
        if (mounted) toast(context, 'Message mis en attente');
        return;
      }
    } else {
      _text.clear();
      widget.onCancelReply();
    }
    final phoneNet = store.networkOf(room);
    if (phoneNet != null && phoneNet.viaPhone) {
      // Snapchat / TikTok ne sont plus relayés : l'historique reste lisible, la réponse se fait dans leur appli
      final name = phoneNet.label;
      await Clipboard.setData(ClipboardData(text: t));
      if (!mounted) return;
      toast(context, '$name n\'est plus relié à Messagerie : texte copié, colle-le dans $name');
      if (SnapBridge.available) SnapBridge.openApp(phoneNet);
      return;
    }
    final mentions = Map<String, String>.from(_mentions);
    _mentions.clear();
    await store.sendTextUndoable(room, t, replyTo: reply, mentions: mentions);
  }

  /// « Annuler » : le message n'est pas parti, son texte revient ici pour le corriger.
  void _undoSend(HeldMsg h) {
    if (!store.cancelHeld(h)) return toast(context, 'Trop tard, le message est parti');
    if (_editing != null) _endEdit();
    final now = _text.text;
    _mentions.addAll(h.mentions);
    _text.text = now.trim().isEmpty ? h.msg.body : '${h.msg.body}\n$now';
    _text.selection = TextSelection.collapsed(offset: _text.text.length);
    if (h.room.id != widget.sendRoom.id) widget.onSendRoomChanged(h.room);
    final reply = h.msg.replyTo == null ? null : h.room.findMsg(h.msg.replyTo!);
    if (reply != null) widget.onRestoreReply?.call(reply);
    focus.requestFocus();
  }

  // ---------- Mentions (groupes) ----------

  static final _tokenRe = RegExp(r'(^|\s)(@?)([^\s@]*)$');

  /// Participants proposés pendant la frappe : après « @ », ou dès 2 lettres d'un prénom.
  List<String> get _suggestions {
    final room = widget.sendRoom;
    if (!store.isGroup(room) || _recording) return const [];
    final sel = _text.selection;
    if (!sel.isValid || !sel.isCollapsed) return const [];
    final m = _tokenRe.firstMatch(_text.text.substring(0, sel.baseOffset));
    if (m == null) return const [];
    final at = m.group(2) == '@';
    final token = AppStore.normalize(m.group(3)!);
    if (!at && token.length < 2) return const [];
    return store.groupMembers(room).where((u) {
      final words = AppStore.normalize(store.senderName(room, u)).split(RegExp(r'[\s\-]+'));
      return token.isEmpty || words.any((w) => w.startsWith(token));
    }).take(6).toList();
  }

  String _mentionLabel(String userId) {
    final room = widget.sendRoom;
    final name = store.senderName(room, userId);
    final first = name.split(' ').first;
    final clash = store.groupMembers(room).where((u) => u != userId && store.senderName(room, u).split(' ').first == first);
    return '@${clash.isEmpty ? first : name}';
  }

  void _pickMention(String userId) {
    final sel = _text.selection;
    final before = _text.text.substring(0, sel.baseOffset);
    final after = _text.text.substring(sel.baseOffset);
    final m = _tokenRe.firstMatch(before)!;
    final start = m.start + m.group(1)!.length;
    final label = _mentionLabel(userId);
    _mentions[label] = userId;
    final insert = '$label ';
    _text.value = TextEditingValue(
      text: before.substring(0, start) + insert + after,
      selection: TextSelection.collapsed(offset: start + insert.length),
    );
  }

  /// Appui long sur Envoyer : programmer l'envoi, ou changer de réseau.
  Future<void> _sendOptions() async {
    final multi = widget.contact.rooms.length > 1;
    final v = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            leading: const Icon(Icons.schedule_send),
            title: const Text('Programmer l\'envoi'),
            subtitle: const Text('Choisis le jour et l\'heure'),
            onTap: () => Navigator.pop(ctx, 'schedule'),
          ),
          if (multi)
            ListTile(
              leading: const Icon(Icons.swap_horiz),
              title: const Text('Envoyer par un autre réseau'),
              onTap: () => Navigator.pop(ctx, 'network'),
            ),
        ]),
      ),
    );
    if (v == 'network') return _chooseNetwork();
    if (v == 'schedule') return _schedule();
  }

  Future<void> _schedule() async {
    final t = _text.text.trim();
    if (t.isEmpty) return;
    final room = widget.sendRoom;
    final phoneNet = store.networkOf(room);
    if (phoneNet != null && phoneNet.viaPhone) {
      toast(context, '${phoneNet.label} ne permet pas les messages programmés');
      return;
    }
    final at = await pickScheduleTime(context);
    if (at == null || !mounted) return;
    final reply = _replyId;
    _text.clear();
    widget.onCancelReply();
    await store.scheduleText(room, t, at: at, replyTo: reply);
    if (mounted) toast(context, 'Programmé ${_when(at)} à ${at.hour}h${at.minute.toString().padLeft(2, '0')}');
  }

  Future<void> _chooseNetwork() async {
    if (widget.contact.rooms.length < 2) return;
    final r = await showModalBottomSheet<RoomInfo>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Padding(padding: EdgeInsets.only(bottom: 8), child: Text('Envoyer par…')),
          for (final r in widget.contact.rooms)
            ListTile(
              leading: CircleAvatar(
                  backgroundColor: (store.networkOf(r) ?? Network.matrix).color,
                  child: Icon((store.networkOf(r) ?? Network.matrix).icon, color: Colors.white)),
              title: Text(widget.roomLabel(r)),
              trailing: r.id == widget.sendRoom.id ? const Icon(Icons.check) : null,
              onTap: () => Navigator.pop(ctx, r),
            ),
        ]),
      ),
    );
    if (r != null) widget.onSendRoomChanged(r);
  }

  @override
  Widget build(BuildContext context) {
    final sendNet = store.networkOf(widget.sendRoom) ?? Network.matrix;
    final color = myColor(sendNet);
    final scheme = Theme.of(context).colorScheme;
    final hasText = _text.text.trim().isNotEmpty;
    final reply = widget.replyTo;
    final canVoice = !kIsWeb;

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          for (final o in store.outboxFor(widget.contact)) _OutboxRow(item: o, color: color),
          for (final h in store.heldFor(widget.contact))
            UndoSendBar(key: ValueKey(h.msg.eventId), held: h, color: color, onUndo: () => _undoSend(h)),
          if (_editing != null)
            Container(
              margin: const EdgeInsets.only(bottom: 6),
              padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(12),
                border: Border(left: BorderSide(color: color, width: 3)),
              ),
              child: Row(children: [
                Icon(Icons.edit_outlined, color: color, size: 18),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('Modifier le message', style: TextStyle(fontWeight: FontWeight.bold, color: color, fontSize: 12)),
                    Text(_editing!.body, maxLines: 1, overflow: TextOverflow.ellipsis),
                  ]),
                ),
                IconButton(tooltip: 'Annuler', icon: const Icon(Icons.close, size: 18), onPressed: _endEdit),
              ]),
            ),
          if (reply != null)
            Container(
              margin: const EdgeInsets.only(bottom: 6),
              padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(12),
                border: Border(left: BorderSide(color: color, width: 3)),
              ),
              child: Row(children: [
                Icon(Icons.reply_rounded, color: color, size: 18),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('Réponse à ${store.senderName(store.rooms[reply.roomId] ?? widget.sendRoom, reply.sender)}',
                        style: TextStyle(fontWeight: FontWeight.bold, color: color, fontSize: 12)),
                    Text(reply.body, maxLines: 1, overflow: TextOverflow.ellipsis),
                  ]),
                ),
                IconButton(icon: const Icon(Icons.close, size: 18), onPressed: widget.onCancelReply),
              ]),
            ),
          if (widget.contact.rooms.length > 1)
            SizedBox(
              height: 38,
              child: ListView(scrollDirection: Axis.horizontal, children: [
                for (final r in widget.contact.rooms)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: NetworkChoice(
                      label: widget.roomLabel(r),
                      network: store.networkOf(r) ?? Network.matrix,
                      selected: r.id == widget.sendRoom.id,
                      // une réponse part toujours sur le réseau du message d'origine
                      onTap: reply != null && reply.roomId != r.id ? null : () => widget.onSendRoomChanged(r),
                    ),
                  ),
              ]),
            ),
          if (_suggestions.isNotEmpty)
            SizedBox(
              height: 44,
              child: ListView(scrollDirection: Axis.horizontal, children: [
                for (final u in _suggestions)
                  Padding(
                    padding: const EdgeInsets.only(right: 6, top: 4),
                    child: ActionChip(
                      avatar: PlainAvatar(
                          name: store.senderName(widget.sendRoom, u), mxc: widget.sendRoom.memberAvatars[u], radius: 12),
                      label: Text(store.senderName(widget.sendRoom, u)),
                      onPressed: () => _pickMention(u),
                    ),
                  ),
              ]),
            ),
          // réponses rapides : champ vide, en un toucher (modifiables avec « Modifier »)
          if (focus.hasFocus && !hasText && !_recording && _suggestions.isEmpty && reply == null) ...[
            if (!_smartLoading && SmartReplies.ready(widget.contact) == null)
              Builder(builder: (_) {
                // nouveau message reçu pendant que le clavier est ouvert
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted) _loadSmart();
                });
                return const SizedBox.shrink();
              }),
            SizedBox(
              height: 44,
              child: ListView(scrollDirection: Axis.horizontal, children: [
                if (_smartLoading)
                  const Padding(
                    padding: EdgeInsets.only(right: 6, top: 4),
                    child: Chip(
                        avatar: Icon(Icons.auto_awesome, size: 16),
                        label: SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))),
                  ),
                if (!_smartLoading &&
                    SmartReplies.awaitsReply(widget.contact) &&
                    (SmartReplies.ready(widget.contact)?.isEmpty ?? false))
                  Padding(
                    padding: const EdgeInsets.only(right: 6, top: 4),
                    child: ActionChip(
                      avatar: Icon(Icons.auto_awesome, size: 16, color: color),
                      label: const Text('Demander à Claude'),
                      onPressed: () => SmartReplies.askClaude(widget.contact),
                    ),
                  ),
                for (final q in SmartReplies.ready(widget.contact) ?? const <String>[])
                  Padding(
                    padding: const EdgeInsets.only(right: 6, top: 4),
                    child: ActionChip(
                      avatar: Icon(Icons.auto_awesome, size: 16, color: color),
                      label: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 260),
                          child: Text(q, overflow: TextOverflow.ellipsis)),
                      onPressed: () {
                        _text.text = q;
                        _text.selection = TextSelection.collapsed(offset: q.length);
                      },
                    ),
                  ),
                for (final q in QuickReplies.cache)
                  Padding(
                    padding: const EdgeInsets.only(right: 6, top: 4),
                    child: ActionChip(
                      label: Text(q),
                      onPressed: () {
                        _text.text = q;
                        _text.selection = TextSelection.collapsed(offset: q.length);
                      },
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.only(right: 6, top: 4),
                  child: ActionChip(
                    avatar: const Icon(Icons.edit_outlined, size: 16),
                    label: const Text('Modifier'),
                    onPressed: () async {
                      await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const QuickRepliesPage()));
                      if (mounted) setState(() {});
                    },
                  ),
                ),
              ]),
            ),
          ],
          const SizedBox(height: 4),
          Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            IconButton(
              tooltip: 'Photo, fichier, GIF, emojis',
              onPressed: _recording ? null : () => showAttachMenu(context, widget.sendRoom,
                      replyTo: _replyId, onGif: () => _toggle(_Panel.gif), onEmoji: () => _toggle(_Panel.emoji))
                  .then((_) => widget.onCancelReply()),
              icon: const Icon(Icons.add_circle_outline),
              color: color,
            ),
            Expanded(
              child: _recording
                  ? RecordingBar(recorder: _recorder, onCancel: () => _finishVoice(cancel: true))
                  : TextField(
                      controller: _text,
                      focusNode: focus,
                      minLines: 1,
                      maxLines: 6,
                      textCapitalization: TextCapitalization.sentences,
                      contentInsertionConfiguration: ContentInsertionConfiguration(
                        allowedMimeTypes: const ['image/gif', 'image/png', 'image/jpeg', 'image/webp'],
                        onContentInserted: (c) async {
                          final data = c.data;
                          if (data == null || data.isEmpty) return;
                          final ext = c.mimeType.split('/').last;
                          await store.sendImage(widget.sendRoom, data, c.mimeType, 'image.$ext', replyTo: _replyId);
                          widget.onCancelReply();
                        },
                      ),
                      onTap: () {
                        if (_panel != _Panel.none) setState(() => _panel = _Panel.none);
                      },
                      decoration: InputDecoration(
                        hintText: 'Message ${sendNet.label}',
                        isDense: true,
                        filled: true,
                        fillColor: scheme.surfaceContainerHighest.withValues(alpha: 0.5),
                        contentPadding: const EdgeInsets.fromLTRB(16, 12, 4, 12),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide.none),
                        focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(24), borderSide: BorderSide(color: color, width: 1.5)),
                        suffixIcon: Row(mainAxisSize: MainAxisSize.min, children: [
                          if (_panel != _Panel.none)
                            IconButton(
                              tooltip: 'Clavier',
                              visualDensity: VisualDensity.compact,
                              onPressed: () => _toggle(_panel),
                              icon: Icon(Icons.keyboard_alt_outlined, color: color),
                            )
                          else ...[
                            if (hasCamera)
                              IconButton(
                                tooltip: 'Photo ou vidéo',
                                visualDensity: VisualDensity.compact,
                                onPressed: () => pickAndSendImage(context, widget.sendRoom, replyTo: _replyId, source: ImageSource.camera)
                                    .then((_) => widget.onCancelReply()),
                                icon: const Icon(Icons.photo_camera_outlined),
                              ),
                            IconButton(
                              tooltip: 'Photos et vidéos',
                              visualDensity: VisualDensity.compact,
                              onPressed: () => pickAndSendImage(context, widget.sendRoom, replyTo: _replyId, source: ImageSource.gallery)
                                  .then((_) => widget.onCancelReply()),
                              icon: const Icon(Icons.photo_outlined),
                            ),
                          ],
                        ]),
                      ),
                      onSubmitted: (_) => _sendText(),
                    ),
            ),
            const SizedBox(width: 6),
            if (_recording)
              IconButton.filled(
                style: IconButton.styleFrom(backgroundColor: color, foregroundColor: Colors.white),
                onPressed: _finishVoice,
                icon: const Icon(Icons.send_rounded),
                tooltip: 'Envoyer le vocal',
              )
            else if (hasText || !canVoice)
              // pas d'infobulle ici : sur Android elle « mangeait » l'appui long (programmer) et cachait « Lu »
              Semantics(
                button: true,
                label: 'Envoyer par ${sendNet.label}. Appui long : programmer',
                child: Material(
                  color: color,
                  shape: const CircleBorder(),
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    onTap: _sendText,
                    onLongPress: () {
                      HapticFeedback.mediumImpact();
                      _sendOptions();
                    },
                    onSecondaryTap: _sendOptions,
                    child: const Padding(
                      padding: EdgeInsets.all(10),
                      child: Icon(Icons.send_rounded, color: Colors.white, size: 22),
                    ),
                  ),
                ),
              )
            else
              IconButton.filled(
                style: IconButton.styleFrom(backgroundColor: color, foregroundColor: Colors.white),
                onPressed: _startVoice,
                icon: const Icon(Icons.mic_none_rounded),
                tooltip: 'Message vocal (toucher pour commencer)',
              ),
          ]),
          if (_panel == _Panel.emoji) ...[
            const SizedBox(height: 6),
            EmojiPanel(controller: _text, accent: color),
          ],
          if (_panel == _Panel.gif) ...[
            const SizedBox(height: 6),
            GifPanel(
              accent: color,
              onOpenSettings: () =>
                  Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SettingsPage())),
              onPick: (g) async {
                setState(() => _panel = _Panel.none);
                try {
                  final bytes = await GiphyApi.download(g.sendUrl);
                  await store.sendImage(widget.sendRoom, bytes, 'image/gif', 'gif.gif',
                      width: g.width, height: g.height, replyTo: _replyId);
                  widget.onCancelReply();
                } catch (e) {
                  if (context.mounted) toast(context, 'Envoi du GIF impossible');
                }
              },
            ),
          ],
        ]),
      ),
    );
  }
}

/// Pastille « réseau d'envoi » colorée.
class NetworkChoice extends StatelessWidget {
  final String label;
  final Network network;
  final bool selected;
  final VoidCallback? onTap;
  const NetworkChoice({super.key, required this.label, required this.network, required this.selected, this.onTap});

  @override
  Widget build(BuildContext context) {
    final c = network.color;
    return Opacity(
      opacity: onTap == null && !selected ? 0.35 : 1,
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
          decoration: BoxDecoration(
            color: selected ? c : Colors.transparent,
            border: Border.all(color: c, width: 1.5),
            borderRadius: BorderRadius.circular(20),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(network.icon, size: 15, color: selected ? Colors.white : c),
            const SizedBox(width: 5),
            Text(label, style: TextStyle(color: selected ? Colors.white : c, fontWeight: FontWeight.w600)),
          ]),
        ),
      ),
    );
  }
}


String _when(DateTime at) {
  final now = DateTime.now();
  final days = DateTime(at.year, at.month, at.day).difference(DateTime(now.year, now.month, now.day)).inDays;
  if (days == 0) return 'aujourd\'hui';
  if (days == 1) return 'demain';
  return const ['lundi', 'mardi', 'mercredi', 'jeudi', 'vendredi', 'samedi', 'dimanche'][at.weekday - 1];
}

/// Message programmé ou en attente, au-dessus de la zone d'écriture.
class _OutboxRow extends StatelessWidget {
  final OutboxItem item;
  final Color color;
  const _OutboxRow({required this.item, required this.color});
  @override
  Widget build(BuildContext context) {
    final at = item.at == null ? null : DateTime.fromMillisecondsSinceEpoch(item.at!);
    final label = at == null
        ? 'En attente'
        : 'Programmé ${_when(at)} à ${at.hour}h${at.minute.toString().padLeft(2, '0')}';
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(12),
      ),
      child: InkWell(
        onTap: () => editOutbox(context, item),
        child: Row(children: [
        Icon(at == null ? Icons.inbox_outlined : Icons.schedule_send, size: 18, color: color),
        const SizedBox(width: 8),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: color)),
            Text(item.text, maxLines: 1, overflow: TextOverflow.ellipsis),
          ]),
        ),
        TextButton(onPressed: () => store.sendOutboxNow(item), child: const Text('Envoyer')),
        IconButton(tooltip: 'Annuler', icon: const Icon(Icons.close, size: 18), onPressed: () => store.cancelOutbox(item)),
      ]),
      ),
    );
  }
}
