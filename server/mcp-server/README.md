# Serveur MCP de la Messagerie (connexion IA)

Permet à une IA compatible MCP (Claude, ChatGPT…) d'accéder aux conversations unifiées.

- **Principe** : l'IA voit ce que tu vois et peut faire ce que tu fais dans l'appli.
- **Outils** : `list_conversations`, `read_conversation`, `search_messages` (voir) ;
  `prepare_message` (avec réponse à un message), `prepare_reaction`, `prepare_delete_forever` puis `confirm_send` (agir,
  toujours après ton « oui ») ; `organize_contact` (favori, renommer, corbeille, bloquer…), `merge_contacts`,
  `list_hidden` (ranger, réversible, sans rien envoyer à personne).
- **Accès** : `https://<serveur>/mcp/<jeton>`. Le jeton est un accès Matrix dédié (« Accès IA (MCP) »)
  créé dans l'appli (Réglages → Connexion IA) et révocable depuis le même écran.
  Le serveur ne stocke rien et ne connaît aucun mot de passe.
- Applique les mêmes regroupements, noms, corbeille et blocages que l'appli (données de compte
  `fr.louis.messagerie.contacts`).

## Installation sur le VPS
Copier ce dossier à côté de `messagerie-unifiee/`, puis depuis `messagerie-unifiee/` :

```bash
MCP_SRC=../mcp-server $(cat vps/.compose-cmd) -f ../mcp-server/docker-compose.mcp.yml up -d --build mcp
```

(Le fichier `.env` de la messagerie fournit `DOMAIN`, `TRAEFIK_NET`, `TRAEFIK_ENTRYPOINT`, `TRAEFIK_CERTRESOLVER`.)

## Ajouter Messagerie à Claude (une seule fois, puis partout : téléphone, PC, web)
1. Dans l'appli : Réglages → Connexion IA → Créer un accès, puis copier l'adresse.
2. Sur claude.ai : Réglages → Connecteurs → Ajouter un connecteur personnalisé, nom « Messagerie », coller l'adresse.
3. Dans une conversation Claude : « Résume mes messages non lus » ou « Réponds à Loïc que j'arrive ».
