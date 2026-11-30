import 'package:flutter/material.dart';

/// Réglages de l'appli, enregistrés sur le serveur (données de compte Matrix) :
/// ils sont partagés entre le téléphone et le PC et se changent sans recompiler.
class AppSettings {
  static const type = 'fr.louis.messagerie.settings';

  /// 'off', 'bubbles' (ronds en haut de la liste) ou 'tab' (onglet Favoris).
  String favoritesMode;
  bool suggestions;

  /// 'network' : la couleur suit le réseau ; 'custom' : couleur choisie.
  String colorMode;
  int customColor;
  String? gifApiKey;

  AppSettings({
    this.favoritesMode = 'bubbles',
    this.suggestions = true,
    this.colorMode = 'network',
    this.customColor = 0xFF7C4DFF,
    this.gifApiKey,
  });

  Color get custom => Color(customColor);

  static AppSettings fromJson(Map? j) {
    j ??= const {};
    return AppSettings(
      favoritesMode: (j['favoritesMode'] as String?) ?? 'bubbles',
      suggestions: (j['suggestions'] as bool?) ?? true,
      colorMode: (j['colorMode'] as String?) ?? 'network',
      customColor: (j['customColor'] as int?) ?? 0xFF7C4DFF,
      gifApiKey: j['gifApiKey'] as String?,
    );
  }

  Map<String, dynamic> toJson() => {
        'favoritesMode': favoritesMode,
        'suggestions': suggestions,
        'colorMode': colorMode,
        'customColor': customColor,
        if (gifApiKey != null && gifApiKey!.isNotEmpty) 'gifApiKey': gifApiKey,
      };

  static const palette = <int>[
    0xFF7C4DFF, // violet
    0xFF0A7CFF, // bleu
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
  List<String> favorites; // clés
  Map<String, int> trash; // clé -> date de mise à la corbeille
  List<String> dismissed; // suggestions refusées
  Map<String, int> blocked; // clé -> date du blocage (pubs, harcèlement…)

  ContactsData({
    Map<String, String>? links,
    Map<String, String>? names,
    Map<String, String>? avatars,
    List<String>? favorites,
    Map<String, int>? trash,
    List<String>? dismissed,
    Map<String, int>? blocked,
  })  : links = links ?? {},
        names = names ?? {},
        avatars = avatars ?? {},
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
      favorites: List<String>.from(j['favorites'] ?? const []),
      trash: Map<String, int>.from(j['trash'] ?? const {}),
      dismissed: List<String>.from(j['dismissed'] ?? const []),
      blocked: Map<String, int>.from(j['blocked'] ?? const {}),
    );
  }

  Map<String, dynamic> toJson() => {
        'links': links,
        'names': names,
        'avatars': avatars,
        'favorites': favorites,
        'trash': trash,
        'dismissed': dismissed,
        'blocked': blocked,
      };

  /// Quand des contacts sont regroupés, leurs préférences suivent la nouvelle clé.
  void renameKey(String from, String to) {
    if (from == to) return;
    if (favorites.remove(from) && !favorites.contains(to)) favorites.add(to);
    final av = avatars.remove(from);
    if (av != null) avatars.putIfAbsent(to, () => av);
    names.remove(from);
    trash.remove(from);
    final b = blocked.remove(from);
    if (b != null) blocked.putIfAbsent(to, () => b);
  }
}
