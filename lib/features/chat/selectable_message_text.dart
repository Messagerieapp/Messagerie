import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'link_preview.dart';

/// Texte d'une bulle : appui long sur un mot = le mot est surligné, avec les poignées et « Copier ».
///
/// L'appui à côté des lettres (fond de la bulle) n'est pas pris ici : il ouvre le menu des actions.
/// Tant que rien n'est sélectionné, c'est un simple texte : toucher un lien, double toucher ❤️ et glisser
/// pour répondre marchent comme avant, et le clavier reste ouvert.
class SelectableMessageText extends StatefulWidget {
  final TextSpan span;
  final Color color; // couleur du texte, dont on tire le surlignage
  final bool enabled;
  const SelectableMessageText(this.span, {super.key, required this.color, this.enabled = true});

  @override
  State<SelectableMessageText> createState() => _SelectableMessageTextState();
}

class _SelectableMessageTextState extends State<SelectableMessageText> {
  final _plainKey = GlobalKey();
  final _selectKey = GlobalKey();
  final _focus = FocusNode();
  TextSpan? _frozen; // texte en cours de sélection : gardé tel quel si la conversation se met à jour
  bool _ready = false;
  TextRange? _from;
  Offset? _downOutside;

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (_ready && !_focus.hasFocus) _stop();
    });
  }

  @override
  void didUpdateWidget(SelectableMessageText old) {
    super.didUpdateWidget(old);
    if (_frozen != null && _frozen!.toPlainText() != widget.span.toPlainText()) _clear(); // message modifié
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  void _clear() {
    _frozen = null;
    _ready = false;
    _from = null;
    _downOutside = null;
  }

  void _stop() {
    if (_frozen == null) return;
    // après l'image en cours : on peut être prévenu pendant une construction
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(_clear);
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  RenderParagraph? get _paragraph => _plainKey.currentContext?.findRenderObject() as RenderParagraph?;

  /// Le doigt est-il sur les lettres (à quelques pixels près) ?
  bool _onText(Offset global) {
    final p = _paragraph;
    if (p == null || !p.hasSize) return false;
    final at = p.globalToLocal(global);
    final len = widget.span.toPlainText().length;
    return p
        .getBoxesForSelection(TextSelection(baseOffset: 0, extentOffset: len))
        .any((b) => b.toRect().inflate(4).contains(at));
  }

  /// Mot sous le doigt ; un lien se prend en entier.
  TextRange _wordAt(Offset local) {
    final p = _paragraph!;
    final text = _frozen!.toPlainText();
    var at = p.getPositionForOffset(local).offset;
    var start = 0;
    for (final (s, isLink) in splitLinks(text)) {
      if (isLink && at >= start && at < start + s.length) return TextRange(start: start, end: start + s.length);
      start += s.length;
    }
    // sur une espace : le mot d'avant
    at = math.min(at, text.length - 1);
    while (at > 0 && text[at].trim().isEmpty) {
      at--;
    }
    return p.getWordBoundary(TextPosition(offset: at));
  }

  void _select(TextRange r) {
    final editable = _editable;
    if (editable == null || !r.isValid || r.isCollapsed) return;
    editable.userUpdateTextEditingValue(
      editable.textEditingValue.copyWith(selection: TextSelection(baseOffset: r.start, extentOffset: r.end)),
      SelectionChangedCause.longPress,
    );
  }

  EditableTextState? get _editable {
    EditableTextState? found;
    void visit(Element e) {
      if (found != null) return;
      if (e is StatefulElement && e.state is EditableTextState) {
        found = e.state as EditableTextState;
      } else {
        e.visitChildren(visit);
      }
    }

    (_selectKey.currentContext as Element?)?.visitChildren(visit);
    return found;
  }

  void _start(LongPressStartDetails d) {
    final p = _paragraph;
    if (p == null) return;
    Feedback.forLongPress(context);
    setState(() => _frozen = widget.span);
    final word = _wordAt(p.globalToLocal(d.globalPosition));
    _from = word;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _frozen == null) return;
      _focus.requestFocus();
      _select(word);
    });
  }

  /// Le doigt glisse sans se lever : la sélection s'étire mot par mot.
  void _extend(LongPressMoveUpdateDetails d) {
    final p = _paragraph, from = _from;
    if (p == null || from == null || !_ready) return;
    final to = _wordAt(p.globalToLocal(d.globalPosition));
    _select(TextRange(start: math.min(from.start, to.start), end: math.max(from.end, to.end)));
  }

  void _changed(TextSelection s, SelectionChangedCause? cause) {
    if (!s.isCollapsed) {
      _ready = true;
    } else if (_ready) {
      _stop(); // copié, ou touché ailleurs dans le texte
    }
  }

  @override
  Widget build(BuildContext context) {
    final span = _frozen ?? widget.span;
    final plain = Text.rich(span, key: _plainKey);
    if (!widget.enabled) return plain;
    return RawGestureDetector(
      gestures: {
        _TextLongPress: GestureRecognizerFactoryWithHandlers<_TextLongPress>(
          () => _TextLongPress((p) => _frozen == null && _onText(p)),
          (r) => r
            ..onLongPressStart = _start
            ..onLongPressMoveUpdate = _extend
            ..onLongPressEnd = (_) => _editable?.showToolbar(),
        ),
      },
      // le texte normal reste dessous, invisible : la bulle garde exactement sa taille
      child: Stack(clipBehavior: Clip.none, children: [
        Visibility(
          visible: _frozen == null,
          maintainSize: true,
          maintainAnimation: true,
          maintainState: true,
          child: plain,
        ),
        if (_frozen != null)
          Positioned(
            left: 0,
            top: 0,
            bottom: 0,
            right: -1, // marge que le texte sélectionnable réserve au curseur : mêmes retours à la ligne
            child: TapRegion(
              groupId: EditableText, // poignées et menu « Copier » compris
              // toucher ailleurs efface la sélection, faire défiler la conversation la garde
              onTapOutside: (e) => _downOutside = e.position,
              onTapUpOutside: (e) {
                final down = _downOutside;
                _downOutside = null;
                if (down != null && (e.position - down).distance < kTouchSlop) _stop();
              },
              child: TextSelectionTheme(
                data: TextSelectionThemeData(
                  selectionColor: widget.color.withValues(alpha: 0.35),
                  selectionHandleColor: widget.color,
                ),
                child: SelectableText.rich(
                  _frozen!,
                  key: _selectKey,
                  focusNode: _focus,
                  cursorWidth: 0,
                  strutStyle: StrutStyle.disabled,
                  scrollPhysics: const NeverScrollableScrollPhysics(),
                  onSelectionChanged: _changed,
                ),
              ),
            ),
          ),
      ]),
    );
  }
}

/// Appui long accepté seulement quand le doigt est posé sur les lettres.
class _TextLongPress extends LongPressGestureRecognizer {
  final bool Function(Offset global) onText;
  _TextLongPress(this.onText);

  @override
  bool isPointerAllowed(PointerDownEvent event) => super.isPointerAllowed(event) && onText(event.position);
}
