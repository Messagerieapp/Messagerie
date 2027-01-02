import '../broadcast/broadcast_page.dart';
import 'package:flutter/material.dart';

import '../../core/app.dart';
import '../ai/ai_access_page.dart';
import '../auth/recovery.dart';
import '../car/car_mode.dart';
import '../chat/chat_background.dart';
import '../chat/quick_replies.dart';
import '../contacts/blocked_page.dart';
import '../contacts/pub.dart';
import '../contacts/tags.dart';
import '../help/guide_page.dart';
import '../mail/mail_page.dart';
import '../networks/networks_page.dart';
import '../notifications/dnd.dart';
import '../notifications/duplicates_page.dart';
import '../notifications/notifications.dart';
import '../notifications/watch.dart';
import '../tidy/regroup_page.dart';
import '../tidy/tidy_page.dart';
import '../update/release_notes.dart';
import 'my_apps_page.dart';
import 'permissions_page.dart';
import '../home/home_tabs.dart';
import 'settings_page.dart';

/// Un réglage trouvable par la recherche : une sous-page, ou une section de la page Réglages.
class SettingsEntry {
  final String title;
  final String where; // où il se trouve, en clair
  final IconData icon;
  final List<String> words; // synonymes (« pub » → Étiquettes)
  final Widget Function()? page;
  final String? section; // titre de la section de Réglages
  const SettingsEntry(this.title, this.where, this.icon, this.words, {this.page, this.section});
}

final List<SettingsEntry> settingsIndex = [
  SettingsEntry('Étiquettes', 'Réglages › Pro / perso', Icons.label_outline,
      ['pub', 'publicite', 'promo', 'etiquette', 'label', 'tag', 'pro', 'perso', 'famille', 'masquer', 'cacher', 'tout', 'categorie'],
      page: () => const TagsPage()),
  SettingsEntry('Mailing (message à plusieurs)', 'Accueil › ⋮', Icons.forward_to_inbox_outlined,
      ['mailing', 'plusieurs', 'groupe', 'envoi', 'diffusion', 'liste', 'voeux', 'nouvel an', 'bonne annee', 'invitation', 'tous'],
      page: () => const BroadcastPage()),
  SettingsEntry('Suggestions Pub', 'Accueil › ⋮', Icons.campaign_outlined, ['pub', 'publicite', 'promo', 'spam', 'marketing'],
      page: () => const PubSuggestionsPage()),
  SettingsEntry('Thème, couleurs et bulles', 'Réglages › Apparence', Icons.palette_outlined,
      ['theme', 'mode', 'sombre', 'clair', 'nuit', 'dark', 'couleur', 'accent', 'bulle', 'apparence', 'fond', 'style', 'police', 'taille'],
      section: 'Apparence'),
  SettingsEntry('Fond des conversations', 'Réglages › Apparence', Icons.wallpaper_rounded,
      ['fond', 'ecran', 'photo', 'image', 'arriere-plan', 'wallpaper', 'couleur', 'conversation'],
      page: () => const BackgroundPage()),
  SettingsEntry('Couleur de chaque réseau', 'Réglages', Icons.color_lens_outlined,
      ['couleur', 'reseau', 'whatsapp', 'messenger', 'instagram', 'sms'], section: 'Couleur de chaque réseau'),
  SettingsEntry('Mes réseaux', 'Réglages › Messageries', Icons.hub_outlined,
      ['reseau', 'connecter', 'whatsapp', 'instagram', 'messenger', 'facebook', 'sms', 'signal', 'slack', 'twitter', 'bluesky', 'linkedin', 'compte'],
      page: () => const NetworksPage()),
  SettingsEntry('E-mail', 'Réglages › Messageries', Icons.mail_outline, ['mail', 'gmail', 'boite', 'imap', 'courriel', 'outlook'],
      page: () => const MailAccountsPage()),
  SettingsEntry('Réponses rapides', 'Réglages › Conversations', Icons.bolt_rounded,
      ['reponse', 'rapide', 'suggestion', 'message', 'tout pret', 'modele', 'raccourci'], page: () => const QuickRepliesPage()),
  SettingsEntry('Onglets de l\'accueil', 'Réglages › Conversations', Icons.tab_outlined,
      ['onglet', 'accueil', 'cloud', 'liste', 'courses', 'mail', 'ordre', 'haut', 'fichier', 'photo', 'document'],
      page: () => const HomeTabsPage()),
  SettingsEntry('Accueil et favoris', 'Réglages › Conversations', Icons.home_outlined,
      ['accueil', 'favori', 'etoile', 'bulles', 'onglet', 'conversation'], section: 'Conversations'),
  SettingsEntry('Agenda dans le bandeau', 'Réglages › Conversations', Icons.event_outlined,
      ['agenda', 'calendrier', 'google', 'rendez-vous', 'rdv', 'evenement', 'bandeau', 'calendar'], section: 'Conversations'),
  SettingsEntry('Colis dans le bandeau', 'Réglages › Conversations', Icons.inventory_2_outlined,
      ['colis', 'livraison', 'paquet', 'suivi', 'bandeau', 'poste', 'amazon'], section: 'Conversations'),
  SettingsEntry('Proposer la traduction', 'Réglages › Conversations', Icons.translate_rounded,
      ['traduire', 'traduction', 'langue', 'anglais', 'etranger'], section: 'Conversations'),
  if (Notifications.isAndroid)
    SettingsEntry('Mode voiture', 'Réglages › Notifications', Icons.directions_car_outlined,
        ['voiture', 'conduite', 'bluetooth', 'auto', 'android auto', 'lire', 'voix', 'haute', 'vocal'],
        page: () => const CarModePage()),
  SettingsEntry('Rappel de réponse', 'Réglages › Conversations', Icons.mark_chat_unread_outlined,
      ['rappel', 'repondre', 'reponse', 'question', 'oubli', 'bandeau'], section: 'Conversations'),
  SettingsEntry('Annuler un envoi', 'Réglages › Conversations', Icons.undo_rounded,
      ['annuler', 'envoi', 'envoyer', 'erreur', 'secondes', 'delai'], section: 'Conversations'),
  SettingsEntry('Copier le code', 'Réglages › Notifications', Icons.password_rounded,
      ['code', 'sms', 'banque', 'copier', 'verification', 'notification'], section: 'Notifications'),
  if (Notifications.isAndroid)
    SettingsEntry('Durée du bandeau', 'Réglages › Notifications', Icons.timer_outlined,
        ['duree', 'bandeau', 'notification', 'notif', 'temps', 'secondes', 'longtemps', 'popup'], section: 'Notifications'),
  SettingsEntry('Conversations bloquées', 'Réglages › Conversations', Icons.block, ['bloquer', 'bloque', 'spam', 'harcelement', 'indesirable'],
      page: () => const BlockedPage()),
  SettingsEntry('Pro / perso et horaires', 'Réglages', Icons.work_outline,
      ['pro', 'perso', 'travail', 'boulot', 'horaire', 'journee', 'mode', 'off', 'week-end'], section: 'Pro / perso'),
  SettingsEntry('Contacts du téléphone', 'Réglages', Icons.contacts_outlined, ['contact', 'repertoire', 'telephone', 'carnet'],
      section: 'Contacts du téléphone'),
  SettingsEntry('Stockage, photos et vocaux', 'Réglages', Icons.sd_storage_outlined,
      ['stockage', 'espace', 'photo', 'vocal', 'enregistrer', 'galerie', 'copie', 'memoire'], section: 'Stockage'),
  SettingsEntry('Notifications', 'Réglages', Icons.notifications_outlined,
      ['notification', 'notif', 'son', 'silence', 'ne pas deranger', 'nuit', 'sonnerie', 'vibreur', 'alerte', 'connectee'],
      section: 'Notifications'),
  SettingsEntry('Ne pas déranger', 'Réglages › Notifications', Icons.bedtime_outlined,
      ['ne pas deranger', 'deranger', 'nuit', 'dormir', 'sommeil', 'silence', 'planifier', 'horaire', 'plage', 'pause'],
      page: () => const DndPage()),
  SettingsEntry('Une seule notification', 'Réglages › Notifications', Icons.notifications_paused_outlined,
      ['doublon', 'double', 'notification', 'deux fois'], page: () => const DuplicatesPage()),
  SettingsEntry('Montre connectée', 'Réglages › Notifications', Icons.watch_outlined, ['montre', 'watch', 'wear', 'galaxy', 'garmin', 'notification', 'notif'],
      page: () => const WatchPage()),
  SettingsEntry('Autorisations', 'Réglages', Icons.verified_user_outlined,
      ['autorisation', 'permission', 'batterie', 'optimisation', 'arriere-plan', 'acces'], page: () => const PermissionsPage()),
  SettingsEntry('Mises à jour', 'Réglages', Icons.system_update_rounded,
      ['mise a jour', 'maj', 'update', 'version', 'donnees mobiles', 'automatique'], section: 'Mises à jour'),
  SettingsEntry('Notes de version', 'Réglages', Icons.auto_awesome_outlined, ['nouveaute', 'notes', 'patch', 'changelog', 'version'],
      page: () => const ReleaseNotesPage()),
  SettingsEntry('Mes applis (web, Android)', 'Réglages', Icons.devices_outlined,
      ['appli', 'web', 'pc', 'ordinateur', 'lien', 'apk', 'installer', 'windows'], page: () => const MyAppsPage()),
  SettingsEntry('Assistant vocal « Ok Claude »', 'Réglages', Icons.mic_none_rounded,
      ['ok claude', 'assistant', 'voix', 'vocal', 'micro', 'ecoute', 'claude'], section: 'Assistant vocal'),
  SettingsEntry('Connexion IA', 'Réglages › Plus', Icons.smart_toy_outlined, ['ia', 'claude', 'intelligence', 'mcp', 'connecteur'],
      page: () => const AiAccessPage()),
  SettingsEntry('Guide', 'Réglages › Plus', Icons.help_outline, ['aide', 'guide', 'tuto', 'comment', 'astuce'],
      page: () => const GuidePage()),
  SettingsEntry('Regrouper mes contacts', 'Réglages › Plus', Icons.merge_type, ['fusionner', 'regrouper', 'doublon', 'contact'],
      page: () => const RegroupPage()),
  SettingsEntry('Faire le tri', 'Réglages › Plus', Icons.cleaning_services_outlined, ['tri', 'nettoyer', 'menage', 'ranger'],
      page: () => const TidyPage()),
  SettingsEntry('GIF', 'Réglages › Plus', Icons.gif_box_outlined, ['gif', 'giphy', 'animation'], section: 'Plus'),
  SettingsEntry('Mot de passe', 'Réglages › Plus', Icons.password, ['mot de passe', 'password', 'mdp', 'securite'], section: 'Plus'),
  SettingsEntry('E-mail de secours', 'Réglages › Plus', Icons.mark_email_read_outlined,
      ['secours', 'recuperation', 'oubli', 'mot de passe'], page: () => const RecoveryEmailPage()),
];

/// Les réglages qui correspondent à la recherche (titre ou synonyme), les plus proches d'abord.
List<SettingsEntry> searchSettings(String query) {
  final q = AppStore.normalize(query).trim();
  if (q.length < 2) return const [];
  final scored = <(int, SettingsEntry)>[];
  // plusieurs mots (« mode sombre », « notif montre ») : chacun doit trouver sa place
  final tokens = q.split(' ').where((x) => x.length >= 2).toList();
  for (final e in settingsIndex) {
    final t = AppStore.normalize(e.title);
    // synonymes écrits comme on les tape (« arrière-plan », « week-end ») : comparés sans accents ni tirets
    final words = e.words.map(AppStore.normalize).toList();
    final all = {...t.split(' '), for (final w in words) ...w.split(' ')};
    bool tokenOk(String k) => all.any((w) => w.startsWith(k) || (k.length >= 4 && k.startsWith(w) && w.length >= 3));
    var score = 0;
    if (t.startsWith(q)) {
      score = 3;
    } else if (t.contains(q)) {
      score = 2;
    } else if (tokens.length > 1) {
      // plusieurs mots : tous doivent correspondre (« mode sombre » ne doit pas trouver « mode pro »)
      if (tokens.every(tokenOk)) score = 1;
    } else if (words.any((w) => w.startsWith(q) || (q.length >= 4 && q.startsWith(w)))) {
      score = 1;
    }
    if (score > 0) scored.add((score, e));
  }
  scored.sort((a, b) => b.$1.compareTo(a.$1));
  return [for (final s in scored) s.$2];
}

void openSettingsEntry(BuildContext context, SettingsEntry e) {
  final nav = Navigator.of(context);
  if (e.page != null) {
    nav.push(MaterialPageRoute(builder: (_) => e.page!()));
  } else {
    nav.push(MaterialPageRoute(builder: (_) => SettingsPage(focusSection: e.section)));
  }
}

class SettingsResultTile extends StatelessWidget {
  final SettingsEntry entry;
  final VoidCallback onTap;
  const SettingsResultTile({super.key, required this.entry, required this.onTap});
  @override
  Widget build(BuildContext context) => ListTile(
        dense: true,
        leading: Icon(entry.icon, color: Theme.of(context).colorScheme.primary),
        title: Text(entry.title),
        subtitle: Text(entry.where),
        onTap: onTap,
      );
}

/// Recherche de l'accueil : une petite section « Réglages », en bas, jamais plus de 3 lignes.
class SettingsSearchResults extends StatelessWidget {
  final String query;
  const SettingsSearchResults({super.key, required this.query});
  @override
  Widget build(BuildContext context) {
    final r = searchSettings(query).take(3).toList();
    if (r.isEmpty) return const SizedBox.shrink();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
        child: Text('RÉGLAGES',
            style: TextStyle(fontSize: 12.5, letterSpacing: 0.4, color: Theme.of(context).colorScheme.onSurfaceVariant)),
      ),
      for (final e in r) SettingsResultTile(entry: e, onTap: () => openSettingsEntry(context, e)),
    ]);
  }
}
