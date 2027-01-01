# Liste des petits bugs à traquer chaque nuit (expérience utilisateur)

C'est **ce que l'utilisateur attend du contrôle de la nuit** : attraper avant lui les petites erreurs
qu'il remarque en utilisant l'appli (« un menu de trop », « impossible de fermer », « on ne voit pas qui répond »…).
Chaque ligne vient d'un bug qu'il a réellement signalé, ou d'une convention qu'un utilisateur attend sans la dire.

Format : **attente** — comment vérifier (fichier / test). `[garde]` = déjà protégé par `test/ux_guard_test.dart`
ou un autre test ; ne pas le revérifier à la main.

## Android (téléphone)
- Pas de notification permanente « Messagerie connectée » quand le push marche — `pushOnlyMode` dans notifications.dart.
- Mise à jour invisible : jamais de bandeau sauf retard > 12 h, conversation rouverte après mise à jour — updater.dart, AutoUpdate.kt.
- Un message lu (ici ou ailleurs) disparaît de la barre de notifications — CAHIER-DES-CHARGES.md (`notif_restee`).
- Pas d'avalanche de notifications quand un réseau se reconnecte et rapatrie l'historique `[garde]` (flow_test « historique rapatrié »).
- Photos MMS / WhatsApp affichées en photo, jamais « Waiting for attachment » ni un nom de fichier `[garde]` (flow_test « photo MMS »).
- Réseau déconnecté (ou « connecté » avec erreur) → bandeau « Reconnecter » sur l'accueil — bridge_health.dart.
- Vidéo partagée (Reel, YouTube, TikTok) ou reçue : grande vignette façon Messenger (source en haut, ▶, légende, partager), repli sombre si pas d'image `[garde]` (flow_test « vidéo partagée », captures *_videos).
- Plusieurs photos : glisser d'une photo à l'autre est fluide (voisines préchargées, miniature tout de suite) `[garde]`.
- Photo d'une conversation : une pile s'ouvre sur la 1re (1 / 4) ; continuer à glisser remonte à toutes les photos plus anciennes, tous réseaux de la personne `[garde]` (gallery_nav_test).
- Coller une capture (PC) : Entrée = Envoyer, Échap = Annuler `[garde]` (gallery_nav_test).
- Notification d'arrière-plan : un évènement sans contenu n'empêche jamais la notification d'une conversation `[garde]`.
- « Une seule notification » : la notification de l'appli d'origine (SMS Google…) n'est effacée que si celle de Messagerie est déjà là ; jamais de message silencieux si la passerelle est en retard `[garde]`.
- Tout message de tout réseau notifie, quel que soit son type : texte, photo (MMS compris), vidéo, vocal, fichier, position, autocollant, sondage, avis d'un réseau (appel manqué…) ; jamais une 2e fois pour une modification. Règles serveur fr.louis.* posées par l'appli `[garde]` (flow_test « tout message notifie »).
- Réactions à mes messages : notification « X a réagi 👍 à … » (option, active par défaut), la conversation ne passe pas en non lu `[garde]` (flow_test « réaction »).
- E-mails : réglage Aucune / Importants / Tous (Aucune par défaut), ⭐ expéditeur important dans un e-mail, suggestions ; vérifiés appli fermée toutes les 15 min, jamais d'avalanche à l'activation `[garde]` (flow_test « e-mails »).
- Notifications (appli ouverte ou fermée) : le nom du contact comme dans l'appli (fusionné, renommé), le nom du groupe et de chaque membre ; jamais « meta_123 » ni « whatsapp_lid-… » `[garde]` (flow_test « noms de l'appli »).
- Partager un contact : bouton « Partager » de la fiche et « + » → Contact ; fiche .vcf (WhatsApp, SMS, Signal…) ou texte (Messenger, Instagram…) `[garde]` (flow_test « partager un contact »). Boutons de la fiche jamais coupés sur petit écran.
- Android, menu « Partager » d'une autre appli → Messagerie : photos (plusieurs), vidéos, fichiers, liens, texte ; écran « Envoyer à… » (aperçu, message, plusieurs destinataires, récents d'abord) ; contacts récents en raccourcis du menu ; rouvrir depuis les applis récentes ne repartage pas `[garde]` (ux_guard « Partager vers Messagerie », flow_test « partager vers Messagerie »).
- Légende reçue sur une photo ou un fichier (WhatsApp…) affichée sous l'image ; vidéo envoyée = vraie vidéo, pas un fichier `[garde]` (flow_test « légende reçue »).
- Transférer : appui long sur un message → Transférer → une ou plusieurs conversations ; une photo transférée garde le même média `[garde]` (flow_test « transférer un message »).
- Mailing : un envoi groupé ne fait jamais remonter une conversation sur l'accueil (ni sur l'autre appareil, ni programmé) ; une réponse, si `[garde]` (envoi_groupe_test).
- Mailing : contact du répertoire sans conversation = conversation ouverte sans rien envoyer, cachée de l'accueil jusqu'à une réponse ; envoi programmé modifiable, jamais renvoyé s'il est déjà parti `[garde]` (envoi_groupe_test).
- Mailing (puce et ⋮ de l'accueil) : chacun le reçoit dans sa conversation, une seule fois, jamais dans un groupe commun ; un échec n'arrête pas les autres ; appli fermée au milieu = reprise sans doublon ; membres gardés même si un contact est renommé ou regroupé `[garde]` (envoi_groupe_test).
- Messages programmés gardés après un redémarrage, même si on en programme un autre `[garde]` (envoi_groupe_test).
- Couper une conversation (1 h, 8 h, 1 semaine, toujours) : aucune notification appli ouverte ou fermée, cloche barrée sur l'accueil, revient seule à l'heure dite, synchronisé sur tous les appareils `[garde]` (flow_test « couper une conversation »). Une conversation coupée reste visible sur l'accueil, même pendant « Off travail » (seule la règle pro cache).
- Recherche dans une conversation (loupe) : seulement ses réseaux, du plus récent au plus ancien, saut au message ; le nom reste lisible dans la barre du haut (3 icônes max sur téléphone) `[garde]` (flow_test « rechercher dans une conversation »).
- Fiche → « Photos, liens et fichiers » : médias en grille (galerie au toucher), liens sans doublon, fichiers téléchargeables, « Chercher plus ancien » `[garde]` (flow_test « photos, liens et fichiers »).
- « écrit… » : sous le nom en haut de la conversation (prénoms dans un groupe), jamais pour soi ni pour les robots, effacé après 30 s sans nouvelle ; on envoie aussi le sien pendant la frappe `[garde]` (flow_test « écrit… »).
- Modifier un message : seulement les miens, texte, dans le délai du réseau (WhatsApp/Messenger/Instagram 15 min, Signal 24 h, Telegram 48 h, jamais SMS) ; bandeau « Modifier le message » avec ✕ ; le brouillon revient après `[garde]` (flow_test « modifier un message »).
- Appui long sur un message : Important (étoile dans la bulle, onglet Importants de la fiche), Épingler en haut (bandeau : toucher = y aller, ✕ = retirer), Répondre en privé (groupe → conversation directe) ; le menu défile sur petit écran `[garde]` (flow_test « message important »).
- PDF reçu : toucher = visionneuse dans l'appli (téléphone, PC, web), pincer pour zoomer, « 3 / 12 » en bas ; Partager (téléphone) / Ouvrir avec… (PC) et Enregistrer en haut ; PDF illisible = message clair, pas d'écran vide `[garde]` (flow_test « PDF reçu », ux_guard « PDF reçu »).
- Contacts (icône en haut de l'accueil) : toucher un contact du téléphone = « Écrire à… » (avant : ouvrait les étiquettes, Louis ne pouvait pas démarrer de conversation) ; conversation existante proposée d'abord ; « Ouverture… » visible pendant que la passerelle crée la conversation ; échec = raison + « Essayer par SMS/WhatsApp » `[garde]` (ux_guard « Contacts », flow_test « écrire à un numéro »).
- « Lu par » : groupe = prénoms sous mon dernier message, appui long → Lu par… (lu avec l'heure, pas encore lu), jamais les robots ; « écrit… » aussi dans la liste de l'accueil `[garde]` (flow_test « Lu par »).
- Puces de l'accueil (Tout, étiquettes, réseaux) : pastille avec le nombre de messages non lus `[garde]` (flow_test « non lus par puce »).
- Fichiers : toucher = PDF/images/textes dans l'appli, sinon « Ouvrir avec… » / Partager / Enregistrer / Enregistrer sous… (choix du dossier) ; après enregistrement « Ouvrir l'emplacement » ; vidéos = lecteur du téléphone/PC ; bon type à l'envoi pour tous les formats courants `[garde]` (flow_test « tous les formats », ux_guard « Fichiers »).
- Sélection de plusieurs messages : appui long → Sélectionner plusieurs, toucher coche/décoche ; en haut Copier / Important / Transférer / Supprimer (mes messages seulement) ; retour (téléphone) ou Échap (PC) quitte la sélection sans quitter la conversation `[garde]` (ux_guard « Sélection »).
- « + » → Position (confirmation avec « Voir sur la carte ») et « + » → Sondage : vrais sur WhatsApp (position aussi Telegram/Signal), lien carte / texte numéroté ailleurs ; position et sondage reçus touchables (carte, vote) ; le menu « + » défile sur petit écran `[garde]` (flow_test « position et sondage »).
- Sondage : voter = cocher une case (Louis : « choisir sans répondre »), jamais un message envoyé ; votes comptés par personne (dernier choix), barre et nombre ; un seul choix ou plusieurs selon le sondage ; réseau sans sondages = réactions 1️⃣ 2️⃣… cachées sous la bulle `[garde]` (flow_test « position et sondage »).
- PC : Ctrl+V d'une image (capture) ou de fichiers copiés dans l'Explorateur → aperçu puis Envoyer ; le texte se colle normalement ; Échap ferme sélection, recherche, réponse `[garde]` (ux_guard « Ctrl+V »).
- Accusés « Lu » (jamais « Vu ») `[garde]`. Pas de balayage pour archiver (règle de l'utilisateur).
- Ok Claude écoute même écran verrouillé ; l'optimisation batterie ne retarde jamais les notifications.
- Les champs de recherche ont une croix pour effacer.
- Accueil : tirer vers le bas en haut de la liste actualise les conversations `[garde]`.
- Connexion Messenger : « récupérer l'historique » en boutons, code PIN à 6 chiffres au clavier numérique, « Passer » sans code ; un champ vide affiche un message (jamais « Continuer » muet) ; une erreur de la passerelle (code refusé, N essais) s'affiche en rouge, en français `[garde]` (connect_flow_test).

## Windows (.exe)
- La croix / « Fermer la fenêtre » de la barre des tâches ferment vraiment (ou rangent près de l'horloge avec
  « Quitter » au clic droit) ; jamais d'appli impossible à fermer `[garde]`.
- L'appli ne plante pas au démarrage (window_manager : `waitUntilReadyToShow` avant `setSkipTaskbar`) `[garde]`.
- Relancer l'appli ramène la fenêtre existante, pas une deuxième instance `[garde]` (main.cpp).
- Entrée envoie, Maj+Entrée va à la ligne `[garde]`. Identifiant prérempli, session gardée entre deux lancements `[garde]`.
- Glisser-déposer photo/fichier depuis l'explorateur `[garde]`.
- Clic droit sur un message = menu de l'appli ; survol = bouton « Réagir » `[garde]`.
- Fenêtre rangée près de l'horloge : les messages ne passent pas « lus » tout seuls, les notifications arrivent, toucher une notification rouvre la fenêtre (`Desktop.inTray`).
- Lien direct de l'installateur dans Mes applis ; mise à jour proposée depuis le serveur (updater.dart, branche Windows).

## Web (navigateur)
- Onglet caché : notification du navigateur pour un nouveau message, nombre de conversations non lues dans le titre « (3) ».
- Clic droit sur un message : pas de menu du navigateur par-dessus `[garde]`.
- Glisser-déposer, Entrée pour envoyer, survol « Réagir » : comme sur PC `[garde]`.
- Pas de fonction qui plante faute de plugin web (vérifier les `kIsWeb` autour des nouveaux plugins).

## Partout
- Une nouvelle conversation ouverte par un réseau (invitation d'une passerelle) apparaît toute seule, appli ouverte ou fermée `[garde]` (flow_test « invitation »).
- Un évènement bizarre envoyé par un réseau ne bloque jamais la réception des autres messages `[garde]` (flow_test « évènement bizarre »).
- Hors ligne, un favori / une étiquette / un réglage n'est jamais perdu ni appliqué dans le désordre `[garde]`.
- Après redémarrage : « non lu » forcé, « Lu » et numéro SMS gardés, pas de trou en remontant l'historique `[garde]`.
- Une réponse montre **qui répond** et à qui `[garde]`.
- Notification : « Marquer comme lu » à gauche, « Répondre » à droite, sous le pouce `[garde]`.
- Notes de version (Réglages) à jour : section `## X.Y.Z` présente pour chaque version `[garde]` (nouveautes_test).
- Les annonces de version n'arrivent que dans le salon « Messagerie » (déployeur `_safe_target`).
- Aucun texte technique montré à l'utilisateur (codes d'erreur, identifiants Matrix, « null »).
- Mode sombre : menus et cartes lisibles (menu d'actions d'un message, Guide, Faire le tri).
- Réglages : une valeur longue passe sous le titre, jamais écrasée lettre par lettre.
- Nouveau bouton / nouvelle page : marche au clavier et à la souris sur PC, et au doigt sur téléphone.

## Conventions à vérifier sur tout ce qui est nouveau (PC et web)
Clic droit, survol, Entrée / Maj+Entrée, Échap ferme les panneaux, Ctrl+V colle une image, glisser-déposer,
fermer / réduire / quitter, premier lancement (rien de vide ni de bloquant), reconnexion d'un réseau
(pas de bruit, pas de doublons), mode sombre lisible.

## Avant de monter la version
`flutter analyze --no-fatal-infos` doit finir sans **aucun avertissement** (import inutile, variable inutilisée…) :
la compilation GitHub s'arrête dessus et la version n'arrive jamais (2.9.78 perdue ainsi le 2026-12-06).

## Quand l'utilisateur signale un nouveau bug
Le corriger, **puis l'ajouter ici** (une ligne) et, si possible, un garde dans `test/ux_guard_test.dart`
ou un vrai test (flow_test avec le faux serveur) pour qu'il ne revienne jamais.
