import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_contacts/flutter_contacts.dart' as fc;
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/app.dart';
import '../../core/models.dart';
import '../../core/settings.dart';
import '../../core/store.dart';

/// Contacts du téléphone (Google, SIM, appareil) : ils complètent les fiches (numéros, e-mails, anniversaires,
/// société…) et on peut en créer — ils arrivent alors aussi dans Google Contacts.
class DeviceContacts {
  static bool get available => !kIsWeb && Platform.isAndroid;

  /// Contacts du téléphone qui n'ont pas encore de conversation (pour l'annuaire).
  static List<fc.Contact> unlinked = [];

  /// Contacts du téléphone reliés à une conversation : identifiant du téléphone -> clé du contact.
  static Map<String, String> linked = {};

  /// Nombre de contacts lus dans le téléphone à la dernière synchro (-1 : jamais lu).
  static int lastRead = -1;

  static Future<bool> hasPermission() async {
    if (!available) return false;
    try {
      return await fc.FlutterContacts.permissions.has(fc.PermissionType.readWrite);
    } catch (_) {
      return false;
    }
  }

  static Future<bool> requestPermission() async {
    if (!available) return false;
    try {
      final s = await fc.FlutterContacts.permissions.request(fc.PermissionType.readWrite);
      return s == fc.PermissionStatus.granted || s == fc.PermissionStatus.limited;
    } catch (_) {
      return false;
    }
  }

  /// Au démarrage : demande l'accès une seule fois (comme WhatsApp), puis complète les fiches en silence.
  static Future<void> autoSync() async {
    if (!available) return;
    try {
      final p = await SharedPreferences.getInstance();
      if (!await hasPermission()) {
        if (p.getBool('contactsAsked') == true) return;
        await p.setBool('contactsAsked', true);
        if (!await requestPermission()) return;
      }
      await sync();
    } catch (_) {}
  }

  static const _props = {
    fc.ContactProperty.name,
    fc.ContactProperty.phone,
    fc.ContactProperty.email,
    fc.ContactProperty.event,
    fc.ContactProperty.organization,
    fc.ContactProperty.address,
    fc.ContactProperty.note,
  };

  /// Lit le carnet du téléphone et complète les fiches. Retourne le nombre de fiches enrichies.
  static Future<int> sync() async {
    if (!await hasPermission()) return 0;
    List<fc.Contact> all;
    try {
      all = await fc.FlutterContacts.getAll(properties: _props);
    } catch (_) {
      // un contact mal formé peut faire échouer la lecture complète : on retente avec l'essentiel
      try {
        all = await fc.FlutterContacts.getAll(properties: {fc.ContactProperty.name, fc.ContactProperty.phone});
      } catch (_) {
        return 0;
      }
    }
    lastRead = all.length;
    final contacts = store.contacts(includeTrash: true, focus: false);
    // index : 9 derniers chiffres et nom normalisé -> contact unifié
    final byPhone = <String, Contact>{};
    final byName = <String, Contact>{};
    for (final c in contacts) {
      for (final p in store.phonesOf(c)) {
        byPhone[ContactsData.cardValueKey('phones', p)] = c;
      }
      byName.putIfAbsent(AppStore.normalize(c.name), () => c);
    }
    final updates = <String, Map<String, dynamic>>{};
    linked = {};
    final rest = <fc.Contact>[];
    for (final d in all) {
      Contact? match;
      for (final p in d.phones) {
        match ??= byPhone[ContactsData.cardValueKey('phones', p.number)];
      }
      match ??= byName[AppStore.normalize(d.displayName ?? '')];
      if (match == null) {
        rest.add(d);
        continue;
      }
      updates[match.key] = ContactsData.mergeCards(updates[match.key], cardFrom(d));
      if (d.id != null) linked[d.id!] = match.key;
    }
    unlinked = rest..sort((a, b) => (a.displayName ?? '').compareTo(b.displayName ?? ''));
    return store.importCards(updates);
  }

  /// Supprime des contacts du téléphone (et donc de Google Contacts). Retourne le nombre supprimé.
  static Future<int> deleteFromPhone(List<String> ids) async {
    if (!available || ids.isEmpty) return 0;
    try {
      await fc.FlutterContacts.deleteAll(ids);
      unlinked.removeWhere((c) => ids.contains(c.id));
      linked.removeWhere((k, _) => ids.contains(k));
      return ids.length;
    } catch (_) {
      return 0;
    }
  }

  /// Fiche Messagerie à partir d'un contact du téléphone.
  static Map<String, dynamic> cardFrom(fc.Contact d) {
    final birthday = d.events.where((e) => e.label.label == fc.EventLabel.birthday).firstOrNull;
    final org = d.organizations.firstOrNull;
    return {
      'deviceId': d.id,
      if (d.phones.isNotEmpty)
        'phones': [
          for (final p in d.phones)
            {
              'v': p.number,
              if (const [fc.PhoneLabel.work, fc.PhoneLabel.workMobile, fc.PhoneLabel.companyMain].contains(p.label.label))
                'pro': true,
            }
        ],
      if (d.emails.isNotEmpty) 'emails': [for (final e in d.emails) {'v': e.address}],
      if (birthday != null)
        'birthday': '${birthday.year?.toString().padLeft(4, '0') ?? '-'}-${birthday.month.toString().padLeft(2, '0')}-${birthday.day.toString().padLeft(2, '0')}',
      if (org?.name != null && org!.name!.isNotEmpty) 'company': org.name,
      if (org?.jobTitle != null && org!.jobTitle!.isNotEmpty) 'job': org.jobTitle,
      if (d.addresses.isNotEmpty && (d.addresses.first.formatted ?? '').isNotEmpty) 'address': d.addresses.first.formatted,
      if (d.notes.isNotEmpty && d.notes.first.note.isNotEmpty) 'notes': d.notes.first.note,
    };
  }

  /// Crée le contact dans le téléphone (compte Google par défaut) et renvoie son identifiant.
  static Future<String?> create(String name, Map<String, dynamic> card) async {
    if (!await hasPermission() && !await requestPermission()) return null;
    final parts = name.trim().split(RegExp(r'\s+'));
    final b = parseBirthday(card['birthday'] as String?);
    try {
      return await fc.FlutterContacts.create(fc.Contact(
        name: fc.Name(first: parts.first, last: parts.length > 1 ? parts.sublist(1).join(' ') : null),
        phones: [
          for (final p in (card['phones'] as List? ?? const []))
            fc.Phone(number: '${p['v']}', label: fc.Label(p['pro'] == true ? fc.PhoneLabel.work : fc.PhoneLabel.mobile)),
        ],
        emails: [for (final e in (card['emails'] as List? ?? const [])) fc.Email(address: '${e['v']}')],
        events: [
          if (b != null) fc.Event(year: b.$1, month: b.$2, day: b.$3, label: const fc.Label(fc.EventLabel.birthday)),
        ],
        organizations: [
          if (card['company'] != null || card['job'] != null)
            fc.Organization(name: card['company'] as String?, jobTitle: card['job'] as String?),
        ],
      ));
    } catch (_) {
      return null;
    }
  }
}

/// « 1990-05-12 » ou « --05-12 » (sans année) → (année?, mois, jour).
/// Comprend aussi « 12/05/1990 », tapé dans l'ancien champ avant qu'il soit au format français.
(int?, int, int)? parseBirthday(String? s) {
  if (s == null) return null;
  var m = RegExp(r'^(\d{4}|-+)-(\d{1,2})-(\d{1,2})$').firstMatch(s.trim());
  if (m == null) {
    final iso = s.contains('/') ? birthdayFromInput(s) : null;
    return iso == null ? null : parseBirthday(iso);
  }
  final month = int.parse(m.group(2)!), day = int.parse(m.group(3)!);
  if (month < 1 || month > 12 || day < 1 || day > 31) return null;
  return (int.tryParse(m.group(1)!), month, day);
}

/// Saisie « jour/mois/année » (année facultative, « 90 » accepté) → format enregistré ; null si la date n'existe pas.
String? birthdayFromInput(String s, {DateTime? now}) {
  final m = RegExp(r'^(\d{1,2})[/. -](\d{1,2})(?:[/. -](\d{4}|\d{2})?)?$').firstMatch(s.trim());
  if (m == null) return null;
  final t = now ?? DateTime.now();
  final d = int.parse(m.group(1)!), mo = int.parse(m.group(2)!);
  var y = int.tryParse(m.group(3) ?? '');
  if (y != null && y < 100) y += y <= t.year % 100 ? t.year ~/ 100 * 100 : t.year ~/ 100 * 100 - 100;
  final date = DateTime(y ?? 2000, mo, d); // 2000 : bissextile, le 29 février sans année est accepté
  if (date.month != mo || date.day != d || (y != null && (y < 1900 || date.isAfter(t)))) return null;
  String two(int n) => n.toString().padLeft(2, '0');
  return '${y ?? '-'}-${two(mo)}-${two(d)}';
}

/// Format enregistré → « 12/05/1990 » ou « 12/05 » pour le champ de saisie.
String birthdayToInput(String? s) {
  final b = parseBirthday(s);
  if (b == null) return s ?? '';
  final (y, m, d) = b;
  return '${d.toString().padLeft(2, '0')}/${m.toString().padLeft(2, '0')}${y != null ? '/$y' : ''}';
}

/// Place les barres toutes seules : « 12051990 » → « 12/05/1990 ».
class BirthdayInputFormatter extends TextInputFormatter {
  const BirthdayInputFormatter();
  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    final t = newValue.text;
    // effacement ou correction au milieu : on ne touche à rien
    if (t.length <= oldValue.text.length || newValue.selection.end != t.length) return newValue;
    final parts = [''];
    for (final c in t.split('')) {
      final last = parts.length == 3;
      if (RegExp(r'\d').hasMatch(c)) {
        if (last && parts.last.length == 4) continue;
        parts.last += c;
        if (!last && parts.last.length == 2) parts.add('');
      } else if (!last && parts.last.isNotEmpty) {
        parts.last = parts.last.padLeft(2, '0');
        parts.add('');
      }
    }
    final out = parts.join('/');
    return TextEditingValue(text: out, selection: TextSelection.collapsed(offset: out.length));
  }
}

const _months = ['janvier', 'février', 'mars', 'avril', 'mai', 'juin', 'juillet', 'août', 'septembre', 'octobre', 'novembre', 'décembre'];

/// « 12 mai 1990 (35 ans) »
String formatBirthday(String? s, {DateTime? now}) {
  final b = parseBirthday(s);
  if (b == null) return s ?? '';
  final (y, m, d) = b;
  final t = now ?? DateTime.now();
  var text = '$d ${_months[m - 1]}${y != null ? ' $y' : ''}';
  if (y != null) {
    var age = t.year - y;
    if (t.month < m || (t.month == m && t.day < d)) age--;
    text += ' ($age ans)';
  }
  return text;
}

bool isBirthdayToday(String? s, {DateTime? now}) {
  final b = parseBirthday(s);
  final t = now ?? DateTime.now();
  return b != null && b.$2 == t.month && b.$3 == t.day;
}
