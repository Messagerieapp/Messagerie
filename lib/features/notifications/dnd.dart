import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// « Ne pas déranger » : aucune notification de message entre deux heures (la plage peut passer minuit).
/// Les messages arrivent quand même, seules les alertes sont coupées. Réglage gardé sur l'appareil,
/// lu aussi par le service d'arrière-plan.
class Dnd {
  static const _key = 'dnd'; // « on|début|fin » en minutes

  static Future<(bool, int, int)> load() async {
    final p = await SharedPreferences.getInstance();
    await p.reload();
    final parts = (p.getString(_key) ?? '0|1320|420').split('|');
    int n(int i, int d) => parts.length > i ? int.tryParse(parts[i]) ?? d : d;
    return (n(0, 0) == 1, n(1, 1320), n(2, 420));
  }

  static Future<void> save(bool on, int start, int end) async {
    final p = await SharedPreferences.getInstance();
    await p.setString(_key, '${on ? 1 : 0}|$start|$end');
  }

  static bool activeAt(bool on, int start, int end, DateTime t) {
    if (!on || start == end) return false;
    final m = t.hour * 60 + t.minute;
    return start < end ? (m >= start && m < end) : (m >= start || m < end);
  }

  static Future<bool> active() async {
    final (on, s, e) = await load();
    return activeAt(on, s, e, DateTime.now());
  }
}

String _hm(int m) => '${(m ~/ 60).toString().padLeft(2, '0')}:${(m % 60).toString().padLeft(2, '0')}';

/// Réglages : interrupteur + heures de début et de fin.
class DndTile extends StatefulWidget {
  final Widget? leading;
  const DndTile({super.key, this.leading});
  @override
  State<DndTile> createState() => _DndTileState();
}

class _DndTileState extends State<DndTile> {
  bool _on = false;
  int _start = 1320, _end = 420;

  @override
  void initState() {
    super.initState();
    Dnd.load().then((v) {
      if (mounted) {
        if (mounted) setState(() {
          _on = v.$1;
          _start = v.$2;
          _end = v.$3;
        });
      }
    });
  }

  Future<void> _save() => Dnd.save(_on, _start, _end);

  Future<void> _pick(bool start) async {
    final cur = start ? _start : _end;
    final t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: cur ~/ 60, minute: cur % 60),
      helpText: start ? 'Début du « Ne pas déranger »' : 'Fin du « Ne pas déranger »',
      builder: (ctx, child) => MediaQuery(data: MediaQuery.of(ctx).copyWith(alwaysUse24HourFormat: true), child: child!),
    );
    if (t == null) return;
    if (mounted) setState(() => start ? _start = t.hour * 60 + t.minute : _end = t.hour * 60 + t.minute);
    await _save();
  }

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    final now = Dnd.activeAt(_on, _start, _end, DateTime.now());
    return Column(mainAxisSize: MainAxisSize.min, children: [
      SwitchListTile.adaptive(
        secondary: widget.leading,
        title: const Text('Ne pas déranger'),
        subtitle: Text(_on
            ? 'Aucune notification de ${_hm(_start)} à ${_hm(_end)}${now ? ' (en ce moment)' : ''}. Les messages arrivent quand même.'
            : 'Coupe toutes les notifications de messages sur une plage horaire'),
        value: _on,
        onChanged: (v) async {
          setState(() => _on = v);
          await _save();
        },
      ),
      if (_on) ...[
        ListTile(
          contentPadding: const EdgeInsets.only(left: 72, right: 16),
          title: const Text('De'),
          trailing: Text(_hm(_start), style: TextStyle(fontSize: 16, color: muted)),
          onTap: () => _pick(true),
        ),
        ListTile(
          contentPadding: const EdgeInsets.only(left: 72, right: 16),
          title: const Text('À'),
          trailing: Text(_hm(_end), style: TextStyle(fontSize: 16, color: muted)),
          onTap: () => _pick(false),
        ),
      ],
    ]);
  }
}
