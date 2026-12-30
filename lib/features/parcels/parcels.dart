import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../core/app.dart';
import '../mail/mail_service.dart';

/// Colis repérés dans les messages et les e-mails de livraison : « arrive aujourd'hui », « à retirer ».
/// Tout se fait sur l'appareil. Les faux messages de livraison sont très courants : dans le doute, on se tait.

enum ParcelState { today, tomorrow, later, pickup, delivered }

/// Nom affiché, mots qui l'annoncent, domaines d'e-mail acceptés.
const _carriers = <(String, String, List<String>)>[
  ('Mondial Relay', r'mondial\s*relay', ['mondialrelay.fr', 'mondialrelay.com']),
  ('Chronopost', r'chronopost|chrono\s*relais', ['chronopost.fr', 'chronopost.com']),
  ('Colissimo', r'colissimo|la\s*poste', ['laposte.fr', 'laposte.net', 'laposte.info', 'colissimo.fr']),
  ('Relais Colis', r'relais\s*colis', ['relaiscolis.com', 'relaiscolis.fr']),
  ('Colis Privé', r'colis\s*priv[ée]', ['colisprive.com', 'colisprive.fr']),
  ('DPD', r'\bdpd\b|predict', ['dpd.fr', 'dpd.com']),
  ('GLS', r'\bgls\b', ['gls-france.com', 'gls-group.eu', 'gls-group.com']),
  ('UPS', r'\bups\b', ['ups.com']),
  ('DHL', r'\bdhl\b', ['dhl.com', 'dhl.fr', 'dhl.de']),
  ('FedEx', r'\bfedex\b|\btnt\b', ['fedex.com', 'tnt.com']),
  ('GEODIS', r'\bgeodis\b', ['geodis.com', 'geodis.fr']),
  ('Amazon', r'\bamazon\b', ['amazon.fr', 'amazon.com', 'amazon.de', 'amazon.es', 'amazon.it']),
  ('Vinted', r'\bvinted\b', ['vinted.fr', 'vinted.com']),
];

final _carrierRe = [for (final c in _carriers) RegExp(c.$2, caseSensitive: false)];

/// Colissimo (6A12345678901) ou numéro international (LA123456789FR), suivis sur le site de La Poste.
final _tracking = RegExp(r'\b(\d[A-Z]\d{11}|[A-Z]{2}\d{9}[A-Z]{2})\b');

final _subject = RegExp(r"\b(colis|livraison|livr[ée]e?s?|livreur|commande|paquet|package|delivery|relais|consigne|locker)(?![\wàâéèêëîïôùûç])",
    caseSensitive: false);
final _money = RegExp(
    r"\b(frais|payer|paye[zr]|paiement|r[ée]gler|r[ée]glez|affranchi\w*|douane|suspendu|bloqu[ée]|adresse (incorrecte|incompl[èe]te|erron[ée]e)|mettre [àa] jour|num[ée]ro (de rue )?manquant)(?![\wàâéèêëîïôùûç])|\d\s?€",
    caseSensitive: false);
final _link = RegExp(r'(https?://|www\.)\S+|\b[\w-]+\.(top|xyz|info|click|shop|online|site|cc|vip|icu|life|live)\b/?\S*', caseSensitive: false);

final _delivered = RegExp(
    r"\b(a|ont|vient d['’]|viennent d['’]) ?(bien )?([ée]t[ée] |[êe]tre )?(bien )?(livr[ée]|remis|distribu[ée]|retir[ée]|r[ée]cup[ée]r[ée])e?s?(?![\wàâéèêëîïôùûç])|\blivraison (effectu[ée]e|termin[ée]e|r[ée]ussie)|^(colis )?livr[ée]e?(?![\wàâéèêëîïôùûç])|\bbien livr[ée]|\b(was|been) delivered\b|^delivered\b",
    caseSensitive: false);
final _notDone = RegExp(r"n['’ ](a|ont) (pas|pu)|pas pu|impossible|absent|[ée]chec|manqu[ée]", caseSensitive: false);
final _pickup = RegExp(
    r"([àa] retirer|retirer (votre|ton|le) colis|(est|sont) (arriv[ée]s?|disponibles?) (en|au|dans|chez|[àa])|disponibles? (en|au|dans (votre|le)) (point|relais|bureau|consigne|locker|casier)|vous attend(ent)?|t'attend|code de retrait|pr[êe]t [àa] [êe]tre (retir[ée]|r[ée]cup[ée]r[ée])|ready for (pickup|collection))",
    caseSensitive: false);
final _today = RegExp(
    r"(aujourd['’]?\s?hui|ce jour\b|ce matin|cet apr[èe]s-midi|en cours de livraison|out for delivery|arrive bient[ôo]t|avant \d{1,2}\s?h|entre \d{1,2}\s?[h:]\d{0,2} et \d{1,2}\s?[h:]|\btoday\b)",
    caseSensitive: false);
final _tomorrow = RegExp(r'\b(demain|tomorrow)\b', caseSensitive: false);
final _arrives = RegExp(
    r"(livr[ée]|livraison|arriv|delivery|livreur|pr[ée]sent[ée])", caseSensitive: false);

const _months = ['janvier', 'fevrier', 'mars', 'avril', 'mai', 'juin', 'juillet', 'aout', 'septembre', 'octobre', 'novembre', 'decembre'];
final _longDate = RegExp('\\b(\\d{1,2})(?:er)? (${_months.join('|')})\\b');
final _shortDate = RegExp(r'\b(\d{1,2})/(\d{1,2})(?:/(\d{2,4}))?\b');

DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

/// Jour écrit dans le message (« le 31 décembre », « 31/12 »), proche de la date d'envoi.
DateTime? _dateIn(String text, DateTime sent) {
  int? d, m;
  final long = _longDate.firstMatch(AppStore.normalize(text));
  if (long != null) {
    d = int.parse(long.group(1)!);
    m = _months.indexOf(long.group(2)!) + 1;
  } else {
    final short = _shortDate.firstMatch(text);
    if (short == null) return null;
    d = int.parse(short.group(1)!);
    m = int.parse(short.group(2)!);
  }
  if (m < 1 || m > 12 || d < 1 || d > 31) return null;
  for (final y in [sent.year, sent.year + 1]) {
    final at = DateTime(y, m, d);
    final gap = at.difference(_day(sent)).inDays;
    if (gap >= -1 && gap <= 30) return at;
  }
  return null;
}

class Parcel {
  final String carrier;
  final ParcelState state;
  /// Jour de livraison annoncé (aujourd'hui, demain ou plus tard).
  final DateTime? day;
  final DateTime sent;
  final String? tracking;
  final String text;
  final String from;
  final String? roomId;
  final MailItem? mail;
  const Parcel(
      {required this.carrier, required this.state, required this.sent, required this.text, required this.from, this.day, this.tracking, this.roomId, this.mail});

  /// Un colis = son numéro, sinon son transporteur.
  String get key => tracking ?? carrier;

  Uri? get trackUrl => tracking == null ? null : Uri.https('www.laposte.fr', '/outils/suivre-vos-envois', {'code': tracking!});
}

/// Lit une annonce de livraison. null = pas une livraison, message douteux, ou rien d'utile à afficher.
Parcel? parseParcel(String text, {required DateTime sent, required String from, String? fromEmail, String? roomId, MailItem? mail}) {
  final t = text.replaceAll('\n', ' ').trim();
  if (t.length > 1200) return null;
  final hasSubject = _subject.hasMatch(t);
  int i;
  if (fromEmail != null) {
    // e-mail : seul le vrai domaine du transporteur ou de la boutique compte, jamais le nom affiché
    final domain = fromEmail.toLowerCase().split('@').last;
    i = _carriers.indexWhere((c) => c.$3.any((d) => domain == d || domain.endsWith('.$d')));
  } else {
    i = _carrierRe.indexWhere((r) => r.hasMatch(t) || r.hasMatch(from));
    // arnaque classique : un lien, et un paiement ou une adresse « à corriger »
    if (_money.hasMatch(t) && _link.hasMatch(t)) return null;
  }
  if (i < 0 || !(hasSubject || _tracking.hasMatch(t))) return null;
  final tracking = _tracking.firstMatch(t)?.group(0);
  Parcel make(ParcelState s, [DateTime? day]) => Parcel(
      carrier: _carriers[i].$1, state: s, day: day, sent: sent, tracking: tracking, text: t, from: from, roomId: roomId, mail: mail);

  final clean = t.replaceAll(_link, ' ');
  if (_delivered.hasMatch(clean) && !_notDone.hasMatch(clean) && !_pickup.hasMatch(clean)) return make(ParcelState.delivered);
  if (_pickup.hasMatch(clean)) return make(ParcelState.pickup);
  if (_notDone.hasMatch(clean) || !_arrives.hasMatch(clean)) return null;
  if (_tomorrow.hasMatch(clean)) return make(ParcelState.tomorrow, _day(sent).add(const Duration(days: 1)));
  final day = _dateIn(clean, sent);
  if (day != null) return make(ParcelState.later, day);
  if (_today.hasMatch(clean)) return make(ParcelState.today, _day(sent));
  return null;
}

/// Un expéditeur de SMS crédible : numéro court ou nom (« Chronopost »), pas un mobile inconnu.
bool trustedSender(String name) {
  final c = name.replaceAll(RegExp(r'[\s.\-()]'), '');
  return !RegExp(r'^(\+|00)?\d{7,15}$').hasMatch(c);
}

/// Ce qu'il faut montrer maintenant : dernier état de chaque colis, sans les livrés, les passés ni les effacés.
List<Parcel> parcelsToShow(Iterable<Parcel> all, DateTime now, Map<String, int> done) {
  final last = <String, Parcel>{};
  for (final p in [...all]..sort((a, b) => a.sent.compareTo(b.sent))) {
    if (p.sent.isAfter(now.add(const Duration(minutes: 5)))) continue;
    // « livré » sans numéro : le colis de ce transporteur est arrivé
    if (p.state == ParcelState.delivered && p.tracking == null) last.removeWhere((_, x) => x.carrier == p.carrier);
    // même colis annoncé avec puis sans numéro (SMS et e-mail) : une seule ligne
    if (p.tracking != null) last.remove(p.carrier);
    if (p.tracking == null) last.removeWhere((_, x) => x.carrier == p.carrier && p.sent.difference(x.sent).inDays < 3);
    last[p.key] = p;
  }
  final today = _day(now);
  final out = [
    for (final p in last.values)
      if (p.state != ParcelState.delivered &&
          (done[p.key] ?? 0) < p.sent.millisecondsSinceEpoch &&
          (p.state == ParcelState.pickup ? now.difference(p.sent).inDays < 10 : !(p.day ?? today).isBefore(today)))
        p,
  ];
  int rank(Parcel p) => p.state == ParcelState.pickup ? 1 : (p.day == today ? 0 : 2);
  return out..sort((a, b) => rank(a) != rank(b) ? rank(a) - rank(b) : (a.day ?? a.sent).compareTo(b.day ?? b.sent));
}

const _weekdays = ['lundi', 'mardi', 'mercredi', 'jeudi', 'vendredi', 'samedi', 'dimanche'];

/// « Ton colis Chronopost arrive aujourd'hui ».
String parcelTitle(Parcel p, DateTime now) {
  if (p.state == ParcelState.pickup) return 'Colis ${p.carrier} à retirer';
  final gap = p.day == null ? 0 : DateTime.utc(p.day!.year, p.day!.month, p.day!.day).difference(DateTime.utc(now.year, now.month, now.day)).inDays;
  final when = switch (gap) {
    <= 0 => 'aujourd\'hui',
    1 => 'demain',
    < 7 => _weekdays[p.day!.weekday - 1],
    _ => 'le ${p.day!.day}/${p.day!.month.toString().padLeft(2, '0')}',
  };
  return 'Ton colis ${p.carrier} arrive $when';
}

/// Lit les conversations (déjà sur l'appareil) et, de temps en temps, les derniers e-mails.
/// Chaque source peut échouer seule : sans e-mails, les SMS suffisent.
class Parcels extends ChangeNotifier {
  Parcels._();
  static final instance = Parcels._();

  List<Parcel> _mails = [];
  DateTime? _mailsAt;
  bool _loading = false;
  List<Parcel>? _msgs;
  String _stamp = '';

  @visibleForTesting
  void debugMails(List<Parcel> l) {
    _mails = l;
    _mailsAt = DateTime.now();
    notifyListeners();
  }

  List<Parcel> current({DateTime? now}) {
    // démarrage : tout l'historique arrive juste après l'accueil, on attend de savoir qui écrit vraiment
    if (!store.settings.parcelBanner || !store.complete) return const [];
    unawaited(refreshMails());
    return parcelsToShow([..._messages(), ..._mails], now ?? DateTime.now(), store.data.parcelDone);
  }

  List<Parcel> _messages() {
    final stamp = '${store.syncCount}|${store.rooms.length}|${store.data.blocked.length}';
    if (_msgs != null && stamp == _stamp) return _msgs!;
    _stamp = stamp;
    final since = DateTime.now().subtract(const Duration(days: 14)).millisecondsSinceEpoch;
    final out = <Parcel>[];
    for (final c in store.contacts(focus: false)) {
      if (c.lastTs < since) break;
      if (c.rooms.any(store.isGroup)) continue;
      // un proche qui parle d'un colis n'est pas un transporteur
      if (c.rooms.any((r) => r.timeline.any((m) => m.mine)) || !trustedSender(c.name)) continue;
      for (final r in c.rooms) {
        for (final m in r.timeline.reversed) {
          if (m.ts < since) break;
          if (m.mine || m.deleted || (m.msgtype != 'm.text' && m.msgtype != 'm.notice')) continue;
          final p = parseParcel(m.body, sent: DateTime.fromMillisecondsSinceEpoch(m.ts), from: c.name, roomId: r.id);
          if (p != null) out.add(p);
        }
      }
    }
    return _msgs = out;
  }

  /// Derniers e-mails (expéditeur et objet seulement), au plus toutes les 20 minutes, appli ouverte.
  Future<void> refreshMails() async {
    final at = _mailsAt;
    if (_loading || !MailService.supported || !store.loggedIn) return;
    if (at != null && DateTime.now().difference(at) < const Duration(minutes: 20)) return;
    _loading = true;
    _mailsAt = DateTime.now();
    try {
      await store.loadMailConfig();
      final since = DateTime.now().subtract(const Duration(days: 14));
      final out = <Parcel>[];
      var failed = false;
      for (final a in store.mailAccounts) {
        try {
          for (final m in await MailService.inbox(MailAccount.fromJson(a), count: 60)) {
            if (m.date.isBefore(since)) continue;
            final p = parseParcel(m.subject, sent: m.date.toLocal(), from: m.fromName, fromEmail: m.fromEmail, mail: m);
            if (p != null) out.add(p);
          }
        } catch (_) {
          failed = true;
        }
      }
      if (!failed || out.isNotEmpty) _mails = out;
      if (out.isNotEmpty) notifyListeners();
    } catch (_) {
    } finally {
      _loading = false;
    }
  }
}
