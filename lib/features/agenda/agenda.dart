import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/app.dart';
import 'birthday_agenda.dart';

/// Un rendez-vous de l'agenda.
class AgendaEvent {
  final int id;
  final DateTime begin;
  final DateTime end;
  final String title;
  final bool allDay;
  final String location;
  final int? color;

  const AgendaEvent({
    required this.id,
    required this.begin,
    required this.end,
    required this.title,
    this.allDay = false,
    this.location = '',
    this.color,
  });

  /// Clé pour l'effacer du bandeau pour la journée (même liste synchronisée que les anniversaires).
  String get key => 'agenda:$id:${begin.millisecondsSinceEpoch}';

  /// Les journées entières sont enregistrées à minuit UTC : on les ramène au jour local.
  static DateTime _day(int ms) {
    final u = DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);
    return DateTime(u.year, u.month, u.day);
  }

  factory AgendaEvent.fromMap(Map m) {
    final allDay = m['allDay'] == true;
    final b = (m['begin'] as num).toInt(), e = (m['end'] as num).toInt();
    return AgendaEvent(
      id: (m['id'] as num?)?.toInt() ?? 0,
      begin: allDay ? _day(b) : DateTime.fromMillisecondsSinceEpoch(b),
      end: allDay ? _day(e) : DateTime.fromMillisecondsSinceEpoch(e),
      title: (m['title'] as String?)?.trim().isNotEmpty == true ? (m['title'] as String).trim() : 'Sans titre',
      allDay: allDay,
      location: (m['location'] as String?)?.trim() ?? '',
      color: (m['color'] as num?)?.toInt(),
    );
  }

  /// Pour l'envoi aux autres appareils : les journées entières repartent au format d'Android (minuit UTC).
  Map<String, dynamic> toMap() => {
    'id': id,
    'begin': allDay ? DateTime.utc(begin.year, begin.month, begin.day).millisecondsSinceEpoch : begin.millisecondsSinceEpoch,
    'end': allDay ? DateTime.utc(end.year, end.month, end.day).millisecondsSinceEpoch : end.millisecondsSinceEpoch,
    'title': title,
    'allDay': allDay,
    if (location.isNotEmpty) 'location': location,
    'color': ?color,
  };
}

/// Rendez-vous à afficher maintenant : ceux d'aujourd'hui pas encore finis (journées entières comprises),
/// et après 20 h ceux de demain matin (avant midi), pour s'y préparer la veille.
List<AgendaEvent> agendaToShow(List<AgendaEvent> all, DateTime now) {
  final today = DateTime(now.year, now.month, now.day);
  final tomorrow = today.add(const Duration(days: 1));
  final out = <AgendaEvent>[];
  for (final e in all) {
    if (e.allDay) {
      if (!e.begin.isAfter(today) && e.end.isAfter(today)) out.add(e);
      continue;
    }
    if (e.end.isAfter(now) && e.begin.isBefore(tomorrow)) {
      out.add(e);
    } else if (now.hour >= 20 && !e.begin.isBefore(tomorrow) && e.begin.isBefore(tomorrow.add(const Duration(hours: 12)))) {
      out.add(e);
    }
  }
  out.sort((a, b) {
    if (a.allDay != b.allDay) return a.allDay ? -1 : 1;
    return a.begin.compareTo(b.begin);
  });
  return out;
}

String _hm(DateTime d) => '${d.hour}:${d.minute.toString().padLeft(2, '0')}';

/// « 14:30 – 15:00 · dans 25 min », « En cours · jusqu'à 15:00 », « Toute la journée », « Demain 9:00 ».
String agendaWhen(AgendaEvent e, DateTime now) {
  if (e.allDay) return 'Toute la journée';
  final today = DateTime(now.year, now.month, now.day);
  final tomorrow = today.add(const Duration(days: 1));
  if (!e.begin.isBefore(tomorrow)) return 'Demain ${_hm(e.begin)}';
  if (!e.begin.isAfter(now)) return 'En cours · jusqu\'à ${_hm(e.end)}';
  final mins = (e.begin.difference(now).inSeconds + 59) ~/ 60;
  final soon = mins < 60
      ? 'dans $mins min'
      : mins < 180
      ? 'dans ${mins ~/ 60} h${mins % 60 >= 10 ? (mins % 60).toString() : ''}'
      : null;
  return '${_hm(e.begin)} – ${_hm(e.end)}${soon == null ? '' : ' · $soon'}';
}

/// Lit l'agenda du téléphone (Android) et le partage avec les autres appareils (PC, web) par le serveur.
/// Chaque étape peut échouer seule : sans agenda, le bandeau reste simplement vide.
class Agenda extends ChangeNotifier with WidgetsBindingObserver {
  Agenda._();
  static final instance = Agenda._();

  static const _ch = MethodChannel('fr.louis.messagerie/snap');
  static const syncType = 'fr.louis.messagerie.agenda';
  static const _askedKey = 'agenda.asked';

  static bool get isAndroid => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  List<AgendaEvent> _all = [];
  /// null = pas encore su ; seulement sur Android.
  bool? granted;
  /// L'invitation « Afficher ton agenda ici ? » a déjà eu sa réponse.
  bool asked = true;
  bool _started = false;
  bool _askedWrite = false;
  Timer? _timer;
  String _lastSent = '';

  @visibleForTesting
  void debugSet(List<AgendaEvent> all) {
    _all = all;
    notifyListeners();
  }

  List<AgendaEvent> get events => agendaToShow(_all, DateTime.now());

  /// Afficher l'invitation à autoriser l'agenda (Android, jamais répondu, réglage actif).
  bool get shouldOffer => isAndroid && granted == false && !asked && store.settings.agendaBanner;

  void start() {
    if (_started) return;
    _started = true;
    WidgetsBinding.instance.addObserver(this);
    unawaited(_init());
    // « dans 25 min » se met à jour, les rendez-vous finis disparaissent
    _timer = Timer.periodic(const Duration(minutes: 1), (t) {
      if (t.tick % 10 == 0) {
        unawaited(refresh());
      } else {
        notifyListeners();
      }
    });
  }

  Future<void> _init() async {
    try {
      asked = (await SharedPreferences.getInstance()).getBool(_askedKey) ?? false;
    } catch (_) {}
    await refresh();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(refresh());
  }

  Future<void> refresh() async {
    await _refresh();
    if (!isAndroid) return;
    // anniversaires saisis à la main (ici ou sur le PC) ; lecture déjà permise = Android accorde l'écriture sans question
    final ask = granted == true && !_askedWrite;
    if (ask) _askedWrite = true;
    unawaited(BirthdayAgenda.syncStore(ask: ask));
  }

  Future<void> _refresh() async {
    if (!store.settings.agendaBanner) {
      if (_all.isNotEmpty) {
        _all = [];
        notifyListeners();
      }
      return;
    }
    if (isAndroid) {
      await _readPhone();
    } else {
      await _readShared();
    }
    notifyListeners();
  }

  Future<void> _readPhone() async {
    try {
      granted = await _ch.invokeMethod<bool>('agendaGranted') ?? false;
      if (granted != true) return;
      final now = DateTime.now();
      final from = DateTime(now.year, now.month, now.day).subtract(const Duration(days: 1));
      final to = from.add(const Duration(days: 3));
      final list = await _ch.invokeListMethod<Map>('agendaEvents', {
        'from': from.millisecondsSinceEpoch,
        'to': to.millisecondsSinceEpoch,
      });
      _all = [for (final m in list ?? const <Map>[]) AgendaEvent.fromMap(m)];
      unawaited(_share());
    } catch (_) {}
  }

  /// Envoie les rendez-vous d'aujourd'hui et demain aux autres appareils (seulement si ça a changé).
  Future<void> _share() async {
    final api = store.api;
    if (api == null) return;
    final now = DateTime.now();
    final from = DateTime(now.year, now.month, now.day);
    final keep = [
      for (final e in _all)
        if (e.end.isAfter(from) && e.begin.isBefore(from.add(const Duration(days: 2)))) e.toMap(),
    ];
    final body = {'events': keep};
    final sig = jsonEncode(body);
    if (sig == _lastSent) return;
    try {
      await api.setAccountData(syncType, {...body, 'updated': now.millisecondsSinceEpoch});
      _lastSent = sig;
    } catch (_) {}
  }

  Future<void> _readShared() async {
    final api = store.api;
    if (api == null) return;
    try {
      final m = await api.getAccountData(syncType);
      _all = [for (final e in (m?['events'] as List? ?? const [])) AgendaEvent.fromMap(e as Map)];
    } catch (_) {}
  }

  /// Bouton « Autoriser » : demande l'accès à l'agenda du téléphone.
  Future<bool> ask() async {
    await _setAsked();
    try {
      granted = await _ch.invokeMethod<bool>('agendaAsk') ?? false;
    } catch (_) {
      granted = false;
    }
    if (granted == true) {
      if (!store.settings.agendaBanner) {
        store.settings.agendaBanner = true;
        unawaited(store.saveSettings());
      }
      await refresh();
    } else {
      notifyListeners();
    }
    return granted == true;
  }

  /// « Plus tard » sur l'invitation : on ne la remontre plus (le réglage reste dans Réglages).
  Future<void> declineOffer() async {
    await _setAsked();
    notifyListeners();
  }

  Future<void> _setAsked() async {
    asked = true;
    try {
      await (await SharedPreferences.getInstance()).setBool(_askedKey, true);
    } catch (_) {}
  }

  /// Ouvre le rendez-vous dans Google Agenda (l'appli sur le téléphone, le site ailleurs).
  Future<void> open(AgendaEvent e) async {
    if (isAndroid) {
      try {
        final ok = await _ch.invokeMethod<bool>('agendaOpen', {
          'id': e.id,
          'begin': e.begin.millisecondsSinceEpoch,
          'end': e.end.millisecondsSinceEpoch,
        });
        if (ok == true) return;
      } catch (_) {}
    }
    final d = e.begin;
    await launchUrl(
      Uri.parse('https://calendar.google.com/calendar/r/day/${d.year}/${d.month}/${d.day}'),
      mode: LaunchMode.externalApplication,
    );
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
}
