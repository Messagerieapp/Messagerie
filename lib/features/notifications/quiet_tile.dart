import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../common/widgets.dart';

/// Android oblige à afficher une notification tant que l'appli reste connectée en arrière-plan
/// (« Messagerie connectée », et « Ok Claude » s'il écoute). L'appli ne peut pas la cacher elle-même,
/// mais l'utilisateur peut couper sa catégorie : le service continue de tourner, les messages
/// arrivent toujours. Cette ligne ouvre directement le bon interrupteur.
class QuietNotifTile extends StatefulWidget {
  final Widget leading;
  const QuietNotifTile({super.key, required this.leading});
  @override
  State<QuietNotifTile> createState() => _QuietNotifTileState();
}

class _QuietNotifTileState extends State<QuietNotifTile> with WidgetsBindingObserver {
  static const _ch = MethodChannel('fr.louis.messagerie/snap');
  Map<String, bool?> _state = const {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) _load();
  }

  Future<void> _load() async {
    try {
      final m = await _ch.invokeMethod('quietChannels') as Map?;
      if (!mounted || m == null) return;
      setState(() => _state = {for (final e in m.entries) '${e.key}': e.value as bool?});
    } catch (_) {}
  }

  /// catégories qui existent et sont encore visibles
  List<String> get _visible => [for (final e in _state.entries) if (e.value == false) e.key];

  Future<void> _open() async {
    final v = _visible;
    if (v.isEmpty) {
      toast(context, 'Déjà masquée. Tes messages arrivent toujours en direct.');
      return;
    }
    final id = v.first;
    toast(context, id == 'ok_claude'
        ? 'Coupe l\'interrupteur : « Ok Claude » continue d\'écouter.'
        : 'Coupe l\'interrupteur : tes messages arrivent toujours en direct.');
    try {
      await _ch.invokeMethod('openChannel', {'id': id});
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    if (_state.values.every((v) => v == null)) return const SizedBox.shrink();
    final hidden = _visible.isEmpty;
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return ListTile(
      leading: widget.leading,
      title: const Text('Masquer « Messagerie connectée »'),
      subtitle: Text(hidden
          ? 'Masquée. Les messages arrivent toujours en direct.'
          : 'Notification permanente sans info utile. Tes messages arriveront toujours.'),
      onTap: _open,
      trailing: hidden
          ? const Icon(Icons.check_circle, color: Color(0xFF34C759))
          : Icon(Icons.chevron_right, color: muted.withValues(alpha: 0.6)),
    );
  }
}
