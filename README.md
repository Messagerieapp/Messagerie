# Messagerie

Une seule appli (Android + Windows) pour WhatsApp, Messenger et SMS, branchée sur le serveur Matrix
personnel (`https://mon-serveur.exemple`, ponts mautrix).

- **Une conversation par personne** : les salons WhatsApp, Messenger et SMS d'une même personne sont
  regroupés automatiquement quand ils portent le même nom (ou le même numéro). Sinon, menu ⋮ →
  « Ajouter un réseau à cette conversation ».
- **Une couleur par réseau** : vert WhatsApp, bleu Messenger, gris SMS (rose Instagram).
- **Choix du réseau d'envoi** dans la conversation (par défaut : le dernier réseau sur lequel la
  personne a écrit).
- Les regroupements et les noms sont enregistrés sur le serveur (données de compte
  `fr.louis.messagerie.contacts`) : ils sont les mêmes sur le téléphone et sur le PC.

## Récupérer l'appli
Chaque envoi sur `main` compile l'APK Android et l'appli Windows (GitHub Actions) et les publie dans
**Releases**.

## Code
- `lib/matrix_api.dart` : client Matrix minimal (REST).
- `lib/store.dart` : synchronisation, détection du réseau de chaque salon, regroupement par contact.
- `lib/main.dart`, `lib/conversation.dart`, `lib/widgets.dart` : interface.
