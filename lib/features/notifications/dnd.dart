import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Réglage « Ne pas déranger » : activation tout de suite (pour un temps ou jusqu'à désactivation),
/// plage planifiée (heures + jours, la plage peut passer minuit) et favoris autorisés.
/// Les messages arrivent quand même, seules les alertes sont coupées.
class DndConfig {
  /// 0 = pas activé à la main, -1 = jusqu'à ce que je le désactive, sinon fin (ms depuis 1970).
  int manualUntil;
  bool scheduled;
  int start, end; // minutes depuis minuit
  List<int> days; // 1 = lundi … 7 = dimanche : jour où la plage COMMENCE
  bool allowFavorites;

  DndConfig({
    this.manualUntil = 0,
    this.scheduled = false,
    this.start = 1320,
    this.end = 420,
    List<int>? days,
    this.allowFavorites = true,
  }) : days = days ?? [1, 2, 3, 4, 5, 6, 7];

  factory DndConfig.fromJson(Map j) {
    int n(String k, int d) => j[k] is num ? (j[k] as num).toInt() : d;
    return DndConfig(
      manualUntil: n('manualUntil', 0),
      scheduled: j['scheduled'] == true,
      start: n('start', 1320).clamp(0, 1439),
      end: n('end', 420).clamp(0, 1439),
      days: (j['days'] is List) ? [for (final d in j['days'] as List) if (d is num && d >= 1 && d <= 7) d.toInt()] : null,
      allowFavorites: j['allowFavorites'] != false,
    );
  }

  Map<String, dynamic> toJson() => {
    'manualUntil': manualUntil,
    'scheduled': scheduled,
    'start': start,
    'end': end,
    'days': days,
    'allowFavorites': allowFavorites,
  };

  bool manualAt(DateTime t) => manualUntil == -1 || manualUntil > t.millisecondsSinceEpoch;

  /// Dans la plage planifiée ? La partie après minuit appartient à la nuit de la veille
  /// (plage du vendredi 22:00 → 07:00 : samedi 06:00 compte, même si samedi n'est pas coché).
  bool scheduleAt(DateTime t) {
    if (!scheduled || start == end || days.isEmpty) return false;
    final m = t.hour * 60 + t.minute;
    if (start < end) return m >= start && m < end && days.contains(t.weekday);
    if (m >= start) return days.contains(t.weekday);
    if (m < end) return days.contains(t.weekday == 1 ? 7 : t.weekday - 1);
    return false;
  }

  bool activeAt(DateTime t) => manualAt(t) || scheduleAt(t);

  /// Fin de la plage en cours (ou la prochaine fin de plage) : pour « jusqu'à demain matin ».
  DateTime nextMorning(DateTime from) {
    final e = scheduled && start != end ? end : 420;
    var d = DateTime(from.year, from.month, from.day, e ~/ 60, e % 60);
    if (!d.isAfter(from)) d = d.add(const Duration(days: 1));
    return d;
  }
}

class Dnd {
  static const _key = 'dndConfig'; // JSON, lu aussi par le code Android (Push.kt)
  static const _old = 'dnd'; // ancien format « on|début|fin » (avant la planification)

  static DndConfig read(SharedPreferences p) {
    final raw = p.getString(_key);
    if (raw != null) {
      try {
        final j = jsonDecode(raw);
        if (j is Map) return DndConfig.fromJson(j);
      } catch (_) {}
    }
    // ancien réglage : la plage s'appliquait tous les jours
    final parts = (p.getString(_old) ?? '0|1320|420').split('|');
    int n(int i, int d) => parts.length > i ? int.tryParse(parts[i]) ?? d : d;
    return DndConfig(scheduled: n(0, 0) == 1, start: n(1, 1320), end: n(2, 420));
  }

  static Future<DndConfig> load() async {
    final p = await SharedPreferences.getInstance();
    try {
      await p.reload();
    } catch (_) {}
    return read(p);
  }

  static Future<void> save(DndConfig c) async {
    final p = await SharedPreferences.getInstance();
    await p.setString(_key, jsonEncode(c.toJson()));
    await p.remove(_old);
  }

  /// Ne pas déranger en ce moment ? (toutes conversations, favoris compris)
  static Future<bool> active() async => (await load()).activeAt(DateTime.now());

  /// Les alertes de cette conversation sont-elles coupées maintenant ?
  /// En cas de souci de lecture du réglage : on notifie (ne jamais perdre une alerte par erreur).
  static Future<bool> blocks({required bool favorite}) async {
    try {
      final c = await load();
      if (!c.activeAt(DateTime.now())) return false;
      return !(favorite && c.allowFavorites);
    } catch (_) {
      return false;
    }
  }
}

String _hm(int m) => '${(m ~/ 60).toString().padLeft(2, '0')}:${(m % 60).toString().padLeft(2, '0')}';
const _dayLetters = ['L', 'M', 'M', 'J', 'V', 'S', 'D'];
const _dayNames = ['lundi', 'mardi', 'mercredi', 'jeudi', 'vendredi', 'samedi', 'dimanche'];

/// « Tous les jours », « En semaine », « Le week-end », ou « lun., mar., ven. ».
String dndDaysLabel(List<int> days) {
  final s = days.toSet();
  if (s.length == 7) return 'Tous les jours';
  if (s.isEmpty) return 'Aucun jour';
  if (s.length == 5 && s.containsAll([1, 2, 3, 4, 5])) return 'En semaine';
  if (s.length == 2 && s.containsAll([6, 7])) return 'Le week-end';
  return [for (var d = 1; d <= 7; d++) if (s.contains(d)) '${_dayNames[d - 1].substring(0, 3)}.'].join(' ');
}

/// Résumé d'une ligne pour la ligne des réglages.
String dndSummary(DndConfig c, DateTime now) {
  if (c.manualAt(now)) {
    if (c.manualUntil == -1) return 'Activé';
    final u = DateTime.fromMillisecondsSinceEpoch(c.manualUntil);
    return 'Jusqu\'à ${_hm(u.hour * 60 + u.minute)}';
  }
  if (c.scheduled) return '${_hm(c.start)} – ${_hm(c.end)}';
  return 'Non';
}

/// Ligne des réglages : ouvre la page « Ne pas déranger ».
class DndTile extends StatefulWidget {
  final Widget? leading;
  const DndTile({super.key, this.leading});
  @override
  State<DndTile> createState() => _DndTileState();
}

class _DndTileState extends State<DndTile> {
  DndConfig? _c;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final c = await Dnd.load();
    if (mounted) setState(() => _c = c);
  }

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    final c = _c;
    final now = DateTime.now();
    final on = c != null && c.activeAt(now);
    return ListTile(
      leading: widget.leading,
      title: const Text('Ne pas déranger'),
      subtitle: on ? Text('En ce moment', style: TextStyle(color: Theme.of(context).colorScheme.primary)) : null,
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        if (c != null) Text(dndSummary(c, now), style: TextStyle(color: muted, fontSize: 15)),
        Icon(Icons.chevron_right, color: muted.withValues(alpha: 0.6)),
      ]),
      onTap: () async {
        await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const DndPage()));
        _reload();
      },
    );
  }
}

/// Page « Ne pas déranger », style Réglages de l'iPhone : Maintenant, Planifier, Exceptions.
class DndPage extends StatefulWidget {
  const DndPage({super.key});
  @override
  State<DndPage> createState() => _DndPageState();
}

class _DndPageState extends State<DndPage> {
  DndConfig _c = DndConfig();
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    Dnd.load().then((c) {
      if (!mounted) return;
      setState(() {
        _c = c;
        _loaded = true;
      });
    });
  }

  Future<void> _save() async {
    setState(() {});
    await Dnd.save(_c);
  }

  Future<void> _pick(bool start) async {
    final cur = start ? _c.start : _c.end;
    final t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: cur ~/ 60, minute: cur % 60),
      helpText: start ? 'Début' : 'Fin',
      builder: (ctx, child) => MediaQuery(data: MediaQuery.of(ctx).copyWith(alwaysUse24HourFormat: true), child: child!),
    );
    if (t == null) return;
    if (start) {
      _c.start = t.hour * 60 + t.minute;
    } else {
      _c.end = t.hour * 60 + t.minute;
    }
    await _save();
  }

  /// « Activer maintenant » : pendant combien de temps ?
  Future<void> _turnOnNow() async {
    final now = DateTime.now();
    final morning = _c.nextMorning(now);
    final choice = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Padding(
            padding: EdgeInsets.only(bottom: 8),
            child: Text('Ne pas déranger', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
          ),
          ListTile(
            leading: const Icon(Icons.timer_outlined),
            title: const Text('Pendant 1 heure'),
            onTap: () => Navigator.pop(ctx, now.add(const Duration(hours: 1)).millisecondsSinceEpoch),
          ),
          ListTile(
            leading: const Icon(Icons.wb_twilight_outlined),
            title: Text('Jusqu\'à demain matin (${_hm(morning.hour * 60 + morning.minute)})'),
            onTap: () => Navigator.pop(ctx, morning.millisecondsSinceEpoch),
          ),
          ListTile(
            leading: const Icon(Icons.all_inclusive),
            title: const Text('Jusqu\'à ce que je le désactive'),
            onTap: () => Navigator.pop(ctx, -1),
          ),
          const SizedBox(height: 8),
        ]),
      ),
    );
    if (choice == null) return;
    _c.manualUntil = choice;
    await _save();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final muted = scheme.onSurfaceVariant;
    final now = DateTime.now();
    final manual = _c.manualAt(now);
    Widget header(String t) => Padding(
      padding: const EdgeInsets.fromLTRB(32, 22, 32, 6),
      child: Text(t.toUpperCase(), style: TextStyle(fontSize: 12.5, letterSpacing: 0.4, color: muted)),
    );
    Widget footer(String t) => Padding(
      padding: const EdgeInsets.fromLTRB(32, 6, 32, 0),
      child: Text(t, style: TextStyle(fontSize: 13, color: muted)),
    );
    Widget group(List<Widget> children) {
      final items = <Widget>[];
      for (var i = 0; i < children.length; i++) {
        if (i > 0) items.add(Divider(height: 1, indent: 16, color: scheme.outlineVariant.withValues(alpha: 0.5)));
        items.add(children[i]);
      }
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Material(
          color: scheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(12),
          clipBehavior: Clip.antiAlias,
          child: Column(children: items),
        ),
      );
    }

    String manualText() {
      if (!manual) return 'Coupe les alertes tout de suite';
      if (_c.manualUntil == -1) return 'Jusqu\'à ce que tu le désactives';
      final u = DateTime.fromMillisecondsSinceEpoch(_c.manualUntil);
      return 'Jusqu\'à ${_hm(u.hour * 60 + u.minute)}';
    }

    return Scaffold(
      backgroundColor: scheme.surface,
      appBar: AppBar(title: const Text('Ne pas déranger')),
      body: !_loaded
          ? const SizedBox.shrink()
          : ListView(padding: const EdgeInsets.only(bottom: 32), children: [
              header('Maintenant'),
              group([
                SwitchListTile.adaptive(
                  key: const ValueKey('dnd-now'),
                  title: const Text('Activer maintenant'),
                  subtitle: Text(manualText()),
                  value: manual,
                  onChanged: (v) async {
                    if (v) {
                      await _turnOnNow();
                    } else {
                      _c.manualUntil = 0;
                      await _save();
                    }
                  },
                ),
              ]),
              header('Planifier'),
              group([
                SwitchListTile.adaptive(
                  key: const ValueKey('dnd-schedule'),
                  title: const Text('Planifier'),
                  subtitle: Text(_c.scheduled
                      ? '${dndDaysLabel(_c.days)}, de ${_hm(_c.start)} à ${_hm(_c.end)}'
                      : 'S\'active et se désactive tout seul'),
                  value: _c.scheduled,
                  onChanged: (v) {
                    _c.scheduled = v;
                    _save();
                  },
                ),
                if (_c.scheduled) ...[
                  ListTile(
                    title: const Text('De'),
                    trailing: Text(_hm(_c.start), style: TextStyle(fontSize: 16, color: muted)),
                    onTap: () => _pick(true),
                  ),
                  ListTile(
                    title: const Text('À'),
                    trailing: Text(
                      '${_hm(_c.end)}${_c.end <= _c.start ? ' (lendemain)' : ''}',
                      style: TextStyle(fontSize: 16, color: muted),
                    ),
                    onTap: () => _pick(false),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        for (var d = 1; d <= 7; d++)
                          Semantics(
                            label: _dayNames[d - 1],
                            selected: _c.days.contains(d),
                            button: true,
                            child: InkWell(
                              key: ValueKey('dnd-day-$d'),
                              customBorder: const CircleBorder(),
                              onTap: () {
                                if (!_c.days.remove(d)) _c.days.add(d);
                                _c.days.sort();
                                _save();
                              },
                              child: AnimatedContainer(
                                duration: const Duration(milliseconds: 150),
                                width: 36,
                                height: 36,
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: _c.days.contains(d) ? scheme.primary : scheme.surfaceContainerHighest,
                                ),
                                child: Text(
                                  _dayLetters[d - 1],
                                  style: TextStyle(
                                    fontWeight: FontWeight.w600,
                                    color: _c.days.contains(d) ? scheme.onPrimary : muted,
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ]),
              if (_c.scheduled)
                footer(_c.end <= _c.start
                    ? 'Une plage qui passe minuit compte pour le jour où elle commence.'
                    : 'Les jours en couleur sont ceux où la plage s\'applique.'),
              header('Exceptions'),
              group([
                SwitchListTile.adaptive(
                  key: const ValueKey('dnd-favs'),
                  title: const Text('Laisser sonner les favoris'),
                  subtitle: const Text('Leurs messages te préviennent quand même'),
                  value: _c.allowFavorites,
                  onChanged: (v) {
                    _c.allowFavorites = v;
                    _save();
                  },
                ),
              ]),
              footer('Les messages arrivent quand même : seules les alertes sont coupées.'),
            ]),
    );
  }
}
