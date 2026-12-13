# Service Cloud de la Messagerie

Les fichiers et listes du Cloud sont rangés dans Synapse (un salon privé par compte, fichiers dans la
médiathèque, sur le disque de la maison). Ce petit service ajoute seulement :

- **la jauge du disque** (`/_cloud/espace`) : l'appli refuse un ajout qui ferait passer le disque sous
  **15 % de place libre** et prévient dès **25 %**. Plafonds par compte : 500 Go (administrateur),
  100 Go (les autres). Ce sont des maximums : rien n'est réservé, seuls les vrais fichiers prennent de la place.
- **les liens de partage** (`/_cloud/liens`, page publique `/_cloud/l/<jeton>`) : jeton aléatoire de 192 bits,
  lecture seule, fin obligatoire (1, 7 ou 30 jours), annulable depuis l'appli, annulé tout seul si le fichier
  part à la corbeille. Mettre `LINKS: "0"` pour couper tous les liens d'un coup.

Python seul, aucune dépendance, médiathèque montée en lecture seule, conteneur en lecture seule (128 Mo max).
S'il s'arrête : la messagerie et le Cloud marchent, il manque seulement la jauge et les liens.

Test rapide : `curl https://<serveur>/_cloud/sante` → `{"ok": true}`.
