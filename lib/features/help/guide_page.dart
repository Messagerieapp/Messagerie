import 'package:flutter/material.dart';
import '../common/scroll_memory.dart';

/// Guide d'utilisation : jamais imposé au lancement, toujours à portée (menu ⋮ et Réglages → Guide).
class GuidePage extends StatelessWidget {
  const GuidePage({super.key});

  static const _topics = <(IconData, Color, String, List<String>)>[
    (
      Icons.forum_outlined,
      Color(0xFF34C759),
      'L\'essentiel',
      [
        'Toutes tes messageries sont dans une seule liste. Les petits ronds de couleur sous la photo indiquent les réseaux de la personne (vert WhatsApp, bleu Messenger, gris SMS, rose Instagram).',
        'Les filtres en haut (Tout, WhatsApp…) n\'affichent qu\'un réseau.',
        'Une seule recherche en haut : sur Messages, tu vois les contacts puis les messages de tous les réseaux. Touche E-mails : le même texte cherche dans tes mails, sans retaper.',
        'Touche une conversation pour l\'ouvrir. Tous les messages de la personne, tous réseaux confondus, sont au même endroit.',
        'Une conversation non lue est surlignée. Appui long sur une conversation : « Marquer comme non lu » (ou lu), ou la sélectionner pour regrouper.',
      ],
    ),
    (
      Icons.send_outlined,
      Color(0xFF007AFF),
      'Écrire et répondre',
      [
        'Sous la zone de saisie, choisis le réseau qui enverra ton message.',
        'Glisse un message vers la droite ou la gauche pour y répondre.',
        'Appui long sur le fond d\'un message : réagir, répondre, renvoyer via un autre réseau, copier, supprimer. Double toucher : ❤️.',
        'Appui long sur un mot : il est surligné, étire la sélection puis touche « Copier ».',
        'Sur PC : glisse la souris sur le texte pour en sélectionner une partie, puis Ctrl+C ou clic droit. Clic droit sans sélection : le menu du message.',
        'Un message qui n\'est pas parti (réseau déconnecté…) est marqué « Non envoyé » : touche « Réessayer » ou « Autre réseau ».',
        'Un lien vidéo (YouTube, TikTok, Facebook…) s\'affiche en miniature : touche-la pour ouvrir la vidéo.',
        'Le « + » à gauche envoie une photo ou un fichier, y compris depuis Google Drive.',
        'Plusieurs photos envoyées d\'affilée forment une pile « +N » : touche-la pour les faire défiler en grand.',
        'Dans la zone de saisie : l\'appareil photo pour prendre une photo, l\'image pour envoyer des photos déjà prises (plusieurs d\'un coup). GIF et emojis sont dans le « + » à gauche, ou sur ton clavier.',
        'Sous ton dernier message : « Envoyé », puis « Lu · heure » quand la personne l\'a lu (WhatsApp, Messenger, Instagram, Signal, RCS ; pas pour les SMS classiques).',
        '« Ok Claude » (Android, Réglages → Assistant vocal) : dis-le et l\'appli Claude s\'ouvre sur une nouvelle conversation (ou directement en mode vocal si Claude est ton assistant par défaut). L\'écoute reste sur ton téléphone.',
        'Puce « Pro » en haut de la liste : seulement tes conversations pro (avec ou sans exception), et la recherche ne cherche que dedans.',
        'Un message arrive : il s\'affiche en haut de l\'écran, par-dessus tes applis. « Répondre » pour répondre sans ouvrir l\'appli ; touche la notification pour aller direct dans la conversation.',
        'Touche le micro pour enregistrer un vocal, puis touche à nouveau pour l\'envoyer.',
        'Message envoyé trop vite ? Touche « Annuler » au-dessus de la zone d\'écriture dans les 5 secondes : il ne part pas et son texte revient. Durée au choix dans Réglages → Annuler un envoi.',
        'Une question lue mais restée sans réponse revient en haut de l\'accueil au bout de 3 heures. Glisse pour l\'effacer. Réglages → Rappel de réponse.',
        'Colis : l\'appli repère les livraisons dans tes SMS et e-mails et affiche « Ton colis arrive aujourd\'hui » en haut de l\'accueil. Les messages douteux (lien et paiement demandés) sont ignorés.',
        'Fond de conversation : dans une conversation, ⋮ → Fond de conversation (photo ou couleur). Le même partout : Réglages → Fond des conversations.',
        'Mode voiture (Android) : relié au Bluetooth de la voiture, le téléphone lit les nouveaux messages à voix haute et tu réponds à la voix. Réglages → Mode voiture.',
        'Message en langue étrangère (Android) : touche « Traduire » en dessous. Tout se fait sur le téléphone.',
        'Un message contient un code (banque, site…) ? Sur le téléphone, touche « Copier le code » dans la notification.',
        'Le même message à plein de gens (« Bonne année ! ») : puce « Mailing » en haut de l\'accueil (ou ⋮ → Mailing). Crée un groupe, écris, envoie : chacun le reçoit dans sa propre conversation, sans voir les autres. Ces envois restent dans Mailing : les conversations ne remontent sur l\'accueil que si la personne répond. Bouton « Prénom » pour mettre le prénom de chacun, horloge pour programmer l\'envoi.',
        'Appui long sur le bouton Envoyer : « Programmer l\'envoi » (dans 1 heure, demain 8h00, ou jour et heure au choix). Le message part du serveur, même téléphone éteint. Touche-le au-dessus de la zone d\'écriture pour le modifier.',
      ],
    ),
    (
      Icons.merge_type,
      Color(0xFFAF52DE),
      'Regrouper une personne',
      [
        'Menu ⋮ → Regrouper mes contacts : l\'appli retrouve les personnes présentes sur plusieurs messageries (même numéro, même nom). Vérifie, puis touche « Regrouper ».',
        'Un doublon pas détecté ? « Choisir moi-même dans la liste », puis coche les conversations à réunir.',
        'Dans une conversation, le bouton « Ajouter une identité » en haut (silhouette +) relie une autre conversation ou un numéro à la personne.',
        'Pour retirer une identité : touche le nom en haut de la conversation, puis la croix « Retirer cette identité ».',
        'Étiquettes Pro, Perso, Famille : appui long sur une conversation → Étiquette (ou plusieurs d\'un coup avec Sélectionner). Dans Contacts, touche un contact du téléphone pour le classer : l\'étiquette suit quand vous commencez à discuter. Les puces Pro et Famille en haut filtrent en un clic. Les étiquettes se cumulent (ex. Ami + Famille + Pro) : le contact apparaît sous chaque puce. Appui long sur une puce en haut de l\'accueil : elles gigotent, fais-les glisser pour changer l\'ordre, puis OK. Aussi dans Réglages → Étiquettes : glisse pour choisir l\'ordre des puces (Tout compris), l\'œil les affiche ou les masque, et touche une étiquette pour ajouter (+) ou retirer (−) des contacts. Perso regroupe par défaut tous les contacts qui ne sont pas Pro. Crée tes propres étiquettes (nom, couleur, icône) dans Réglages → Étiquettes, ou directement avec « Nouvelle étiquette… ».',
        'Le téléphone en haut d\'une conversation appelle le numéro SMS de la personne (sinon son numéro WhatsApp). Appui long dessus : tous les numéros et les appels WhatsApp, Messenger…',
      'Ne pas déranger (Réglages → Notifications) : « Activer maintenant » (1 heure, jusqu\'à demain matin, ou jusqu\'à désactivation), ou « Planifier » des heures et des jours (la plage peut passer minuit). Les favoris peuvent sonner quand même. Les messages arrivent toujours, seules les alertes sont coupées.',
      'Les notifications disparaissent toutes seules dès que la conversation est lue, ici, sur un autre appareil ou dans l\'appli d\'origine.',
      'Montre connectée (Galaxy Watch, Garmin…) : Réglages → Montre connectée. Les messages y arrivent avec le nom et le réseau ; sur Galaxy Watch tu peux répondre (réponses toutes prêtes, dictée) et marquer comme lu. « Envoyer une notification d\'essai » vérifie tout en un geste.',
        'Accueil : appui long sur une conversation → Supprimer, ou Sélectionner pour en supprimer plusieurs. Le menu de tri sélectionne d\'un coup les vieilles conversations ou celles dans une autre langue.',
      ],
    ),
    (
      Icons.badge_outlined,
      Color(0xFF5856D6),
      'Fiches contact',
      [
        'Dans une conversation, touche le nom en haut pour ouvrir la fiche : numéros, e-mails, anniversaire, réseaux, lien vers le profil.',
        'Pour changer quoi que ce soit, touche d\'abord « Modifier ». Rien ne s\'efface par erreur.',
        'Un numéro ou un e-mail ne peut appartenir qu\'à une seule fiche.',
        'Les fiches sont complétées avec les contacts de ton téléphone (Google, SIM).',
        'Contacts : « Mon carnet » ne montre que les contacts de ton téléphone (et tes favoris). « Tous » ajoute ceux venus des messageries. Appui long sur un contact pour le masquer de la liste. Les filtres (numéros seuls, autre alphabet, numéro étranger, pas en français, entreprises, rien depuis 6 mois…) trient en un geste, puis « Tout masquer ». Tout se réaffiche depuis « Contacts masqués ».',
      ],
    ),
    (
      Icons.work_outline,
      Color(0xFFFF9500),
      'Pro / perso',
      [
        'Sur une fiche, marque un numéro ou un réseau « Pro ».',
        'Pas de vie pro à séparer ? Réglages → Séparation pro / perso : désactivée, la valise, la puce Pro et les horaires disparaissent (tes réglages sont gardés si tu la réactives).',
      'La mallette en haut de la liste choisit le mode : Tout voir, Automatique (le pro se coupe hors de tes horaires), Off travail, Totalement off.',
        '« Toujours me prévenir » sur une fiche : cette personne passe même en Off travail (ton directeur, par exemple).',
        'Écrire à un contact pro hors horaires : l\'appli te propose de programmer pour 8h00, de mettre en attente ou d\'envoyer quand même.',
      ],
    ),
    (
      Icons.mail_outline,
      Color(0xFFEA4335),
      'E-mails',
      [
        'Menu ⋮ → E-mails. La première fois, un assistant t\'aide à relier tes boîtes (Gmail, La Poste, Orange, Free, Yahoo, iCloud…). Outlook : transfert vers Gmail.',
        'E-mail de pub : touche « Se désabonner » en haut de l\'e-mail, quand l\'expéditeur le permet.',
        'Sur une fiche contact, le bouton E-mail montre tous les e-mails échangés avec cette personne.',
        'Écrire ou répondre se fait dans l\'appli, avec des pièces jointes depuis Google Drive ou ton téléphone.',
        'Dans l\'appli Android et PC (pas dans le navigateur).',
      ],
    ),
    (
      Icons.call_outlined,
      Color(0xFF34C759),
      'Appeler',
      [
        'Le combiné en haut d\'une conversation appelle le numéro de la fiche. S\'il y a plusieurs choix, un menu s\'ouvre.',
      ],
    ),
    (
      Icons.cleaning_services_outlined,
      Color(0xFFFF3B30),
      'Faire le tri',
      [
        'Menu ⋮ → Faire le tri : vieilles conversations, numéros bizarres, autres alphabets, autres langues, contacts jamais utilisés.',
        'Tout part dans la corbeille (menu ⋮ → Corbeille), d\'où tu peux tout récupérer.',
        'Supprimer un contact du téléphone demande toujours une confirmation, car il disparaît aussi de Google.',
      ],
    ),
    (
      Icons.settings_outlined,
      Color(0xFF8E8E93),
      'Réglages',
      [
        'Touche ta photo en haut à gauche : couleurs, réseaux, horaires pro, stockage, notifications.',
        'Réglages → Mes applis : le lien de la version web et de l\'appli Android, avec QR code, à copier ou partager.',
        'Réglages → Autorisations requises : chaque autorisation utile, son état, et un bouton qui ouvre le bon réglage.',
        'Deux notifications pour un même message ? Réglages → Une seule notification : coupe celles de Messages (Google), WhatsApp… en un geste chacune.',
        'Étiquettes : dans la fiche d\'une étiquette (Réglages → Étiquettes), « Masquer dans Tout » et « Pas de notifications ». Idéal pour la pub.',
        'Pub : l\'appli repère les expéditeurs publicitaires (numéros courts, « STOP au 36… », promos) et te propose de les ranger dans Pub : ⋮ en haut à droite → « Suggérer des contacts comme pub ». Rien n\'est fait sans ton accord.',
        'Réponses : touche l\'aperçu du message cité dans une réponse pour remonter jusqu\'au message d\'origine, qui s\'allume un instant.',
        'Mises à jour en données mobiles : Réglages → Mises à jour (sinon, seulement en Wi-Fi).',
        'Mises à jour : elles s\'installent toutes seules, la nuit vers 4 h ou quand tu as quitté l\'appli depuis 3 minutes, et tu retrouves ta conversation. Le bandeau ne revient qu\'en secours.',
        'Programmer un message : appui long sur Envoyer → « Programmer l\'envoi ». Il part à l\'heure, même appli fermée.',
        'Réponses rapides : touche la zone d\'écriture vide, elles s\'affichent au-dessus du clavier. « Modifier » pour en ajouter, les changer ou les réordonner.',
        'Appui long sur une conversation : « Épingler en haut » ou « Me le rappeler » (une notification à l\'heure choisie).',
        'Brouillons : un message commencé reste dans sa conversation, marqué « Brouillon » sur l\'accueil.',
        'Groupes : l\'icône ✨ en haut envoie la conversation à Claude pour un résumé. Vocaux : « Transcrire » sous le vocal, fait sur le téléphone.',
        'Widget : appui long sur l\'écran d\'accueil du téléphone → Widgets → Messagerie, pour voir tes messages non lus.',
        'E-mails : rangés par conversation. Dans un e-mail : supprimer, archiver, répondre à tous, transférer. Appui long dans la liste pour en traiter plusieurs.',
        'Réglages : le champ en haut trouve n\'importe quel réglage (« pub », « thème », « batterie »…). La recherche de l\'accueil les propose aussi, tout en bas.',
        'Groupes : les participants s\'affichent à côté du nom. Dans la fiche du groupe : la liste des participants et « Renommer le groupe ».',
        'Mentions : dans un groupe, tape @ ou le début d\'un prénom, puis touche la personne proposée pour la taguer.',
        'Groupes : chaque personne a sa couleur de bulle, différente de la tienne. Appuie sur son nom au-dessus d\'une bulle pour en choisir une autre.',
        'La notification permanente « Messagerie connectée » t\'agace ? Réglages → Masquer « Messagerie connectée » : un interrupteur à couper, et tes messages arrivent toujours en direct.',
        'Accueil : choisis ce qui s\'affiche au démarrage. Messages et E-mails avec un sélecteur en haut, seulement les Messages, ou seulement les E-mails.',
        'Changer mon mot de passe : en bas des Réglages (l\'ancien est demandé, tes autres appareils restent connectés).',
        'E-mail de secours (Réglages) : en cas d\'oubli, touche « Mot de passe oublié ? » sur l\'écran de connexion, un lien arrive par e-mail.',
        'Mes réseaux : connecter ou reconnecter WhatsApp, Messenger, SMS, Instagram, Signal, Slack, X, Bluesky, LinkedIn.',
        'Snapchat, TikTok, Telegram et Discord ne sont pas proposés : aucun moyen fiable de les relier sans risquer un blocage du compte. Tes anciennes conversations Snapchat et TikTok restent lisibles dans l\'appli.',
        'Si Android dit « accès refusé » : Réglages Android → Applis → Messagerie → ⋮ → Autoriser les paramètres restreints, puis réessaie.',
      ],
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      backgroundColor: scheme.surfaceContainerLowest,
      appBar: AppBar(title: const Text('Guide'), backgroundColor: scheme.surfaceContainerLowest),
      body: RememberScroll(id: 'guide', builder: (sc) => ListView(controller: sc,
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
        children: [
          for (final (icon, color, title, lines) in _topics)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              // Material : l'effet du toucher reste visible sur chaque sujet
              child: Material(
              color: scheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(14),
              clipBehavior: Clip.antiAlias,
              child: Theme(
                data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
                child: ExpansionTile(
                  leading: Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(8)),
                    child: Icon(icon, color: Colors.white, size: 19),
                  ),
                  title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
                  childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                  expandedCrossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final l in lines)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Padding(
                              padding: const EdgeInsets.only(top: 7, right: 10),
                              child: Container(
                                width: 5,
                                height: 5,
                                decoration: BoxDecoration(color: color, shape: BoxShape.circle),
                              ),
                            ),
                            Expanded(child: Text(l, style: const TextStyle(fontSize: 15, height: 1.35))),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
              ),
            ),
        ],
      )),
    );
  }
}
