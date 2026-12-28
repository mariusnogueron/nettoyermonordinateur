# NettoyerMonOrdinateur

Un CleanMyMac gratuit, traduit mot à mot.

L’app trouve ce qui prend de la place sur ton Mac, coche ce qui se supprime sans risque et te laisse choisir le reste. Elle n’envoie rien sur internet.

![La fenêtre de NettoyerMonOrdinateur, avec la liste de ce qu’elle propose de nettoyer](docs/apercu.png)

## Installer

Il faut un Mac sous macOS 15 ou plus récent (testé sur macOS 26).

1. Ouvre le Terminal et installe les outils d’Apple, si tu ne les as pas déjà :

   ```sh
   xcode-select --install
   ```

2. Télécharge le projet et construis l’app. Compte deux ou trois minutes.

   ```sh
   git clone https://github.com/mariusnogueron/nettoyermonordinateur.git
   cd nettoyermonordinateur
   mac/construire.sh
   ```

NettoyerMonOrdinateur est maintenant dans ton dossier Applications.

## Utiliser

1. Ouvre l’app : elle analyse le Mac toute seule.
2. Regarde la liste. Ce qui est coché se refait tout seul (caches, vieilles mises à jour, fichiers temporaires). Sous « À vérifier », rien n’est coché : c’est à toi de voir.
3. Clique sur « Nettoyer », puis confirme.

Pour qu’elle voie aussi la corbeille, les téléchargements et les gros fichiers, donne-lui l’accès complet au disque : Réglages Système > Confidentialité et sécurité > Accès complet au disque. Active NettoyerMonOrdinateur, puis rouvre-la. Il faudra recommencer si tu reconstruis l’app.

| Écran | Ce que tu y fais |
|---|---|
| Nettoyage | Supprimer les caches et ce qui traîne |
| Gros fichiers | Retrouver tout ce qui dépasse 100 Mo |
| Applications | Désinstaller une app avec tout ce qu’elle a laissé |
| Carte | Voir ton disque, dossier par dossier |
| Historique | Revoir ce qui est parti et reprendre ce qui est encore dans la corbeille |

## Bon à savoir

- Les caches sont effacés pour de bon. Tes fichiers et tes apps vont à la corbeille : la place revient quand tu la vides.
- Une app ouverte garde ses caches. Ferme-la pour pouvoir les nettoyer.
- C’est un projet perso, sans garantie. Relis ce qui est coché avant de cliquer.

Aucun lien avec CleanMyMac ni avec MacPaw, son éditeur.
