# Push Firebase

1. `google-services.json` (fourni par Louis) → créer `/app/push-config.json` dans le dossier de la version web :
   ```json
   {"apiKey": "<client[0].api_key[0].current_key>", "appId": "<client[0].client_info.mobilesdk_app_id>",
    "projectId": "<project_info.project_id>", "messagingSenderId": "<project_info.project_number>"}
   ```
2. Clé du compte de service (second fichier) → `./push/firebase-key.json` (chmod 600), puis effacer la copie du dossier du projet.
3. `./push/sygnal.yaml` : remplacer `${FIREBASE_PROJECT_ID}` par l'identifiant du projet.
4. `docker compose -f docker-compose.push.yml up -d`, vérifier `curl -s -X POST https://<serveur>/_matrix/push/v1/notify -d '{"notification":{"devices":[]}}'` → `{"rejected":[]}`.
5. L'appli s'inscrit seule au démarrage suivant (pusher `fr.louis.messagerie`, format `event_id_only`).
   Elle ne passe en mode push qu'après avoir reçu un vrai push ; sinon la connexion permanente continue.
