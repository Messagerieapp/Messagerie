import 'package:flutter/material.dart';

/// Contenu long (message, liste) : au-delà d'un tiers de l'écran, il est réduit à cette hauteur
/// (on peut défiler dedans) avec « Tout afficher » ; une fois ouvert, « Réduire ».
class CollapsibleBox extends StatefulWidget {
  final Widget child;
  final Color color; // couleur des boutons (celle du texte)
  final double fraction; // part de l'écran au-delà de laquelle on réduit
  final bool startExpanded;
  /// Dans le fil de la conversation : réduit = coupé (pas de défilement dedans, c'est la conversation qui défile),
  /// ouvert = en entier. Ailleurs (épinglé) : on peut défiler dedans.
  final bool inline;
  const CollapsibleBox(
      {super.key, required this.child, required this.color, this.fraction = 1 / 3, this.startExpanded = false, this.inline = false});

  @override
  State<CollapsibleBox> createState() => _CollapsibleBoxState();
}

class _CollapsibleBoxState extends State<CollapsibleBox> {
  late bool _open = widget.startExpanded;
  bool _tooTall = false;
  final _sc = ScrollController();

  @override
  void dispose() {
    _sc.dispose();
    super.dispose();
  }

  void _measure() {
    if (!mounted || !_sc.hasClients) return;
    final tall = _sc.position.maxScrollExtent > 1;
    if (tall != _tooTall && !_open) setState(() => _tooTall = tall);
  }

  @override
  Widget build(BuildContext context) {
    final h = MediaQuery.sizeOf(context).height;
    final max = _open ? (widget.inline ? double.infinity : h * 0.75) : h * widget.fraction;
    WidgetsBinding.instance.addPostFrameCallback((_) => _measure());
    final fg = widget.color;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      ConstrainedBox(
        constraints: BoxConstraints(maxHeight: max),
        child: ShaderMask(
          // réduit : le bas s'estompe pour montrer qu'il y a une suite
          shaderCallback: (r) => LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Colors.white, Colors.white, (_tooTall && !_open) ? Colors.transparent : Colors.white],
            stops: const [0, 0.82, 1],
          ).createShader(r),
          blendMode: BlendMode.dstIn,
          child: SingleChildScrollView(
            controller: _sc,
            physics: widget.inline && !_open ? const NeverScrollableScrollPhysics() : const ClampingScrollPhysics(),
            child: widget.child,
          ),
        ),
      ),
      if (_tooTall || _open)
        TextButton.icon(
          style: TextButton.styleFrom(
            foregroundColor: fg,
            visualDensity: VisualDensity.compact,
            padding: const EdgeInsets.symmetric(horizontal: 4),
          ),
          onPressed: () => setState(() {
            _open = !_open;
            if (!_open && _sc.hasClients) _sc.jumpTo(0);
          }),
          icon: Icon(_open ? Icons.expand_less_rounded : Icons.expand_more_rounded, size: 18),
          label: Text(_open ? 'Réduire' : 'Tout afficher'),
        ),
    ]);
  }
}
