import 'package:flutter/material.dart';

import 'models.dart';

/// Réglages de l'appli, enregistrés sur le serveur (données de compte Matrix) :
/// ils sont partagés entre le téléphone et le PC et se changent sans recompiler.
class AppSettings {
  static const type = 'fr.louis.messagerie.settings';

  /// 'off', 'bubbles' (ronds en haut de la liste) ou 'tab' (onglet Favoris).
  String favoritesMode;
  String homeMode; // accueil : 'switch' (choix Messages / E-mails en haut), 'messages', 'mails'
  bool suggestions;

  /// 'network' : la couleur suit le réseau ; 'custom' : couleur choisie.
  String colorMode;
  int customColor;
  String? gifApiKey;

  /// Apparence : couleur principale de l'interface, thème, couleurs par réseau.
  int accentColor;
  String themeMode; // 'system', 'light', 'dark'
  Map<String, int> networkColors;

  /// Pro / perso : 'on' (tout voir), 'auto' (pro coupé hors horaires), 'work_off' (pro coupé sauf exceptions),
  /// 'all_off' (pro coupé, exceptions comprises).
  String focusMode;
  /// Séparation pro / perso (valise, puce Pro, Off travail, horaires). null = pas encore choisi.
  bool? proSplit;
  int workStart; // minutes depuis minuit (8h00 = 480)
  int workEnd; // 17h00 = 1020
  List<int> workDays; // 1 = lundi … 7 = dimanche

  /// Stockage : copie des conversations sur l'appareil, dossier où enregistrer photos et vocaux.
  bool localCopy;
  String mediaFolder; // 'downloads', 'ask', 'none'

  /// Notifications : réactions (« Marie a réagi 👍 à ton message »), e-mails ('off', 'important', 'all'),
  /// expéditeurs importants (adresses en minuscules).
  bool notifyReactions;
  /// Rendez-vous du jour de l'agenda (Google Agenda du téléphone) dans le bandeau de l'accueil.
  bool agendaBanner;
  /// « Tu n'as pas répondu à Marie » dans le bandeau : au bout de combien d'heures (0 = jamais).
  int replyReminderHours;
  /// « Annuler » après l'envoi d'un message : pendant combien de secondes (0 = envoi immédiat).
  int undoSendSeconds;
  /// Bouton « Copier le code » sur la notification d'un message qui contient un code.
  bool copyCodes;
  /// Bandeau d'une notification en haut de l'écran (Android) : combien de secondes, 0 = durée d'Android (5 s environ).
  int bannerSeconds;
  /// Colis attendus dans le bandeau de l'accueil ; « Traduire » sous les messages étrangers (Android).
  bool parcelBanner;
  bool translateButton;
  /// Fond de toutes les conversations (voir ChatBg), null = aucun.
  String? chatBackground;
  String mailNotify;
  List<String> importantSenders;

  /// Onglets en haut de l'accueil (Messages, E-mails, Cloud, Listes…) : lesquels, dans quel ordre, ce que
  /// chacun montre. Vide = réglage par défaut (déduit de [homeMode]). Voir features/home/home_tabs.dart.
  List<Map<String, dynamic>> homeTabs;

  AppSettings({
    this.favoritesMode = 'bubbles',
    this.homeMode = 'switch',
    this.suggestions = true,
    this.colorMode = 'network',
    this.customColor = 0xFF7C4DFF,
    this.gifApiKey,
    this.accentColor = 0xFF0A84FF,
    this.themeMode = 'system',
    Map<String, int>? networkColors,
    this.focusMode = 'on',
    this.proSplit,
    this.workStart = 480,
    this.workEnd = 1020,
    List<int>? workDays,
    this.localCopy = true,
    this.mediaFolder = 'downloads',
    this.notifyReactions = true,
    this.agendaBanner = true,
    this.replyReminderHours = 3,
    this.undoSendSeconds = 5,
    this.copyCodes = true,
    this.bannerSeconds = 10,
    this.chatBackground,
    this.parcelBanner = true,
    this.translateButton = true,
    this.mailNotify = 'off',
    List<String>? importantSenders,
    List<Map<String, dynamic>>? homeTabs,
  })  : homeTabs = homeTabs ?? [],
        importantSenders = importantSenders ?? [],
        networkColors = networkColors ?? {},
        workDays = workDays ?? [1, 2, 3, 4, 5] {
    applyNetworkColors();
  }

  void applyNetworkColors() {
    networkColorOverrides
      ..clear()
      ..addAll({
        for (final e in networkColors.entries)
          if (Network.values.any((n) => n.name == e.key)) Network.values.byName(e.key): Color(e.value)
      });
  }

  ThemeMode get flutterThemeMode => switch (themeMode) {
        'light' => ThemeMode.light,
        'dark' => ThemeMode.dark,
        _ => ThemeMode.system,
      };

  Color get custom => Color(customColor);

  static AppSettings fromJson(Map? j) {
    j ??= const {};
    return AppSettings(
      favoritesMode: (j['favoritesMode'] as String?) ?? 'bubbles',
      homeMode: (j['homeMode'] as String?) ?? 'switch',
      suggestions: (j['suggestions'] as bool?) ?? true,
      colorMode: (j['colorMode'] as String?) ?? 'network',
      customColor: (j['customColor'] as int?) ?? 0xFF7C4DFF,
      gifApiKey: j['gifApiKey'] as String?,
      accentColor: (j['accentColor'] as int?) ?? 0xFF0A84FF,
      themeMode: (j['themeMode'] as String?) ?? 'system',
      networkColors: Map<String, int>.from((j['networkColors'] as Map?) ?? const {}),
      focusMode: (j['focusMode'] as String?) ?? 'on',
      proSplit: j['proSplit'] as bool?,
      workStart: (j['workStart'] as int?) ?? 480,
      workEnd: (j['workEnd'] as int?) ?? 1020,
      workDays: (j['workDays'] as List?)?.cast<int>(),
      localCopy: (j['localCopy'] as bool?) ?? true,
      mediaFolder: (j['mediaFolder'] as String?) ?? 'downloads',
      notifyReactions: (j['notifyReactions'] as bool?) ?? true,
      agendaBanner: (j['agendaBanner'] as bool?) ?? true,
      replyReminderHours: (j['replyReminderHours'] as num?)?.toInt() ?? 3,
      undoSendSeconds: (j['undoSendSeconds'] as num?)?.toInt() ?? 5,
      copyCodes: (j['copyCodes'] as bool?) ?? true,
      bannerSeconds: (j['bannerSeconds'] as num?)?.toInt() ?? 10,
      chatBackground: j['chatBackground'] as String?,
      parcelBanner: (j['parcelBanner'] as bool?) ?? true,
      translateButton: (j['translateButton'] as bool?) ?? true,
      mailNotify: (j['mailNotify'] as String?) ?? 'off',
      importantSenders: (j['importantSenders'] as List?)?.whereType<String>().toList(),
      homeTabs: [
        for (final t in (j['homeTabs'] as List?) ?? const [])
          if (t is Map) Map<String, dynamic>.from(t)
      ],
    );
  }

  Map<String, dynamic> toJson() => {
        'favoritesMode': favoritesMode,
        'homeMode': homeMode,
        'suggestions': suggestions,
        'colorMode': colorMode,
        'customColor': customColor,
        if (gifApiKey != null && gifApiKey!.isNotEmpty) 'gifApiKey': gifApiKey,
        'accentColor': accentColor,
        'themeMode': themeMode,
        'networkColors': networkColors,
        'focusMode': focusMode,
        if (proSplit != null) 'proSplit': proSplit,
        'workStart': workStart,
        'workEnd': workEnd,
        'workDays': workDays,
        'localCopy': localCopy,
        'mediaFolder': mediaFolder,
        'notifyReactions': notifyReactions,
        'agendaBanner': agendaBanner,
        'replyReminderHours': replyReminderHours,
        'undoSendSeconds': undoSendSeconds,
        'copyCodes': copyCodes,
        'bannerSeconds': bannerSeconds,
        'chatBackground': ?chatBackground,
        'parcelBanner': parcelBanner,
        'translateButton': translateButton,
        'mailNotify': mailNotify,
        'importantSenders': importantSenders,
        if (homeTabs.isNotEmpty) 'homeTabs': homeTabs,
      };

  bool isImportantSender(String email) => importantSenders.contains(email.trim().toLowerCase());

  /// Est-on dans les horaires de travail à cet instant ?
  bool isWorkTime(DateTime t) => _isWork(workDays, workStart, workEnd, t);

  static bool _isWork(List<int> days, int start, int end, DateTime t) {
    final m = t.hour * 60 + t.minute;
    return days.contains(t.weekday) && m >= start && m < end;
  }

  /// Règle « pro coupé », lisible par le service d'arrière-plan (appli fermée) : il recalcule l'heure
  /// lui-même, sinon le mode « auto » resterait figé à l'état du dernier passage dans l'appli.
  Map<String, dynamic> get proRule => {'mode': focusMode, 'start': workStart, 'end': workEnd, 'days': workDays};

  static bool proMutedByRule(Map? r, DateTime now) {
    if (r == null) return false;
    final mode = r['mode'];
    if (mode == 'work_off' || mode == 'all_off') return true;
    if (mode != 'auto') return false;
    final days = (r['days'] as List?)?.whereType<int>().toList() ?? const [1, 2, 3, 4, 5];
    return !_isWork(days, (r['start'] as int?) ?? 480, (r['end'] as int?) ?? 1020, now);
  }

  /// Prochain début de journée de travail (ex. demain 8h00, ou lundi 8h00 le vendredi soir).
  DateTime nextWorkStart(DateTime from) {
    var d = DateTime(from.year, from.month, from.day, workStart ~/ 60, workStart % 60);
    if (!d.isAfter(from) || !workDays.contains(d.weekday)) {
      do {
        d = d.add(const Duration(days: 1));
      } while (!workDays.contains(d.weekday));
    }
    return d;
  }

  /// Le pro est-il coupé maintenant ? (les exceptions passent sauf en 'all_off')
  bool proMuted(DateTime now) => proSplit != false && proMutedRaw(now);
  bool proMutedRaw(DateTime now) => focusMode == 'work_off' || focusMode == 'all_off' || (focusMode == 'auto' && !isWorkTime(now));

  static const palette = <int>[
    0xFF0A84FF, // bleu Apple
    0xFF7C4DFF, // violet
    0xFF0A7CFF, // bleu Messenger
    0xFF00B8D4, // turquoise
    0xFF25D366, // vert
    0xFFFFB300, // ambre
    0xFFFF6D00, // orange
    0xFFE53935, // rouge
    0xFFD81B60, // rose
    0xFF546E7A, // ardoise
    0xFF212121, // noir
  ];
}

/// Données des contacts, aussi enregistrées sur le serveur.
class ContactsData {
  static const type = 'fr.louis.messagerie.contacts';

  Map<String, String> links; // salon -> clé de contact
  Map<String, String> names; // clé -> nom choisi
  Map<String, String> avatars; // clé -> mxc choisi
  Map<String, String> backgrounds; // clé -> fond de sa conversation (voir ChatBg), « none » = aucun
  List<String> favorites; // clés
  Map<String, int> trash; // clé -> date de mise à la corbeille
  List<String> dismissed; // suggestions refusées
  Map<String, int> blocked; // clé -> date du blocage (pubs, harcèlement…)
  Map<String, Map<String, dynamic>> cards; // clé -> fiche (téléphones, e-mails, anniversaire, société…)
  List<String> proRooms; // identités (salons) marquées « pro »
  List<String> exceptions; // contacts toujours visibles en mode « Off travail » (ex. le directeur)
  /// Étiquettes : clé de contact (ou « tel:<9 derniers chiffres> » pour un contact du téléphone) -> pro | perso | famille
  Map<String, String> tags;
  /// Étiquettes personnalisées : [{id, name, color (ARGB), icon}]
  List<Map<String, dynamic>> customTags;
  /// Ordre des puces de l'accueil (« all » = Tout, puis étiquettes) et puces masquées
  List<String> tagOrder;
  List<String> hiddenChips;
  /// Rappels d'anniversaire effacés d'un glisser : « clé|AAAA-MM-JJ » (revient l'année suivante)
  List<String> birthdayDone;
  /// Rappels « Tu n'as pas répondu » effacés : salon -> heure de la question (ms)
  Map<String, int> replyDone;
  /// Colis effacés du bandeau : numéro ou transporteur -> heure du message (ms)
  Map<String, int> parcelDone;
  /// Couleur choisie pour une personne dans les groupes : identifiant -> ARGB
  Map<String, int> senderColors;
  /// Options d'une étiquette : id -> [« hideAll » (pas dans Tout), « mute » (pas de notification)]
  Map<String, List<String>> tagFlags;
  /// Conversations épinglées en haut de l'accueil (clés, dans l'ordre)
  List<String> pinned;
  /// « Me le rappeler » : clé -> heure du rappel (ms)
  Map<String, int> reminders;
  /// Conversations aux notifications coupées : clé -> jusqu'à quand (ms), 0 = toujours
  Map<String, int> muted;
  /// Messages importants (étoile) : identifiant -> {r: salon, t: heure, b: aperçu}
  Map<String, Map<String, dynamic>> starred;
  /// Message épinglé en haut d'une conversation : clé du contact -> identifiant du message
  Map<String, String> pinnedMsg;
  /// Copie du message épinglé (salon, texte, heure) : il reste affiché même s'il est loin dans l'historique
  Map<String, Map<String, dynamic>> pinnedSnap;
  /// Listes en message : identifiant du message -> numéros des lignes cochées (ici, sur tous mes appareils)
  Map<String, List<int>> checks;

  ContactsData({
    Map<String, int>? muted,
    Map<String, Map<String, dynamic>>? starred,
    Map<String, String>? pinnedMsg,
    Map<String, Map<String, dynamic>>? pinnedSnap,
    Map<String, List<int>>? checks,
    List<String>? pinned,
    Map<String, int>? reminders,
    Map<String, int>? senderColors,
    Map<String, List<String>>? tagFlags,
    List<String>? tagOrder,
    List<String>? hiddenChips,
    List<String>? birthdayDone,
    Map<String, int>? replyDone,
    Map<String, int>? parcelDone,
    Map<String, String>? tags,
    List<Map<String, dynamic>>? customTags,
    Map<String, String>? links,
    Map<String, String>? names,
    Map<String, String>? avatars,
    Map<String, String>? backgrounds,
    List<String>? favorites,
    Map<String, int>? trash,
    List<String>? dismissed,
    Map<String, int>? blocked,
    Map<String, Map<String, dynamic>>? cards,
    List<String>? proRooms,
    List<String>? exceptions,
  })  : cards = cards ?? {},
        proRooms = proRooms ?? [],
        exceptions = exceptions ?? [],
        tags = tags ?? {},
        customTags = customTags ?? [],
        tagOrder = tagOrder ?? [],
        hiddenChips = hiddenChips ?? [],
        birthdayDone = birthdayDone ?? [],
        replyDone = replyDone ?? {},
        parcelDone = parcelDone ?? {},
        senderColors = senderColors ?? {},
        tagFlags = tagFlags ?? {},
        pinned = pinned ?? [],
        reminders = reminders ?? {},
        muted = muted ?? {},
        starred = starred ?? {},
        pinnedMsg = pinnedMsg ?? {},
        checks = checks ?? {},
        pinnedSnap = pinnedSnap ?? {},
        links = links ?? {},
        names = names ?? {},
        avatars = avatars ?? {},
        backgrounds = backgrounds ?? {},
        favorites = favorites ?? [],
        trash = trash ?? {},
        dismissed = dismissed ?? [],
        blocked = blocked ?? {};

  static ContactsData fromJson(Map? j) {
    j ??= const {};
    return ContactsData(
      links: Map<String, String>.from(j['links'] ?? const {}),
      names: Map<String, String>.from(j['names'] ?? const {}),
      avatars: Map<String, String>.from(j['avatars'] ?? const {}),
      backgrounds: Map<String, String>.from(j['backgrounds'] ?? const {}),
      favorites: List<String>.from(j['favorites'] ?? const []),
      pinned: List<String>.from(j['pinned'] ?? const []),
      reminders: {
        for (final e in Map<String, dynamic>.from(j['reminders'] ?? const {}).entries)
          if (e.value is num) e.key: (e.value as num).toInt()
      },
      muted: {
        for (final e in Map<String, dynamic>.from(j['muted'] ?? const {}).entries)
          if (e.value is num) e.key: (e.value as num).toInt()
      },
      starred: {
        for (final e in Map<String, dynamic>.from(j['starred'] ?? const {}).entries)
          if (e.value is Map) e.key: Map<String, dynamic>.from(e.value as Map)
      },
      pinnedMsg: {
        for (final e in Map<String, dynamic>.from(j['pinnedMsg'] ?? const {}).entries)
          if (e.value is String) e.key: e.value as String
      },
      pinnedSnap: {
        for (final e in Map<String, dynamic>.from(j['pinnedSnap'] ?? const {}).entries)
          if (e.value is Map) e.key: Map<String, dynamic>.from(e.value as Map)
      },
      checks: {
        for (final e in Map<String, dynamic>.from(j['checks'] ?? const {}).entries)
          if (e.value is List) e.key: [for (final x in e.value as List) if (x is num) x.toInt()]
      },
      trash: Map<String, int>.from(j['trash'] ?? const {}),
      dismissed: List<String>.from(j['dismissed'] ?? const []),
      blocked: Map<String, int>.from(j['blocked'] ?? const {}),
      cards: {
        for (final e in Map<String, dynamic>.from(j['cards'] ?? const {}).entries)
          if (e.value is Map) e.key: Map<String, dynamic>.from(e.value as Map)
      },
      proRooms: List<String>.from(j['proRooms'] ?? const []),
      exceptions: List<String>.from(j['exceptions'] ?? const []),
      tags: Map<String, String>.from(j['tags'] ?? const {}),
      tagOrder: List<String>.from(j['tagOrder'] ?? const []),
      hiddenChips: List<String>.from(j['hiddenChips'] ?? const []),
      birthdayDone: List<String>.from(j['birthdayDone'] ?? const []),
      parcelDone: {
        for (final e in Map<String, dynamic>.from(j['parcelDone'] ?? const {}).entries)
          if (e.value is num) e.key: (e.value as num).toInt()
      },
      replyDone: {
        for (final e in Map<String, dynamic>.from(j['replyDone'] ?? const {}).entries)
          if (e.value is num) e.key: (e.value as num).toInt()
      },
      tagFlags: {
        for (final e in Map<String, dynamic>.from(j['tagFlags'] ?? const {}).entries)
          if (e.value is List) e.key: List<String>.from(e.value as List)
      },
      senderColors: {
        for (final e in Map<String, dynamic>.from(j['senderColors'] ?? const {}).entries)
          if (e.value is num) e.key: (e.value as num).toInt()
      },
      customTags: [
        for (final t in (j['customTags'] as List?) ?? const [])
          if (t is Map) Map<String, dynamic>.from(t)
      ],
    );
  }

  Map<String, dynamic> toJson() => {
        'links': links,
        'names': names,
        'avatars': avatars,
        'backgrounds': backgrounds,
        'favorites': favorites,
        'pinned': pinned,
        'reminders': reminders,
        'muted': muted,
        'starred': starred,
        'pinnedMsg': pinnedMsg,
        'checks': checks,
        'pinnedSnap': pinnedSnap,
        'trash': trash,
        'dismissed': dismissed,
        'blocked': blocked,
        'cards': cards,
        'proRooms': proRooms,
        'exceptions': exceptions,
        'tags': tags,
        'customTags': customTags,
        'tagOrder': tagOrder,
        'hiddenChips': hiddenChips,
        'birthdayDone': birthdayDone,
        'replyDone': replyDone,
        'parcelDone': parcelDone,
        'senderColors': senderColors,
        'tagFlags': tagFlags,
      };

  /// Quand des contacts sont regroupés, leurs préférences suivent la nouvelle clé.
  void renameKey(String from, String to) {
    if (from == to) return;
    if (favorites.remove(from) && !favorites.contains(to)) favorites.add(to);
    final av = avatars.remove(from);
    if (av != null) avatars.putIfAbsent(to, () => av);
    final fond = backgrounds.remove(from);
    if (fond != null) backgrounds.putIfAbsent(to, () => fond);
    names.remove(from);
    trash.remove(from);
    final b = blocked.remove(from);
    if (b != null) blocked.putIfAbsent(to, () => b);
    final card = cards.remove(from);
    if (card != null) cards[to] = mergeCards(cards[to], card);
    if (exceptions.remove(from) && !exceptions.contains(to)) exceptions.add(to);
    final t = tags.remove(from);
    if (t != null) tags.putIfAbsent(to, () => t);
  }

  /// Fusion de deux fiches : on garde tout, sans doublon.
  static Map<String, dynamic> mergeCards(Map<String, dynamic>? a, Map<String, dynamic> b) {
    if (a == null) return b;
    final out = Map<String, dynamic>.from(a);
    for (final e in b.entries) {
      if (e.value is List) {
        final list = List<Map<String, dynamic>>.from(((out[e.key] as List?) ?? const []).map((x) => Map<String, dynamic>.from(x as Map)));
        for (final item in (e.value as List)) {
          final m = Map<String, dynamic>.from(item as Map);
          if (!list.any((x) => cardValueKey(e.key, x['v']) == cardValueKey(e.key, m['v']))) list.add(m);
        }
        out[e.key] = list;
      } else {
        out.putIfAbsent(e.key, () => e.value);
      }
    }
    return out;
  }

  /// Forme canonique d'un identifiant, pour repérer les doublons (numéro : 9 derniers chiffres).
  static String cardValueKey(String field, Object? v) {
    final s = '$v'.trim().toLowerCase();
    if (field == 'phones') {
      final d = s.replaceAll(RegExp(r'[^0-9]'), '');
      return d.length >= 9 ? d.substring(d.length - 9) : d;
    }
    return s;
  }
}


/// Messages programmés (« demain 8h00 ») ou mis en attente, partagés entre le téléphone et le PC.
class Outbox {
  static const type = 'fr.louis.messagerie.outbox';
  final List<OutboxItem> items;
  Outbox([List<OutboxItem>? items]) : items = items ?? [];

  static Outbox fromJson(Map? j) => Outbox([
        for (final x in (j?['items'] as List? ?? const []))
          if (x is Map) OutboxItem.fromJson(x),
      ]);

  Map<String, dynamic> toJson() => {'items': items.map((x) => x.toJson()).toList()};
}

class OutboxItem {
  final String id;
  final String roomId;
  final String text;
  final int? at; // null = en attente (envoi manuel)
  final String? replyTo;
  OutboxItem({required this.id, required this.roomId, required this.text, this.at, this.replyTo});

  static OutboxItem fromJson(Map j) => OutboxItem(
        id: '${j['id']}',
        roomId: '${j['roomId']}',
        text: '${j['text']}',
        at: j['at'] as int?,
        replyTo: j['replyTo'] as String?,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'roomId': roomId,
        'text': text,
        if (at != null) 'at': at,
        if (replyTo != null) 'replyTo': replyTo,
      };
}
