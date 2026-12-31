# Mode Podcast (Fire TV)

Petite appli pour Fire TV (et Android TV) : **un appui long sur une touche de la télécommande met l'écran
dans le noir**, le son continue (podcast YouTube, musique…). N'importe quelle autre touche rallume l'image.
Le volume, le muet et Lecture/Pause marchent sans rallumer l'image.

Fonctionne avec n'importe quelle télé, puisque tout se passe dans la Fire TV.

## Réglages (dans l'appli)
- Touche et durée de l'appui long (par défaut : Menu ☰, 1 seconde)
- Couleur du noir (noir, bleu nuit, rouge nuit) et opacité
- Petit message au début, ou rien du tout
- Lecture/Pause sans rallumer l'image
- Minuterie : met le podcast en pause après 15 min à 2 h, puis laisse la Fire TV se mettre en veille

## Installation (une seule fois, environ 5 minutes, depuis un ordinateur)
1. Sur la Fire TV : Paramètres → Ma Fire TV → Options pour les développeurs → **Débogage ADB : Activé**
   (menu absent ? Ma Fire TV → À propos → clique 7 fois sur le nom de l'appareil, puis reviens).
2. Note l'adresse IP : Paramètres → Ma Fire TV → À propos → Réseau.
3. Mets `ModePodcast.apk` et `activer-mode-podcast.bat` (Windows) ou `.sh` (Mac/Linux) dans le même dossier,
   lance le script et tape l'adresse IP.
4. Sur la télé, coche « Toujours autoriser » puis OK. Le script installe et active l'appli.

L'activation passe par l'ordinateur parce que Fire TV ne propose pas d'activer ce type d'appli dans ses menus.
Ensuite l'appli se réactive toute seule après un redémarrage ou une mise à jour.

## Vie privée
Aucune connexion Internet, aucun compte, aucune lecture de ce qui s'affiche : l'appli regarde seulement
les touches de la télécommande pour repérer l'appui long.

## Compiler
`gradle assembleRelease` dans ce dossier (Android SDK requis), ou automatiquement par GitHub Actions
(`.github/workflows/podcast.yml`, l'APK est dans les « artifacts » du run).
