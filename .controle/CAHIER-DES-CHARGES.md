# Ce que l'utilisateur attend de l'appli (vérifié chaque nuit)

Chaque attente a un signal dans le journal technique de l'appli (`lib/core/diag.dart`, sans contenu).
Le contrôle de la nuit (`controle.yml`) lit le résumé des 48 dernières heures sur le serveur.

| Attente | Signal normal | Anomalie (à corriger) |
|---|---|---|
| Un message lu (dans l'appli, sur un autre appareil, dans WhatsApp…) **disparaît de la barre de notifications** | `notif_retiree`, `notif_retiree_fond`, `lu_depuis_notif` | `notif_restee` (`quand` : `retour_appli` = le service d'arrière-plan ne l'a pas retirée ; `lu_ailleurs_fond` / `apres_retrait` / `apres_lu_notif` = Android ne l'a pas retirée) |
| « Marquer comme lu » depuis la notification marche, même appli fermée | `lu_depuis_notif` | `lu_refuse` (code HTTP), `erreur` où=`action_notification` |
| Les messages arrivent en notification appli fermée, sans retard | `notif_affichee_fond`, `push_recu`, `service_demarre` | `fond_session_refusee`, beaucoup de `fond_sync_erreur` |
| L'appli ne plante jamais | — | `erreur` (où=`flutter` / `plateforme` / autre, type, pile dans le code de l'appli) |
| Connexion stable | — | beaucoup de `sync_erreur` |

Pistes connues pour `notif_restee` : identifiant de notification = `roomId.hashCode` (le même dans les deux isolats) ;
le service d'arrière-plan retire sur `unread_notifications.notification_count == 0` reçu en synchro (`_clearRead`) ;
l'appli retire au retour après synchro (`Notifications._cleanup`) ; notification de secours du push natif = id 7400 (`Push.kt`).

Les attentes d'usage et d'affichage (PC, web, téléphone) qui n'ont pas de signal dans le journal sont dans
`.controle/CONTROLE-UX.md` (une ligne par bug déjà signalé), protégées par `test/ux_guard_test.dart` et vérifiées
chaque nuit avec les captures d'écran de `test/captures_test.dart`.

Ajouter ici toute nouvelle attente de l'utilisateur, avec son signal (et l'ajouter dans `diag.dart`).
