# Messagerie

Une seule appli (Android et Windows) pour toutes tes conversations : WhatsApp, Messenger, Instagram et SMS,
regroupées par personne, avec une couleur par réseau. Elle se connecte à ton propre serveur Matrix
et à ses passerelles mautrix.

- Une conversation par personne, et tu choisis par quel réseau envoyer
- Réactions et réponses, emojis, GIF (GIPHY), photos, messages vocaux
- Favoris, recherche dans tous les messages, corbeille, conversations bloquées
- Notifications appli fermée, sans compte Google ni appli en plus
- Invitations par QR code : aucun compte à créer pour tes proches
- Connexion des réseaux depuis l'appli, sans copier de cookies à la main
- Connexion IA (MCP), avec envoi seulement après ton accord

Aucune donnée personnelle dans ce dépôt : l'adresse du serveur vient de l'invitation (ou se tape une fois),
et les réglages et clés sont stockés sur ton serveur.

## Organisation

- `lib/core/` : client Matrix, modèle, stockage
- `lib/features/<fonction>/` : un dossier par fonction (contacts, chat, emoji, gifs, media, search, notifications, onboarding, networks, settings, ai)
- `server/` : ce qu'il faut côté serveur (routes, serveur MCP)
- `test/` : tests contre un faux serveur (`FAKE_HS=http://localhost:8765 flutter test`)

## Publier une version

Changer `version:` dans `pubspec.yaml` (ex. 2.0.1+1) et pousser : GitHub compile l'APK et la version Windows et les met dans Releases.
