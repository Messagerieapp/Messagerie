import 'package:flutter/material.dart';

import '../../core/app.dart';
import 'checklist.dart';

/// Mini-fenêtre flottante : un message ou une liste « sorti » de sa conversation, qui reste par-dessus
/// toute l'appli (autre conversation, recherche, réglages…). On la déplace du doigt, on la réduit en
/// pastille, on coche la liste dedans. Une seule à la fois ; elle reste jusqu'à ce qu'on la ferme.
class FloatingNote {
  static final current = ValueNotifier<Msg?>(null);

  static void show(Msg m) => current.value = m;
  static void close() => current.value = null;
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
  static const _w = 270.0;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Msg?>(
      valueListenable: FloatingNote.current,
      builder: (context, msg, _) {
        if (msg == null) return widget.child;
        return LayoutBuilder(builder: (context, box) {
          final size = Size(box.maxWidth, box.maxHeight);
          final w = _mini ? 56.0 : (_w > size.width - 24 ? size.width - 24 : _w);
          final start = Offset(size.width - w - 12, size.height * 0.45);
          var p = _pos ?? start;
          p = Offset(p.dx.clamp(4.0, size.width - w - 4), p.dy.clamp(MediaQuery.paddingOf(context).top + 4, size.height - 70));
          return Stack(children: [
            widget.child,
            Positioned(
              left: p.dx,
              top: p.dy,
              width: w,
              child: GestureDetector(
                onPanUpdate: (d) => setState(() => _pos = p + d.delta),
                child: _mini ? _bubble(context, msg) : _card(context, msg, size),
              ),
            ),
          ]);
        });
      },
    );
  }

  /// Réduite : une pastille, toucher pour rouvrir.
  Widget _bubble(BuildContext context, Msg msg) {
    final scheme = Theme.of(context).colorScheme;
    final list = parseChecklist(msg.body) != null;
    return Material(
      elevation: 8,
      shape: const CircleBorder(),
      color: scheme.primary,
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: () => setState(() => _mini = false),
        child: SizedBox(
          width: 56,
          height: 56,
          child: Icon(list ? Icons.checklist_rounded : Icons.sticky_note_2_outlined, color: scheme.onPrimary),
        ),
      ),
    );
  }

  Widget _card(BuildContext context, Msg msg, Size screen) {
    final scheme = Theme.of(context).colorScheme;
    final fg = scheme.onSurface;
    var m = msg;
    var list = m.msgtype == 'm.text' ? parseChecklist(m.body) : null;
    if (list != null) {
      // toujours la dernière version de la liste, même mise à jour pendant qu'elle flotte
      m = latestListVersion(m, list);
      list = parseChecklist(m.body) ?? list;
    }
    final room = store.rooms[m.roomId];
    final from = room == null ? '' : store.contactByKey(store.contactKeyOf(room))?.name ?? '';
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) => Material(
        elevation: 10,
        borderRadius: BorderRadius.circular(18),
        color: scheme.surfaceContainerHigh,
        clipBehavior: Clip.antiAlias,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          // barre de prise : déplacer, réduire, fermer
          Container(
            color: scheme.primary.withValues(alpha: 0.12),
            padding: const EdgeInsets.only(left: 10),
            child: Row(children: [
              Icon(Icons.drag_indicator_rounded, size: 18, color: scheme.primary),
              const SizedBox(width: 4),
              Expanded(
                child: Text(from.isEmpty ? 'Message' : from,
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: scheme.primary, fontWeight: FontWeight.w600)),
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
            ]),
          ),
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: screen.height * 0.45),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
              child: list != null
                  ? ChecklistCard(key: ValueKey('float-${m.eventId}'), msg: m, data: list, fg: fg)
                  : Text(m.caption ?? m.body, style: TextStyle(color: fg, fontSize: 14.5, height: 1.3)),
            ),
          ),
        ]),
      ),
    );
  }
}
