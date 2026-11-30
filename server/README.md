# Côté serveur

Rien de personnel ici : adresses, mots de passe et clés restent dans le `.env` du serveur.

## Ce que l'appli attend du serveur

| Fonction de l'appli | Adresse appelée | À faire sur le serveur |
|---|---|---|
| Messages, contacts, réglages | `/_matrix/…` | déjà en place |
| Connecter un réseau (Réglages → Mes réseaux) | `/_bridge/{whatsapp,gmessages,meta,instagram}/_matrix/provision/v3/…` | `docker-compose.app.yml` + dans chaque config de passerelle : `provisioning.shared_secret` (aléatoire, ≠ `disable`) et `provisioning.allow_matrix_auth: true` |
| Inviter quelqu'un, mot de passe oublié | `/_synapse/admin/v1/registration_tokens/new`, `/_synapse/admin/v1/reset_password/…`, `/_synapse/admin/v2/users` | router `/_synapse/admin` vers Synapse ; `homeserver.yaml` : `enable_registration: true` + `registration_requires_token: true` (inscription impossible sans invitation) ; le compte principal doit être administrateur |
| Version web (PC du travail) | `/app/` | service `messagerie-web` de `docker-compose.app.yml`, contenu = `Messagerie-Web.zip` |
| Connexion IA | `/mcp/<jeton>` | `mcp-server/` |

Chaque nouvelle personne a son propre compte : elle connecte ses propres messageries depuis l'appli.
Dans la config des passerelles, `permissions` doit lui donner le niveau `user` (par ex. `"messagerie.local": user`).
