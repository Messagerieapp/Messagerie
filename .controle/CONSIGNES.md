# Contrôle de la nuit : consignes pour Claude

But : trouver les bugs, corriger seul ce qui est sûr, publier une nouvelle version et prévenir
l'utilisateur dans sa messagerie. **Économiser ses crédits Claude** : aller vite, ne rien relire d'inutile.

## 1. Analyse, tests et compilation
Le workflow gratuit « Contrôle de la nuit » (`controle.yml`) a déjà tout vérifié :
```
gh api "repos/<dépôt>/actions/workflows/controle.yml/runs?per_page=1" --jq '.workflow_runs[0]|.conclusion+" "+.created_at+" "+(.id|tostring)'
```
- `success` et lancé il y a moins de 20 h → rien de cassé : passer à l'étape 1 bis (chasse aux petits bugs).
- absent ou pas encore fini → regarder la dernière compilation `build.yml` sur main : verte → étape 1 bis.
- `failure` → lire le rapport (artefact `rapport`, ou la page du run : `gh api .../actions/runs/<id>/jobs` puis
  `gh api .../actions/jobs/<job_id>/logs`) et passer à l'étape 2.

- Jobs échoués en 1-2 secondes sans étape (annotation « spending limit » / « payments have failed ») :
  GitHub Actions est bloqué (facturation), ce n'est pas un bug de l'appli. Ne rien installer, ne rien corriger :
  le dire en une phrase à l'utilisateur dans le fil et terminer.

## 1 bis. Chasse aux petits bugs (chaque nuit, budget limité)
C'est ce que l'utilisateur attend le plus : trouver **avant lui** les petites erreurs d'usage et d'affichage
(menu du navigateur par-dessus celui de l'appli, appli PC impossible à fermer, nom manquant sur une réponse,
avalanche de notifications…). Budget : **environ 20 minutes et 4 images au plus**, puis s'arrêter.
1. Installer Flutter (voir étape 2), puis `CAPTURES=1 flutter test test/captures_test.dart` : captures des écrans
   principaux avec de fausses données dans `build/captures/` (téléphone et PC, clair et sombre ; des erreurs de
   plugins absents dans le log sont normales). Regarder **4 images** en alternant les nuits (jour pair : téléphone,
   impair : PC). Chercher : texte coupé ou qui déborde, éléments qui se chevauchent, contraste illisible
   (surtout en sombre), alignements cassés, zones vides anormales, libellés techniques ou en anglais.
   (Les emojis n'ont pas de police dans le banc de test : un carré à la place d'un emoji n'est pas un bug.)
2. Ce qui a changé depuis hier : `git log --since=26.hours --stat origin/main`. Pour chaque écran ou bouton nouveau,
   vérifier les conventions de `.controle/CONTROLE-UX.md` (clic droit, survol, Entrée, fermer, glisser-déposer, sombre…)
   en lisant seulement le code modifié.
3. Vérifier **3 lignes** de `.controle/CONTROLE-UX.md` sans `[garde]`, à tour de rôle (numéro du jour du mois modulo
   le nombre de lignes), en lisant le code concerné.
4. Bug trouvé : correctif petit et sûr → étape 2 puis 3 (publier) **et** ajouter un garde dans `test/ux_guard_test.dart`
   (ou un vrai test) + une ligne dans CONTROLE-UX.md. Sinon : le signaler (étape 4) avec la capture décrite en mots.
5. Rien trouvé → terminer sans message.

## 2. Corriger
- Le rapport contient aussi le **journal de l'appli** (résumé des 48 h, artefact `journal.json`) : chaque anomalie
  correspond à une attente de `.controle/CAHIER-DES-CHARGES.md` non tenue. Chercher la cause dans le code et corriger.
  Si la cause n'est pas claire, ajouter plutôt un détail technique au journal (`Diag.anomaly`) pour la voir la nuit suivante.
- Installer Flutter 3.50.1 (archive `stable/linux/flutter_linux_3.50.1-stable.tar.xz` de storage.googleapis.com), `flutter pub get`.
- Corriger **seulement** : erreurs/avertissements d'analyse, tests cassés, compilation cassée (lire le log de `build.yml`).
  Correctif minimal, sans changer le comportement voulu ni le style de l'appli.
- Vérifier : `flutter analyze --no-fatal-infos` et `flutter test` doivent passer.
- Problème côté serveur (serveur injoignable, version en ligne en retard) : ne rien toucher au serveur,
  le signaler (étape 4).
- Correctif risqué, gros, ou non vérifiable → **ne pas publier**, le signaler (étape 4).

## 3. Publier (seulement si analyse + tests passent)
- Une autre session travaille peut-être sur l'appli : `git fetch origin main`, se placer sur origin/main,
  ne jamais écraser ses commits, ne pas publier si une compilation `build.yml` est en cours (attendre son tour au prochain passage).
- Un commit par correctif, message en français clair pour l'utilisateur, ex. `Corrigé : l'envoi de photo plantait sur web`.
- Ajouter la section `## X.Y.Z` dans `.controle/NOUVEAUTES.md` : 1 à 3 lignes courtes et simples pour l'utilisateur.
- Dernier commit : monter le patch de `version:` dans pubspec.yaml (+1 sur le numéro de build aussi),
  message `X.Y.Z : <résumé>`. Pousser sur main (autorisé par l'utilisateur pour cette tâche).
- La compilation publie, met en ligne et envoie seule le message « Nouvelle version » avec les notes
  (les titres des commits depuis la version précédente). Ne pas attendre la fin.

## 4. Signaler sans publier
Depuis sa propre branche `claude/…` : `tool/prevenir.sh "<texte>" "<lien vers ce fil>"` (court, en français,
pour un non-informaticien : ce qui ne va pas, ce qui a été tenté, ce qu'il faut faire). Le message arrive
dans l'appli, envoyé par le compte « Messagerie ». Aucune donnée personnelle.

## Règles
- Ne jamais casser ce qui marche ; dans le doute, ne pas publier.
- Aucune donnée personnelle, adresse de serveur ou secret dans le dépôt.
- Si une étape échoue (Flutter ne s'installe pas, poussée refusée…), contourner ou signaler, ne pas bloquer le reste.
