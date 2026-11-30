# Serveur MCP de la Messagerie (connexion IA)

Permet à une IA compatible MCP (Claude, ChatGPT…) d'accéder aux conversations unifiées.

- **Outils** : `list_conversations`, `read_conversation`, `search_messages`, `prepare_message`, `confirm_send`.
  L'envoi se fait en deux temps : l'IA prépare le message, l'utilisateur dit oui, puis l'IA confirme.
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
