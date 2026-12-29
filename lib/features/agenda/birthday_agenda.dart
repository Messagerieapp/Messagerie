import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/app.dart';
import '../contacts/device_contacts.dart';
import 'agenda.dart';

/// Anniversaires saisis à la main sur une fiche → évènement annuel dans l'agenda Google du téléphone.
/// Saisis sur PC, ils y arrivent à la prochaine ouverture de l'appli sur le téléphone.
/// Ceux du carnet du téléphone ne sont pas recopiés : Google Agenda les affiche déjà.
class BirthdayAgenda {
  static const _ch = MethodChannel('fr.louis.messagerie/snap');
  static const _prefsKey = 'agenda.birthdays'; // clé du contact -> {id, sig}
  static Future<void> _queue = Future.value();

  static Future<bool> syncStore({bool ask = false}) => sync(
    cards: store.data.cards,
    nameOf: (k) => store.contactByKey(k)?.name,
    ask: ask,
  );

  /// Vrai si tous les anniversaires saisis à la main sont dans l'agenda. Une synchro à la fois (pas de doublon).
  static Future<bool> sync({
    required Map<String, Map<String, dynamic>> cards,
    required String? Function(String key) nameOf,
    bool ask = false,
    DateTime? now,
  }) {
    if (!Agenda.isAndroid) return Future.value(false);
    final r = _queue.then((_) => _sync(Map.of(cards), nameOf, ask, now ?? DateTime.now())).catchError((_) => false);
    _queue = r;
    return r;
  }

  static Future<bool> _sync(
    Map<String, Map<String, dynamic>> cards,
    String? Function(String key) nameOf,
    bool ask,
    DateTime now,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final done = Map<String, dynamic>.from(jsonDecode(prefs.getString(_prefsKey) ?? '{}') as Map);
    final todo = <String, Map<String, dynamic>>{};
    final sigs = <String, String>{};
    for (final e in cards.entries) {
      final known = done[e.key] as Map?;
      final raw = e.value['birthday'] as String?;
      final b = parseBirthday(raw);
      if (b == null) {
        // retiré à la main (jamais quand la fiche est simplement absente ou pas encore chargée)
        if (known != null && e.value['birthdayManual'] == false) todo[e.key] = {'id': known['id'], 'delete': true};
        continue;
      }
      if (e.value['birthdayManual'] != true && !raw!.contains('/')) continue;
      final name = nameOf(e.key);
      if (name == null) continue;
      final (_, m, d) = b;
      final sig = '$m-$d|$name';
      if (known?['sig'] == sig) continue;
      sigs[e.key] = sig;
      final leap = m == 2 && d == 29;
      todo[e.key] = {
        'id': known?['id'],
        'title': 'Anniversaire de $name',
        'start': DateTime.utc(now.year, m, leap ? 28 : d).millisecondsSinceEpoch,
        'rrule': leap ? 'FREQ=YEARLY;BYMONTH=2;BYMONTHDAY=-1' : 'FREQ=YEARLY',
      };
    }
    if (todo.isEmpty) return true;
    var allowed = await _ch.invokeMethod<bool>('agendaCanWrite') ?? false;
    if (!allowed && ask) allowed = await _ch.invokeMethod<bool>('agendaAskWrite') ?? false;
    if (!allowed) return false;
    var ok = true;
    for (final e in todo.entries) {
      int? id;
      try {
        id = await _ch.invokeMethod<int>('agendaBirthday', e.value);
      } catch (_) {}
      if (id == null) {
        ok = false;
        continue;
      }
      if (e.value['delete'] == true) {
        done.remove(e.key);
      } else {
        done[e.key] = {'id': id, 'sig': sigs[e.key]};
      }
      await prefs.setString(_prefsKey, jsonEncode(done));
    }
    return ok;
  }
}

/// L'évènement est-il l'anniversaire d'un contact que l'accueil fête déjà ([names] : noms normalisés) ?
bool isKnownBirthday(AgendaEvent e, Set<String> names) {
  final m = RegExp(r"^anniversaire (?:de |d')(.+)$").firstMatch(AppStore.normalize(e.title));
  return e.allDay && m != null && names.contains(m.group(1)!.trim());
}
