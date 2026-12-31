import 'package:emoji_picker_flutter/emoji_picker_flutter.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/material.dart';

import '../../core/app.dart';
import 'translate.dart';
import '../common/widgets.dart';
import '../contacts/reach.dart';
import '../emoji/emoji_panel.dart';
import '../contacts/received_contact.dart';
import '../location/location.dart';
import '../location/poll.dart';
import 'checklist.dart';
import 'collapsible.dart';
import 'chat_background.dart';
import 'link_preview.dart';
import 'selectable_message_text.dart';
import '../media/images.dart';
import '../media/open_file.dart';
import '../media/pdf_page.dart';
import '../media/transcribe.dart';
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
  /// Plusieurs photos envoyées d'affilée (de la plus ancienne à celle-ci) : affichées en pile.
  final List<Msg>? photoGroup;
  /// Sous mon dernier message : « Envoyé » ou « Lu · 11:05 ».
  final String? status;
  /// Groupes : couleur propre à la personne qui écrit (sinon celle du réseau).
  final Color? personColor;
  final VoidCallback? onSenderTap;
  /// Toucher l'aperçu du message cité : remonter jusqu'à lui.
  final VoidCallback? onReplyTap;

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
    this.photoGroup,
    this.status,
    this.personColor,
    this.onSenderTap,
    this.onReplyTap,
  });

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final mine = msg.mine;
    final accent = mine ? myColor(network) : network.color;
    final other = personColor ?? network.color;
    // sur un fond de conversation, les bulles reçues (transparentes sinon) deviennent opaques
    final tint = mine ? accent : other.withValues(alpha: dark ? 0.25 : 0.13);
    final bg = OnBackground.of(context) ? Color.alphaBlend(tint, Theme.of(context).scaffoldBackgroundColor) : tint;
    final fg = mine ? Colors.white : Theme.of(context).colorScheme.onSurface;
    final screenW = MediaQuery.of(context).size.width;
    final maxW = (screenW * 0.78).clamp(0.0, 520.0);
    final reactions = room.reactionsFor(msg.eventId);
    // sondage en texte : les réactions 1️⃣ 2️⃣… sont les votes, comptés dans le sondage
    if (msg.preview?['pollA'] == null && PollChoices.isPoll(msg)) reactions.removeWhere((k, _) => AppStore.keycaps.contains(k));
    final reply = msg.replyTo == null ? null : room.findMsg(msg.replyTo!);
    // message qui n'est qu'un lien vers une vidéo (partage de Reel, YouTube…) : grande vignette, sans bulle
    final given = LinkPreview.fromMap(msg.preview);
    final link = msg.deleted || msg.mxc != null ? null : (given?.url ?? firstUrl(msg.body));
    // le texte n'apporte rien de plus que l'aperçu (juste le lien, ou titre + lien) : on n'affiche que la vignette
    final rest = link == null ? '' : msg.body.replaceAll(link, '').replaceAll(given?.title ?? '\u0000', '').trim();
    // vidéo partagée (avec éventuellement une phrase) : tout passe sur la vignette, comme dans Messenger
    final videoOnly = link != null && rest.length <= 200 && isVideoLink(link);
    final isVideoFile = msg.msgtype == 'm.video' && msg.mxc != null && !msg.deleted;
    final isMedia = (msg.isImage && msg.mxc != null && !msg.deleted) || videoOnly || isVideoFile;

    // publication, annonce ou vidéo partagée depuis Facebook (Messenger) : carte comme dans Messenger,
    // et ce que la personne a écrit dans sa propre bulle juste en dessous
    final shareUrl = sharedUrlOf(msg);
    final shareText = shareUrl == null ? null : sharedTextOf(msg, shareUrl);
    Widget withTextBelow(Widget top, String? text) {
      if (text == null || text.isEmpty) return top;
      return Column(crossAxisAlignment: mine ? CrossAxisAlignment.end : CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        top,
        const SizedBox(height: 3),
        ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxW.toDouble()),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(16)),
            child: SelectableMessageText(onMenu: onLongPress, color: fg, TextSpan(style: TextStyle(color: fg, fontSize: 15.5, height: 1.3), children: [
              for (final (s, isLink) in splitLinks(text))
                isLink
                    ? TextSpan(
                        text: s,
                        style: const TextStyle(decoration: TextDecoration.underline),
                        recognizer: TapGestureRecognizer()..onTap = () => openUrl(context, Uri.parse(s)),
                      )
                    : TextSpan(text: s),
            ])),
          ),
        ),
      ]);
    }

    Widget content;
    if (shareUrl != null && msg.isImage) {
      content = withTextBelow(SharedPostCard(msg: msg, url: shareUrl, maxWidth: maxW.toDouble() - 60), shareText);
    } else if (shareUrl != null) {
      // vidéo partagée : ▶ = la lire dans l'appli (la passerelle a amené la vidéo) ; bandeau du titre = Facebook
      content = withTextBelow(
          SharedPostCard(msg: msg, url: shareUrl, maxWidth: maxW.toDouble() - 60, onPlay: () => openFileMsg(context, msg)),
          shareText);
    } else if (videoOnly) {
      content = LinkPreview(url: link, fg: fg, maxWidth: maxW.toDouble() - 60, alone: true, given: given, caption: rest);
    } else if (isVideoFile) {
      // vidéo reçue (Reel, vidéo WhatsApp…) : vignette façon Messenger ; toucher = la regarder dans l'appli
      content = VideoCard(
        url: msg.mxc!,
        info: LinkInfo(msg.mxc!, title: msg.caption, image: msg.thumb, video: true),
        loading: false,
        maxWidth: maxW.toDouble() - 60,
        share: false,
        mime: msg.mimetype,
        aspect: (msg.width ?? 0) > 0 && (msg.height ?? 0) > 0 ? msg.width! / msg.height! : null,
        // toucher : lue dans l'appli (téléphone, PC) ; format rare ou web : « Ouvrir avec… » / téléchargement
        onTap: () => openFileMsg(context, msg),
      );
    } else if (isMedia) {
      final group = photoGroup != null && photoGroup!.length > 1 ? photoGroup! : [msg];
      content = PhotoPile(photos: group, maxWidth: maxW.toDouble(), fallbackColor: fg);
      final cap = group.length == 1 ? msg.caption : null;
      if (cap != null && cap.isNotEmpty) {
        // légende de la photo (WhatsApp, Messenger… ou envoyée d'ici), dans une petite bulle sous l'image
        content = Column(
            crossAxisAlignment: mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              content,
              const SizedBox(height: 3),
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: maxW.toDouble()),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                  decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(16)),
                  child: SelectableMessageText(onMenu: onLongPress, color: fg, TextSpan(text: cap, style: TextStyle(color: fg, fontSize: 15.5, height: 1.3))),
                ),
              ),
            ]);
      }
    } else if (msg.isAudio && msg.mxc != null && !msg.deleted) {
      content = Transcripts.available
          ? Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              VoicePlayer(msg: msg, color: accent, textColor: fg),
              VoiceTranscript(msg: msg, color: fg),
            ])
          : VoicePlayer(msg: msg, color: accent, textColor: fg);
    } else if (msg.msgtype == 'm.file' && msg.mxc != null && !msg.deleted &&
        ((msg.mimetype ?? '').contains('vcard') || msg.body.toLowerCase().endsWith('.vcf'))) {
      // fiche contact reçue : proposer de l'ajouter
      content = VcardChip(mxc: msg.mxc!, fg: fg);
    } else if ((msg.msgtype == 'm.file' || msg.msgtype == 'm.video') && msg.mxc != null && !msg.deleted) {
      final name = msg.body.replaceFirst(RegExp(r'^(📎|🎬)\s*'), '');
      final pdf = isPdf(msg);
      content = InkWell(
        // PDF, images, textes : lus dans l'appli ; le reste : « Ouvrir avec… », partager ou enregistrer
        onTap: () => openFileMsg(context, msg),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(
              pdf
                  ? Icons.picture_as_pdf_outlined
                  : msg.msgtype == 'm.video'
                      ? Icons.movie_outlined
                      : Icons.insert_drive_file_outlined,
              color: fg),
          const SizedBox(width: 8),
          Flexible(child: Text(name, style: TextStyle(color: fg, fontSize: 15.5, fontWeight: FontWeight.w500))),
          if (pdf)
            ...[const SizedBox(width: 8), Icon(Icons.visibility_outlined, size: 18, color: fg.withValues(alpha: 0.8))]
          else
            ...[const SizedBox(width: 8), Icon(Icons.open_in_new_rounded, size: 18, color: fg.withValues(alpha: 0.8))],
        ]),
      );
      if (msg.caption != null && msg.msgtype == 'm.file') {
        content = Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          content,
          const SizedBox(height: 6),
          SelectableMessageText(onMenu: onLongPress, color: fg, TextSpan(text: msg.caption!, style: TextStyle(color: fg, fontSize: 15.5, height: 1.3))),
        ]);
      }
    } else if (msg.msgtype == 'm.location' && msg.preview?['geo'] != null && !msg.deleted) {
      // position (WhatsApp, Telegram, Signal…) : toucher ouvre la carte
      content = LocationChip(geo: msg.preview!['geo']!, fg: fg);
    } else if (!msg.deleted && msg.msgtype == 'm.text' && parseChecklist(msg.body) != null) {
      // liste à cocher (envoyée d'ici ou reçue) : de vraies cases, cochables d'un doigt
      content = ChecklistCard(msg: msg, data: parseChecklist(msg.body)!, fg: fg);
      if (_long(msg.body)) content = CollapsibleBox(key: ValueKey('c-${msg.eventId}'), color: fg, inline: true, child: content);
    } else if (PollChoices.isPoll(msg) && !msg.deleted) {
      // sondage : la question et les choix, toucher un choix = voter
      content = PollChoices(msg: msg, fg: fg);
    } else if (msg.pending && msg.mxc == null && (msg.isImage || msg.msgtype == 'm.video' || msg.msgtype == 'm.file')) {
      // envoi en cours (gros fichiers : avancement en pour cent)
      final p = msg.progress;
      final what = msg.isImage ? 'la photo' : (msg.msgtype == 'm.video' ? 'la vidéo' : 'du fichier');
      content = Row(mainAxisSize: MainAxisSize.min, children: [
        SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(strokeWidth: 2.2, color: fg, value: p != null && p > 0 ? p : null)),
        const SizedBox(width: 8),
        Text(
            msg.preparing
                ? 'Préparation de $what…${p != null && p > 0 ? ' ${(p * 100).round()} %' : ''}'
                : p != null && p > 0 && p < 1
                    ? 'Envoi de $what… ${(p * 100).round()} %'
                    : 'Envoi de $what…',
            style: TextStyle(color: fg, fontFeatures: const [FontFeature.tabularFigures()])),
      ]);
    } else {
      // Texte : appui long sur un mot = sélection, à côté = menu ; liens touchables + aperçu.
      // Emojis seuls ou message supprimé : rien à sélectionner, l'appui long ouvre toujours le menu.
      final parts = msg.deleted ? [(msg.body, false)] : splitLinks(msg.body);
      final style = TextStyle(
        color: fg,
        fontSize: _emojiOnly(msg.body) ? 38 : 15.5,
        height: 1.3,
        fontStyle: msg.deleted || msg.msgtype == 'm.notice' ? FontStyle.italic : null,
      );
      final url = link;
      content = Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        SelectableMessageText(onMenu: onLongPress, enabled: !msg.deleted && !_emojiOnly(msg.body), color: fg, TextSpan(style: style, children: [
          for (final (s, link) in parts)
            link
                ? TextSpan(
                    text: s,
                    style: const TextStyle(decoration: TextDecoration.underline),
                    recognizer: TapGestureRecognizer()..onTap = () => openUrl(context, Uri.parse(s)),
                  )
                : (msg.deleted ? TextSpan(text: s) : TextSpan(children: phoneSpans(context, s))),
        ])),
        if (Translate.available && translatable(msg) != null)
          TranslateLine(key: ValueKey('t-${msg.eventId}-${msg.edited}'), msg: msg, color: fg),
        if (url != null) LinkPreview(url: url, fg: fg, maxWidth: maxW.toDouble() - 24, given: given),
      ]);
      // très long message : réduit au tiers de l'écran, « Tout afficher »
      if (!msg.deleted && _long(msg.body)) content = CollapsibleBox(key: ValueKey('c-${msg.eventId}'), color: fg, inline: true, child: content);
    }

    final meta = Row(mainAxisSize: MainAxisSize.min, children: [
      if (store.isStarred(msg.eventId))
        Padding(padding: const EdgeInsets.only(right: 3), child: Icon(Icons.star_rounded, size: 12, color: fg.withValues(alpha: 0.8))),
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
        border: mine || isMedia ? null : Border(left: BorderSide(color: other, width: 3)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        if (senderName != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 2),
            child: GestureDetector(
              onTap: onSenderTap,
              child: Text(senderName!, style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: mine ? fg : other)),
            ),
          ),
        if (msg.replyTo != null)
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onReplyTap,
            child: _ReplyQuote(reply: reply, room: room, fg: fg, accent: mine ? Colors.white : other),
          ),
        content,
        const SizedBox(height: 2),
        if (isMedia) Padding(padding: const EdgeInsets.only(right: 6, top: 2), child: OnBackground.pill(context, meta)) else meta,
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
              child: OnBackground.pill(context, NetworkBadge(network, small: true)),
            ),
          SwipeToReply(
            onReply: msg.deleted || msg.pending ? null : onSwipeReply,
            child: _HoverReact(
              mine: mine,
              onTap: msg.deleted || msg.pending ? null : onLongPress,
              child: BubbleGestures(
                onLongPress: onLongPress,
                onDoubleTap: onDoubleTap,
                child: bubble,
              ),
            ),
          ),
          if (status != null && !msg.failed)
            Padding(
              padding: const EdgeInsets.only(top: 2, right: 6, left: 6),
              child: OnBackground.pill(context, Text(status!,
                  style: TextStyle(fontSize: 11.5, color: Theme.of(context).colorScheme.onSurfaceVariant, fontWeight: FontWeight.w500))),
            ),
          if (msg.failed)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: OnBackground.pill(context, Wrap(spacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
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
              ])),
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
                    // appui : voir qui a réagi (on ne rajoute plus sa propre réaction par mégarde)
                    onTap: () => showReactors(context, room, msg, e.key),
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

/// PC et web : au survol d'un message, un petit bouton 🙂 à côté de la bulle ouvre réactions et actions.
class _HoverReact extends StatefulWidget {
  final bool mine;
  final VoidCallback? onTap;
  final Widget child;
  const _HoverReact({required this.mine, required this.onTap, required this.child});
  @override
  State<_HoverReact> createState() => _HoverReactState();
}

class _HoverReactState extends State<_HoverReact> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    // souris : PC, ou navigateur sur grand écran (sur un téléphone, l'appui long suffit et garde toute la largeur)
    final pointer = const {TargetPlatform.windows, TargetPlatform.linux, TargetPlatform.macOS}.contains(defaultTargetPlatform) ||
        (kIsWeb && MediaQuery.sizeOf(context).width >= 600);
    if (widget.onTap == null || !pointer) return widget.child;
    final button = AnimatedOpacity(
      opacity: _hover ? 1 : 0,
      duration: const Duration(milliseconds: 120),
      child: IconButton(
        tooltip: 'Réagir',
        visualDensity: VisualDensity.compact,
        iconSize: 20,
        onPressed: _hover ? widget.onTap : null,
        icon: Icon(Icons.add_reaction_outlined, color: Theme.of(context).colorScheme.onSurfaceVariant),
      ),
    );
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.center, children: [
        if (widget.mine) button,
        Flexible(child: widget.child),
        if (!widget.mine) button,
      ]),
    );
  }
}

/// Fenêtre « Qui a réagi » : un filtre par emoji (ou Tous), la liste des personnes,
/// toucher sa propre ligne la retire, et « Réagis aussi avec : » suivi d'un choix d'emojis.
Future<void> showReactors(BuildContext context, RoomInfo room, Msg msg, String? initial) {
  Map<String, Map<String, String>> current() {
    final r = room.reactionsFor(msg.eventId);
    if (msg.preview?['pollA'] == null && PollChoices.isPoll(msg)) r.removeWhere((k, _) => AppStore.keycaps.contains(k));
    return r;
  }

  String? filter = initial;
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (ctx) => StatefulBuilder(builder: (ctx, setSheet) {
      final all = current();
      if (filter != null && !all.containsKey(filter)) filter = null;
      final total = all.values.fold<int>(0, (n, m) => n + m.length);
      // (personne, emoji) : moi d'abord, puis par nom
      final rows = <(String, String)>[
        for (final e in all.entries)
          if (filter == null || e.key == filter)
            for (final u in e.value.keys) (u, e.key),
      ]..sort((a, b) {
          final am = a.$1 == store.myUserId, bm = b.$1 == store.myUserId;
          if (am != bm) return am ? -1 : 1;
          return AppStore.normalize(store.senderName(room, a.$1)).compareTo(AppStore.normalize(store.senderName(room, b.$1)));
        });
      final scheme = Theme.of(ctx).colorScheme;
      Widget pill(String label, String? key) => Padding(
            padding: const EdgeInsets.only(right: 6),
            child: ChoiceChip(
              label: Text(label, style: const TextStyle(fontSize: 15)),
              selected: filter == key,
              showCheckmark: false,
              onSelected: (_) => setSheet(() => filter = key),
            ),
          );
      return SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.7),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text('Réactions', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
            ),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(children: [
                pill('Tous $total', null),
                for (final e in all.entries) pill('${e.key} ${e.value.length}', e.key),
              ]),
            ),
            const SizedBox(height: 4),
            Flexible(
              child: rows.isEmpty
                  ? const Padding(padding: EdgeInsets.all(24), child: Text('Plus aucune réaction.', textAlign: TextAlign.center))
                  : ListView(shrinkWrap: true, children: [
                      for (final (u, emoji) in rows)
                        ListTile(
                          leading: PlainAvatar(name: store.senderName(room, u), mxc: room.memberAvatars[u], radius: 20),
                          title: Text(store.senderName(room, u)),
                          subtitle: u == store.myUserId
                              ? Text('Toucher pour retirer', style: TextStyle(color: scheme.onSurfaceVariant))
                              : null,
                          trailing: Text(emoji, style: const TextStyle(fontSize: 24)),
                          onTap: u == store.myUserId
                              ? () {
                                  store.toggleReaction(msg, emoji);
                                  Navigator.pop(ctx);
                                }
                              : null,
                        ),
                    ]),
            ),
            // « Réagis aussi avec : » + choix : les réactions déjà là d'abord, puis les habituelles, et ➕ pour tout le reste.
            // Une réaction déjà mise par moi est surlignée : la toucher la retire.
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 10, 8, 8),
              child: Row(children: [
                Text('Réagis aussi avec :', style: TextStyle(fontSize: 15, color: scheme.onSurfaceVariant)),
                const SizedBox(width: 6),
                Expanded(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(children: [
                      for (final e in {if (filter != null) filter!, ...all.keys, ...quickReactions})
                        InkWell(
                          borderRadius: BorderRadius.circular(22),
                          onTap: () {
                            store.toggleReaction(msg, e);
                            Navigator.pop(ctx);
                          },
                          child: Container(
                            padding: const EdgeInsets.all(6),
                            decoration: (all[e]?.containsKey(store.myUserId) ?? false)
                                ? BoxDecoration(color: scheme.primary.withValues(alpha: 0.25), shape: BoxShape.circle)
                                : null,
                            child: Text(e, style: const TextStyle(fontSize: 26)),
                          ),
                        ),
                      IconButton(
                        tooltip: 'Autre emoji',
                        icon: const Icon(Icons.add_reaction_outlined),
                        onPressed: () async {
                          final e = await _pickAnyEmoji(ctx);
                          if (e == null) return;
                          store.toggleReaction(msg, e);
                          if (ctx.mounted) Navigator.pop(ctx);
                        },
                      ),
                    ]),
                  ),
                ),
              ]),
            ),
          ]),
        ),
      );
    }),
  );
}

/// Tous les emojis, pour réagir avec n'importe lequel.
Future<String?> _pickAnyEmoji(BuildContext context) {
  final scheme = Theme.of(context).colorScheme;
  final bg = scheme.brightness == Brightness.dark ? scheme.surfaceContainerHigh : scheme.surface;
  return showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: SizedBox(
        height: 340,
        child: EmojiPicker(
          onEmojiSelected: (_, emoji) => Navigator.pop(ctx, emoji.emoji),
          config: Config(
            height: 340,
            locale: const Locale('fr'),
            emojiViewConfig: EmojiViewConfig(columns: 8, emojiSizeMax: 28, backgroundColor: bg),
            categoryViewConfig: CategoryViewConfig(backgroundColor: bg, indicatorColor: scheme.primary, iconColorSelected: scheme.primary),
            bottomActionBarConfig: const BottomActionBarConfig(enabled: false),
          ),
        ),
      ),
    ),
  );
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
    return RawGestureDetector(
      behavior: HitTestBehavior.translucent,
      gestures: {
        BubbleSwipe: GestureRecognizerFactoryWithHandlers<BubbleSwipe>(BubbleSwipe.new, (r) {
          r
            ..onStart = ((_) => _back.stop())
            ..onUpdate = (d) {
              setState(() => _dx = (_dx + d.delta.dx).clamp(-_max, _max));
              final armed = _dx.abs() >= _trigger;
              if (armed && !_armed) HapticFeedback.selectionClick();
              _armed = armed;
            }
            ..onEnd = (_) {
              if (_armed) widget.onReply!();
              _armed = false;
              _from = _dx;
              _back.forward(from: 0);
            };
        }),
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

/// Photo(s) d'un message : grande miniature proportionnée ; plusieurs photos d'affilée = pile décalée « +N ».
class PhotoPile extends StatelessWidget {
  final List<Msg> photos; // de la plus ancienne à la plus récente
  final double maxWidth;
  final Color fallbackColor;
  const PhotoPile({super.key, required this.photos, required this.maxWidth, required this.fallbackColor});

  static Size sizeFor(Msg m, double w) {
    final ratio = (m.width != null && m.height != null && m.width! > 0 && m.height! > 0) ? m.height! / m.width! : 0.75;
    final h = (w * ratio).clamp(w * 0.45, w * 1.35);
    return Size(w, h);
  }

  @override
  Widget build(BuildContext context) {
    final top = photos.last;
    final multi = photos.length > 1;
    final pad = multi ? 14.0 : 0.0; // place pour les photos décalées derrière
    final w = (maxWidth - 6 - pad).clamp(160.0, 420.0);
    final size = sizeFor(top, w);
    final gif = top.mimetype == 'image/gif';
    // une seule photo sans dimensions connues (certains réseaux ne les donnent pas) : hauteur naturelle, rien n'est recadré
    if (!multi && (top.width == null || top.height == null)) {
      return GestureDetector(
        onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => GalleryPage(mxcs: [top.mxc!]))),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: w, maxHeight: w * 1.35, minWidth: 120, minHeight: 80),
            child: MxcImage(top.mxc!, scaled: !gif, fit: BoxFit.contain, width: w,
                fallback: SizedBox(width: w, height: w * 0.6, child: Center(child: Icon(Icons.broken_image_outlined, color: fallbackColor)))),
          ),
        ),
      );
    }
    Widget card(Msg m, {double angle = 0, Offset offset = Offset.zero, bool shadow = false}) => Transform.translate(
          offset: offset,
          child: Transform.rotate(
            angle: angle,
            child: Container(
              width: size.width,
              height: size.height,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                color: Theme.of(context).colorScheme.surfaceContainerHighest,
                boxShadow: shadow ? [BoxShadow(color: Colors.black.withValues(alpha: 0.18), blurRadius: 6, offset: const Offset(0, 2))] : null,
              ),
              clipBehavior: Clip.antiAlias,
              child: MxcImage(m.mxc!, scaled: m.mimetype != 'image/gif', fit: BoxFit.cover,
                  width: size.width, height: size.height,
                  fallback: Center(child: Icon(Icons.broken_image_outlined, color: fallbackColor))),
            ),
          ),
        );
    return GestureDetector(
      onTap: () => Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => GalleryPage(mxcs: [for (final p in photos) p.mxc!], initial: photos.length - 1))),
      child: SizedBox(
        width: size.width + pad,
        height: size.height + pad,
        child: Stack(clipBehavior: Clip.none, children: [
          if (photos.length > 2) Positioned(left: pad, top: 0, child: card(photos[photos.length - 3], angle: 0.06, shadow: true)),
          if (multi) Positioned(left: pad / 2, top: pad / 2, child: card(photos[photos.length - 2], angle: -0.04, shadow: true)),
          Positioned(left: 0, top: pad, child: card(top, shadow: multi)),
          if (multi)
            Positioned(
              right: pad + 10,
              bottom: 10,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.6), borderRadius: BorderRadius.circular(14)),
                child: Text('+${photos.length - 1}',
                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 15)),
              ),
            ),
          if (gif)
            Positioned(
              left: 8,
              top: pad + 8,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.55), borderRadius: BorderRadius.circular(6)),
                child: const Text('GIF', style: TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold)),
              ),
            ),
        ]),
      ),
    );
  }
}

/// Assez long pour risquer de dépasser un tiers de l'écran (mesuré ensuite pour de bon).
bool _long(String body) => body.length > 350 || '\n'.allMatches(body).length > 9;
