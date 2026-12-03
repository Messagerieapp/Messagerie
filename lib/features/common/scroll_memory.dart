import 'package:flutter/widgets.dart';

/// Retour rapide sur une page (moins de 5 minutes) : on la retrouve à la même hauteur.
/// Au-delà, elle repart du haut.
class ScrollMemory {
  static const keep = Duration(minutes: 5);
  static final Map<String, (double, DateTime)> _m = {};

  static double start(String id) {
    final e = _m[id];
    if (e == null || DateTime.now().difference(e.$2) > keep) return 0;
    return e.$1;
  }

  static void save(String id, double offset) => _m[id] = (offset, DateTime.now());

  /// Page quittée : l'heure de départ compte, la hauteur reste celle du dernier défilement.
  static void left(String id) {
    final e = _m[id];
    if (e != null) _m[id] = (e.$1, DateTime.now());
  }
}

/// Enveloppe une liste : `RememberScroll(id: 'reglages', builder: (c) => ListView(controller: c, …))`.
class RememberScroll extends StatefulWidget {
  final String id;
  final Widget Function(ScrollController controller) builder;
  const RememberScroll({super.key, required this.id, required this.builder});
  @override
  State<RememberScroll> createState() => _RememberScrollState();
}

class _RememberScrollState extends State<RememberScroll> {
  late final ScrollController _c = ScrollController(initialScrollOffset: ScrollMemory.start(widget.id));

  @override
  void initState() {
    super.initState();
    _c.addListener(() {
      if (_c.hasClients) ScrollMemory.save(widget.id, _c.offset);
    });
  }

  @override
  void dispose() {
    ScrollMemory.left(widget.id);
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(_c);
}
