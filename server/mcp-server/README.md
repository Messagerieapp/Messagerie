# Serveur MCP de la Messagerie (connexion IA)

Permet à une IA compatible MCP (Claude, ChatGPT…) d'accéder aux conversations unifiées.

- **Principe** : l'IA voit ce que tu vois et peut faire ce que tu fais dans l'appli.
- **Outils** : `list_conversations`, `read_conversation`, `search_messages`, `list_emails`, `search_emails`,
  `read_email` (voir) ; `prepare_email` (écrire ou répondre à un e-mail, envoyé seulement après confirmation) ;
  `prepare_message` (avec réponse à un message), `prepare_reaction`, `prepare_delete_forever` puis `confirm_send` (agir,
  toujours après ton « oui ») ; `organize_contact` (favori, renommer, corbeille, bloquer…), `merge_contacts`,
  `list_hidden` (ranger, réversible, sans rien envoyer à personne).
- **Accès (recommandé)** : `https://<serveur>/mcp` avec connexion OAuth (`oauth.py`). Claude ouvre une page
  « Connecter Claude » servie par le serveur ; on y tape son identifiant et son mot de passe Messagerie (Claude ne
  les voit jamais). Le serveur ouvre une session Matrix dédiée « Accès IA (Claude) », révocable dans l'appli
  (Réglages → Connexion IA). Jetons Claude : 24 h, renouvelés automatiquement (1 an), stockés hachés dans
  le volume `mcp-data`. `MCP_ALLOWED_USERS` (dans `.env`) limite les comptes autorisés. 5 essais ratés = 15 min de pause.
- **Ancien accès** : `https://<serveur>/mcp/<jeton>` (jeton créé dans l'appli), toujours accepté.
- **E-mails** (`mail_tools.py`) : utilise les boîtes ajoutées dans l'appli (IMAP/SMTP). Module indépendant : s'il
  tombe, les messages marchent quand même.
- Applique les mêmes regroupements, noms, corbeille et blocages que l'appli (données de compte
  `fr.louis.messagerie.contacts`).

## Installation sur le VPS
Copier ce dossier à côté de `messagerie-unifiee/`, puis depuis `messagerie-unifiee/` :

```bash
MCP_SRC=../mcp-server $(cat vps/.compose-cmd) -f ../mcp-server/docker-compose.mcp.yml up -d --build mcp
```

(Le fichier `.env` de la messagerie fournit `DOMAIN`, `TRAEFIK_NET`, `TRAEFIK_ENTRYPOINT`, `TRAEFIK_CERTRESOLVER`.)

## Ajouter Messagerie à Claude (une seule fois, puis partout : téléphone, PC, web)
1. Sur claude.ai : Réglages → Connecteurs → Ajouter un connecteur personnalisé, nom « Messagerie »,
   adresse `https://<serveur>/mcp`.
2. Cliquer « Se connecter », taper identifiant + mot de passe Messagerie, « Autoriser ».
3. Dans une conversation Claude : « Résume mes messages non lus » ou « Réponds à Loïc que j'arrive ».
