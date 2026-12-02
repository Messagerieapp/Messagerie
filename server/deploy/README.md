# Déployeur (mise en ligne automatique + message « Nouvelle version »)

Chaque version compilée par `build.yml` (branche main) est envoyée au serveur par l'étape `publier` :
version web sous `/app/`, APK sous `/app/Messagerie.apk`, `version.json` (lu par l'appli pour proposer
la mise à jour), puis un message du compte « Messagerie » avec les nouveautés.

- Sécurité : le serveur vérifie le jeton OIDC signé par GitHub (dépôt, workflow `build.yml`, branche main,
  jeton à usage unique). Aucun secret sur GitHub. Le compte « Messagerie » n'est pas administrateur.
- Résilience : sans version web, seul l'APK change ; si le message échoue, la version est quand même en ligne ;
  les 3 versions précédentes sont gardées dans `app-web-anciennes/` (retour arrière = remettre le dossier).
- `rapport.yml` peut aussi envoyer un message libre (tâche de contrôle de la nuit) via `/_deploy/v1/notify`.

Installation (une fois, sur le serveur) :
1. Copier ce dossier à côté de la messagerie (ex. `/root/deployeur`).
2. `python3 preparer.py <dossier messagerie> <dossier déployeur> <propriétaire/dépôt> @<utilisateur>:<serveur>`
   → crée le compte « Messagerie », son salon, et le `.env` (600).
3. `DEPLOY_SRC=../deployeur $(cat vps/.compose-cmd) -f ../deployeur/docker-compose.deploy.yml up -d --build --no-deps deployeur`
