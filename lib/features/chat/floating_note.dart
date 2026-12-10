import 'package:flutter/material.dart';

import '../../core/app.dart';
import '../common/widgets.dart';
import '../media/float_video.dart';
import '../media/open_file.dart';
import '../notifications/notifications.dart' show appNavigatorKey;
import 'checklist.dart';

/// Mini-fenêtre flottante : un message, une liste, une photo ou une vidéo « sorti » de sa conversation,
/// qui reste par-dessus toute l'appli (autre conversation, recherche, réglages…) et, sur Android,
/// par-dessus les autres applis quand on quitte Messagerie (voir floating_overlay.dart).
/// On la déplace du doigt, on l'agrandit / la rapetisse par le coin, on la réduit en pastille.
class FloatingNote {
  static final current = ValueNotifier<Msg?>(null);

  /// Taille choisie à la main (coin), gardée pour la fenêtre par-dessus les autres applis. null = automatique.
  static Size? size;

  /// Taille affichée en ce moment (pour ouvrir la fenêtre par-dessus les autres applis à la même taille).
  static Size? shown;

  static void show(Msg m) {
    if (current.value?.eventId != m.eventId) size = null;
    current.value = m;
    for (final f in showHooks) {
      f(m);
    }
  }

  static void close() => current.value = null;

  /// Android : l'appli est réduite en fenêtre « image dans l'image » (on a quitté l'appli avec une
  /// mini-fenêtre ouverte). Seule la mini-fenêtre est alors dessinée, en plein dans cette fenêtre.
  static final inPip = ValueNotifier<bool>(false);

  /// Android : la fenêtre ne peut pas encore rester par-dessus les autres applis (autorisation manquante).
  /// Un bouton dans sa barre permet alors de l'autoriser à tout moment.
  static final outsideBlocked = ValueNotifier<bool>(false);
  static Future<void> Function()? askOutside;

  /// Appelé à chaque ouverture (ex. : demander une fois l'autorisation « par-dessus les autres applis »).
  static final showHooks = <void Function(Msg)>[];
}

/// Ce que montre la mini-fenêtre.
enum FloatKind { list, text, image, video }

FloatKind floatKindOf(Msg m) {
  if (m.mxc != null) {
    if (m.isImage) return FloatKind.image;
    if (m.msgtype == 'm.video' || openKind(m.body, m.mimetype) == 'video') return FloatKind.video;
    if (openKind(m.body, m.mimetype) == 'image') return FloatKind.image;
  }
  if (m.msgtype == 'm.text' && parseChecklist(m.body) != null) return FloatKind.list;
  return FloatKind.text;
}

/// Peut-on « sortir » ce message en mini-fenêtre ?
bool canFloat(Msg m) {
  if (m.mxc == null) return m.msgtype == 'm.text' || m.msgtype == 'm.emote';
  final k = floatKindOf(m);
  return k == FloatKind.image || k == FloatKind.video;
}

/// Posé au-dessus de toute l'appli (MaterialApp.builder).
class FloatingNoteLayer extends StatefulWidget {
  final Widget child;
  const FloatingNoteLayer({super.key, required this.child});
  @override
  State<FloatingNoteLayer> createState() => _FloatingNoteLayerState();
}

class _FloatingNoteLayerState extends State<FloatingNoteLayer> {
  Offset? _pos; // coin haut-gauche, null = position de départ (en bas à droite)
  bool _mini = false;
  final _cardKey = GlobalKey();
  static const _defaultW = 270.0;
  // même lecteur vidéo dans la carte et dans la fenêtre « image dans l'image » (la lecture continue)
  final Map<String, GlobalKey> _videoKeys = {};
  static const _minW = 170.0;
  static const _minH = 110.0;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Msg?>(
      valueListenable: FloatingNote.current,
      // l'appli reste toujours au même endroit de l'arbre (rien n'est reconstruit quand la fenêtre s'ouvre)
      child: widget.child,
      builder: (context, msg, app) {
        return ValueListenableBuilder<bool>(
          valueListenable: FloatingNote.inPip,
          builder: (context, pip, _) => _layers(context, msg, app!, pip),
        );
      },
    );
  }

  Widget _layers(BuildContext context, Msg? msg, Widget app, bool pip) {
    return Stack(
      children: [
        // « image dans l'image » : l'appli reste en mémoire (rien ne se perd) mais n'est pas dessinée
        Offstage(offstage: pip && msg != null, child: app),
        if (msg != null && pip) Positioned.fill(child: _pipView(context, msg)),
        if (msg != null && !pip)
          // posée au-dessus du Navigator : elle a son propre Overlay (bulles d'aide des boutons, sinon
          // « No Overlay widget found » et une fenêtre grise). Les touches hors de la carte passent à l'appli.
          Positioned.fill(
            child: Overlay.wrap(
              clipBehavior: Clip.none,
              child: LayoutBuilder(
                builder: (context, box) {
                  final size = Size(box.maxWidth, box.maxHeight);
                  final chosen = FloatingNote.size;
                  var w = _mini ? 56.0 : (chosen?.width ?? _defaultW);
                  if (w > size.width - 16) w = size.width - 16;
                  final start = Offset(size.width - w - 12, size.height * 0.40);
                  var p = _pos ?? start;
                  p = Offset(
                    p.dx.clamp(4.0, (size.width - w - 4).clamp(4.0, double.infinity)),
                    p.dy.clamp(MediaQuery.paddingOf(context).top + 4, (size.height - 70).clamp(60.0, double.infinity)),
                  );
                  return Stack(
                    children: [
                      Positioned(
                        left: p.dx,
                        top: p.dy,
                        width: w,
                        child: GestureDetector(
                          onPanUpdate: (d) => setState(() => _pos = p + d.delta),
                          child: _mini ? _bubble(context, msg) : _card(context, msg, size, w),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
      ],
    );
  }

  /// Dans la fenêtre « image dans l'image » d'Android : le contenu seul, en plein.
  Widget _pipView(BuildContext context, Msg msg) {
    final scheme = Theme.of(context).colorScheme;
    final kind = floatKindOf(msg);
    final media = kind == FloatKind.image || kind == FloatKind.video;
    return Material(
      color: media ? Colors.black : scheme.surfaceContainerHigh,
      child: LayoutBuilder(
        builder: (context, box) {
          if (media || box.maxWidth <= 0 || box.maxHeight <= 0)
            return _content(context, msg, box.maxWidth, fixed: true);
          // texte / liste : mis en page comme dans la carte (300 de large) puis réduit pour tenir dans la fenêtre
          const w = 300.0;
          final h = w * box.maxHeight / box.maxWidth;
          return FittedBox(
            fit: BoxFit.contain,
            alignment: Alignment.topCenter,
            child: SizedBox(width: w, height: h, child: _content(context, msg, w, fixed: true)),
          );
        },
      ),
    );
  }

  /// Réduite : une pastille, toucher pour rouvrir.
  Widget _bubble(BuildContext context, Msg msg) {
    final scheme = Theme.of(context).colorScheme;
    final icon = switch (floatKindOf(msg)) {
      FloatKind.list => Icons.checklist_rounded,
      FloatKind.image => Icons.photo_outlined,
      FloatKind.video => Icons.smart_display_outlined,
      FloatKind.text => Icons.sticky_note_2_outlined,
    };
    return Material(
      elevation: 8,
      shape: const CircleBorder(),
      color: scheme.primary,
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: () => setState(() => _mini = false),
        child: SizedBox(width: 56, height: 56, child: Icon(icon, color: scheme.onPrimary)),
      ),
    );
  }

  Widget _card(BuildContext context, Msg msg, Size screen, double w) {
    final scheme = Theme.of(context).colorScheme;
    final room = store.rooms[msg.roomId];
    final from = room == null ? '' : store.contactByKey(store.contactKeyOf(room))?.name ?? '';
    final h = FloatingNote.size?.height;
    final maxH = screen.height * 0.85;
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final header = Container(
          color: scheme.primary.withValues(alpha: 0.12),
          padding: const EdgeInsets.only(left: 10),
          child: Row(
            children: [
              Icon(Icons.drag_indicator_rounded, size: 18, color: scheme.primary),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  from.isEmpty ? 'Message' : from,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12.5, color: scheme.primary, fontWeight: FontWeight.w600),
                ),
              ),
              ValueListenableBuilder<bool>(
                valueListenable: FloatingNote.outsideBlocked,
                builder: (context, blocked, _) => !blocked || FloatingNote.askOutside == null
                    ? const SizedBox.shrink()
                    : IconButton(
                        tooltip: 'Garder aussi par-dessus les autres applis',
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.picture_in_picture_alt_rounded, size: 18),
                        onPressed: () => FloatingNote.askOutside?.call(),
                      ),
              ),
              IconButton(
                tooltip: 'Réduire en pastille',
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.remove_rounded, size: 18),
                onPressed: () => setState(() => _mini = true),
              ),
              IconButton(
                tooltip: 'Fermer',
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.close_rounded, size: 18),
                onPressed: () => setState(() {
                  _mini = false;
                  FloatingNote.close();
                }),
              ),
            ],
          ),
        );
        final body = _content(context, msg, w, fixed: h != null);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          final s = _cardKey.currentContext?.size;
          if (s != null) FloatingNote.shown = s;
        });
        return Stack(
          clipBehavior: Clip.none,
          children: [
            Material(
              key: _cardKey,
              elevation: 10,
              borderRadius: BorderRadius.circular(18),
              color: scheme.surfaceContainerHigh,
              clipBehavior: Clip.antiAlias,
              child: h != null
                  ? SizedBox(
                      height: h.clamp(_minH, maxH),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          header,
                          Expanded(child: body),
                        ],
                      ),
                    )
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        header,
                        ConstrainedBox(
                          constraints: BoxConstraints(maxHeight: screen.height * 0.45),
                          child: body,
                        ),
                      ],
                    ),
            ),
            // coin pour agrandir / rapetisser
            Positioned(
              right: 0,
              bottom: 0,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onPanUpdate: (d) => setState(() {
                  final cur = FloatingNote.size ?? _cardKey.currentContext?.size ?? Size(w, 200);
                  FloatingNote.size = Size(
                    (cur.width + d.delta.dx).clamp(_minW, screen.width - 8),
                    (cur.height + d.delta.dy).clamp(_minH, maxH),
                  );
                }),
                onDoubleTap: () => setState(() => FloatingNote.size = null), // taille automatique
                child: Container(
                  width: 30,
                  height: 30,
                  alignment: Alignment.bottomRight,
                  padding: const EdgeInsets.all(5),
                  child: Icon(Icons.open_in_full_rounded, size: 15, color: scheme.primary.withValues(alpha: 0.75)),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _content(BuildContext context, Msg msg, double w, {required bool fixed}) {
    final scheme = Theme.of(context).colorScheme;
    final fg = scheme.onSurface;
    switch (floatKindOf(msg)) {
      case FloatKind.image:
        final img = InteractiveViewer(maxScale: 5, child: MxcImage(msg.mxc!, scaled: true, fit: BoxFit.contain));
        if (fixed) return ColoredBox(color: Colors.black, child: img);
        return AspectRatio(
          aspectRatio: _aspect(msg, 4 / 3),
          child: ColoredBox(color: Colors.black, child: img),
        );
      case FloatKind.video:
        final url = store.api?.mediaUrl(msg.mxc);
        final thumb = msg.thumb == null ? null : MxcImage(msg.thumb!, scaled: true, fit: BoxFit.contain);
        Widget v;
        if (url != null && canPlayInline) {
          v = FloatVideo(
            key: _videoKeys.putIfAbsent(msg.eventId, GlobalKey.new),
            url: url,
            headers: store.api!.authHeaders,
            aspect: _aspect(msg, 16 / 9),
            placeholder: thumb,
          );
        } else {
          // ordinateur / navigateur : aperçu, toucher = lecture en grand
          v = GestureDetector(
            onTap: () {
              final c = appNavigatorKey.currentContext;
              if (c != null) openFileMsg(c, msg);
            },
            child: Stack(
              fit: StackFit.expand,
              children: [
                thumb ?? const ColoredBox(color: Colors.black),
                const Center(child: Icon(Icons.play_circle_fill_rounded, color: Colors.white, size: 48)),
              ],
            ),
          );
        }
        if (fixed) return ColoredBox(color: Colors.black, child: v);
        return AspectRatio(
          aspectRatio: _aspect(msg, 16 / 9),
          child: ColoredBox(color: Colors.black, child: v),
        );
      case FloatKind.list:
        var m = msg;
        var list = parseChecklist(m.body)!;
        // toujours la dernière version de la liste, même mise à jour pendant qu'elle flotte
        m = latestListVersion(m, list);
        list = parseChecklist(m.body) ?? list;
        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 22),
          child: ChecklistCard(key: ValueKey('float-${m.eventId}'), msg: m, data: list, fg: fg),
        );
      case FloatKind.text:
        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 22),
          child: Text(msg.caption ?? msg.body, style: TextStyle(color: fg, fontSize: 14.5, height: 1.3)),
        );
    }
  }

  static double _aspect(Msg m, double fallback) {
    final w = m.width, h = m.height;
    if (w == null || h == null || w <= 0 || h <= 0) return fallback;
    return (w / h).clamp(0.4, 3.0);
  }
}
