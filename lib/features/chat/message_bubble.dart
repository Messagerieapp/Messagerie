import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/material.dart';

import '../../core/app.dart';
import '../common/widgets.dart';
import '../contacts/reach.dart';
import 'link_preview.dart';
import '../media/images.dart';
import '../media/save.dart';
import '../media/voice.dart';

class MessageBubble extends StatelessWidget {
  final Msg msg;
  final RoomInfo room;
  final Network network;
  final String? senderName;
  final bool showNetworkLabel;
  final VoidCallback? onLongPress;
  final VoidCallback? onDoubleTap;
  final VoidCallback? onSwipeReply;
  final VoidCallback? onResendVia; // message non parti : l'envoyer par un autre réseau

  const MessageBubble({
    super.key,
    required this.msg,
    required this.room,
    required this.network,
    this.senderName,
    this.showNetworkLabel = false,
    this.onLongPress,
    this.onDoubleTap,
    this.onSwipeReply,
    this.onResendVia,
  });

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final mine = msg.mine;
    final accent = mine ? myColor(network) : network.color;
    final bg = mine ? accent : network.color.withValues(alpha: dark ? 0.25 : 0.13);
    final fg = mine ? Colors.white : Theme.of(context).colorScheme.onSurface;
    final screenW = MediaQuery.of(context).size.width;
    final maxW = (screenW * 0.78).clamp(0.0, 520.0);
    final reactions = room.reactionsFor(msg.eventId);
    final reply = msg.replyTo == null ? null : room.findMsg(msg.replyTo!);
    final isMedia = (msg.isImage && msg.mxc != null && !msg.deleted);

    Widget content;
    if (isMedia) {
      final gif = msg.mimetype == 'image/gif';
      content = GestureDetector(
        onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ImageViewerPage(mxc: msg.mxc!))),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: maxW.toDouble(), maxHeight: 320),
            child: MxcImage(msg.mxc!, thumbSize: gif ? null : 640, fit: BoxFit.cover, width: 240,
                fallback: Text(msg.body, style: TextStyle(color: fg))),
          ),
        ),
      );
    } else if (msg.isAudio && msg.mxc != null && !msg.deleted) {
      content = VoicePlayer(msg: msg, color: accent, textColor: fg);
    } else if ((msg.msgtype == 'm.file' || msg.msgtype == 'm.video') && msg.mxc != null && !msg.deleted) {
      final name = msg.body.replaceFirst(RegExp(r'^(📎|🎬)\s*'), '');
      content = InkWell(
        onTap: kIsWeb ? null : () => saveMedia(context, msg.mxc!, name.contains('.') ? name : '$name.mp4'),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(msg.msgtype == 'm.video' ? Icons.movie_outlined : Icons.insert_drive_file_outlined, color: fg),
          const SizedBox(width: 8),
          Flexible(child: Text(name, style: TextStyle(color: fg, fontSize: 15.5, fontWeight: FontWeight.w500))),
          if (!kIsWeb) ...[const SizedBox(width: 8), Icon(Icons.download_rounded, size: 18, color: fg.withValues(alpha: 0.8))],
        ]),
      );
    } else if (msg.pending && msg.isImage) {
      content = Row(mainAxisSize: MainAxisSize.min, children: [
        SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: fg)),
        const SizedBox(width: 8),
        Text('Envoi de la photo…', style: TextStyle(color: fg)),
      ]);
    } else {
      // Texte simple (pas de sélection : l'appui long reste pour les réactions), liens touchables + aperçu.
      final parts = msg.deleted ? [(msg.body, false)] : splitLinks(msg.body);
      final style = TextStyle(
        color: fg,
        fontSize: _emojiOnly(msg.body) ? 38 : 15.5,
        height: 1.3,
        fontStyle: msg.deleted || msg.msgtype == 'm.notice' ? FontStyle.italic : null,
      );
      final url = msg.deleted ? null : firstUrl(msg.body);
      content = Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Text.rich(TextSpan(style: style, children: [
          for (final (s, link) in parts)
            link
                ? TextSpan(
                    text: s,
                    style: const TextStyle(decoration: TextDecoration.underline),
                    recognizer: TapGestureRecognizer()..onTap = () => openUrl(context, Uri.parse(s)),
                  )
                : TextSpan(text: s),
        ])),
        if (url != null) LinkPreview(url: url, fg: fg, maxWidth: maxW.toDouble() - 24),
      ]);
    }

    final meta = Row(mainAxisSize: MainAxisSize.min, children: [
      if (msg.edited) Text('modifié · ', style: TextStyle(fontSize: 10, color: fg.withValues(alpha: 0.7))),
      Text(formatTime(msg.ts), style: TextStyle(fontSize: 10, color: fg.withValues(alpha: 0.7))),
      if (mine) ...[
        const SizedBox(width: 4),
        if (!msg.failed)
          Icon(msg.pending ? Icons.schedule : Icons.done_rounded, size: 13, color: fg.withValues(alpha: 0.8)),
      ],
    ]);

    final bubble = Container(
      constraints: BoxConstraints(maxWidth: maxW.toDouble()),
      margin: const EdgeInsets.symmetric(vertical: 1.5),
      padding: isMedia ? const EdgeInsets.all(3) : const EdgeInsets.fromLTRB(12, 8, 12, 6),
      decoration: BoxDecoration(
        color: isMedia ? Colors.transparent : bg,
        borderRadius: BorderRadius.only(
          topLeft: const Radius.circular(20),
          topRight: const Radius.circular(20),
          bottomLeft: Radius.circular(mine ? 20 : 6),
          bottomRight: Radius.circular(mine ? 6 : 20),
        ),
        border: mine || isMedia ? null : Border(left: BorderSide(color: network.color, width: 3)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        if (senderName != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 2),
            child: Text(senderName!, style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: network.color)),
          ),
        if (msg.replyTo != null) _ReplyQuote(reply: reply, room: room, fg: fg, accent: mine ? Colors.white : network.color),
        content,
        const SizedBox(height: 2),
        if (isMedia) Padding(padding: const EdgeInsets.only(right: 6, top: 2), child: DefaultTextStyle.merge(child: meta)) else meta,
      ]),
    );

    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Column(
        crossAxisAlignment: mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          if (showNetworkLabel)
            Padding(
              padding: const EdgeInsets.only(top: 8, bottom: 2, left: 8, right: 8),
              child: NetworkBadge(network, small: true),
            ),
          SwipeToReply(
            onReply: msg.deleted || msg.pending ? null : onSwipeReply,
            child: GestureDetector(
              onLongPress: onLongPress,
              onDoubleTap: onDoubleTap,
              onSecondaryTap: onLongPress, // clic droit sur PC
              child: bubble,
            ),
          ),
          if (msg.failed)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Wrap(spacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
                Icon(Icons.error_outline, size: 16, color: Theme.of(context).colorScheme.error),
                Text('Non envoyé', style: TextStyle(color: Theme.of(context).colorScheme.error, fontSize: 12)),
                ActionChip(
                  visualDensity: VisualDensity.compact,
                  avatar: const Icon(Icons.refresh, size: 16),
                  label: const Text('Réessayer'),
                  onPressed: () => store.retry(msg),
                ),
                if (onResendVia != null)
                  ActionChip(
                    visualDensity: VisualDensity.compact,
                    avatar: const Icon(Icons.swap_horiz, size: 16),
                    label: const Text('Autre réseau'),
                    onPressed: onResendVia,
                  ),
              ]),
            ),
          if (reactions.isNotEmpty)
            Transform.translate(
              offset: const Offset(0, -4),
              child: Wrap(spacing: 4, children: [
                for (final e in reactions.entries)
                  _ReactionChip(
                    emoji: e.key,
                    count: e.value.length,
                    mine: e.value.containsKey(store.myUserId),
                    color: accent,
                    onTap: () => store.toggleReaction(msg, e.key),
                  ),
              ]),
            ),
        ],
      ),
    );
  }

  static bool _emojiOnly(String s) {
    final t = s.trim();
    if (t.isEmpty || t.runes.length > 8) return false;
    return !RegExp(r'[A-Za-z0-9À-ÿ]').hasMatch(t) && t.runes.every((r) => r > 0x2000 || r == 0x20 || r == 0xFE0F);
  }
}

class _ReplyQuote extends StatelessWidget {
  final Msg? reply;
  final RoomInfo room;
  final Color fg;
  final Color accent;
  const _ReplyQuote({required this.reply, required this.room, required this.fg, required this.accent});
  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
      decoration: BoxDecoration(
        color: fg.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(8),
        border: Border(left: BorderSide(color: accent, width: 3)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Text(reply == null ? 'Message' : store.senderName(room, reply!.sender),
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: fg.withValues(alpha: 0.9))),
        Text(reply?.body ?? 'Message plus ancien',
            maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: fg.withValues(alpha: 0.8))),
      ]),
    );
  }
}

class _ReactionChip extends StatelessWidget {
  final String emoji;
  final int count;
  final bool mine;
  final Color color;
  final VoidCallback onTap;
  const _ReactionChip(
      {required this.emoji, required this.count, required this.mine, required this.color, required this.onTap});
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
        decoration: BoxDecoration(
          color: mine ? color.withValues(alpha: 0.2) : scheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: mine ? color : scheme.surface, width: 1.5),
        ),
        child: Text(count > 1 ? '$emoji $count' : emoji, style: const TextStyle(fontSize: 14)),
      ),
    );
  }
}


/// Glisser un message vers la droite ou la gauche pour y répondre (comme sur WhatsApp / Messenger).
class SwipeToReply extends StatefulWidget {
  final Widget child;
  final VoidCallback? onReply;
  const SwipeToReply({super.key, required this.child, this.onReply});
  @override
  State<SwipeToReply> createState() => _SwipeToReplyState();
}

class _SwipeToReplyState extends State<SwipeToReply> with SingleTickerProviderStateMixin {
  static const _trigger = 56.0;
  static const _max = 80.0;
  double _dx = 0;
  bool _armed = false;
  late final AnimationController _back = AnimationController(vsync: this, duration: const Duration(milliseconds: 180))
    ..addListener(() => setState(() => _dx = _from * (1 - Curves.easeOut.transform(_back.value))));
  double _from = 0;

  @override
  void dispose() {
    _back.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.onReply == null) return widget.child;
    final progress = (_dx.abs() / _trigger).clamp(0.0, 1.0);
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragStart: (_) => _back.stop(),
      onHorizontalDragUpdate: (d) {
        setState(() => _dx = (_dx + d.delta.dx).clamp(-_max, _max));
        final armed = _dx.abs() >= _trigger;
        if (armed && !_armed) HapticFeedback.selectionClick();
        _armed = armed;
      },
      onHorizontalDragEnd: (_) {
        if (_armed) widget.onReply!();
        _armed = false;
        _from = _dx;
        _back.forward(from: 0);
      },
      child: Stack(clipBehavior: Clip.none, alignment: Alignment.center, children: [
        if (_dx != 0)
          Positioned(
            left: _dx > 0 ? 4 : null,
            right: _dx < 0 ? 4 : null,
            child: Opacity(
              opacity: progress,
              child: Transform.scale(
                scale: 0.6 + 0.4 * progress,
                child: CircleAvatar(
                  radius: 15,
                  backgroundColor: Theme.of(context).colorScheme.surfaceContainerHighest,
                  child: Icon(Icons.reply_rounded, size: 18, color: Theme.of(context).colorScheme.onSurface),
                ),
              ),
            ),
          ),
        Transform.translate(offset: Offset(_dx, 0), child: widget.child),
      ]),
    );
  }
}
