# Mise à jour des addons WoW Forever

Un double-clic sous Windows vérifie les versions des addons de ton installation de World of Warcraft Forever. Le lanceur reconnaît 17 projets. Il prépare les versions compatibles, sauvegarde les modules à remplacer et vérifie les fichiers après leur installation.

## Premier lancement

1. Vérifie que la commande `python --version` affiche Python 3.13 ou une version ultérieure. Le lanceur utilise aussi `curl.exe`, fourni avec Windows récent.
2. Télécharge [Mettre-a-jour-WoW-Forever.cmd](./Mettre-a-jour-WoW-Forever.cmd) avec le bouton de téléchargement du fichier sur GitHub. Place-le dans un dossier où tu peux écrire.
3. Ferme WoW et double-clique sur le fichier. La fenêtre indique les addons à jour, les mises à jour disponibles et les projets que le lanceur n’a pas pu vérifier.

Le chemin par défaut est `%ProgramFiles(x86)%\World of Warcraft\_forever_\Interface\AddOns`. Pour une autre installation, indique le dossier dans PowerShell.

```powershell
.\Mettre-a-jour-WoW-Forever.cmd --addons-dir "D:\Jeux\World of Warcraft\_forever_\Interface\AddOns"
```

Pour consulter les versions sans modifier le jeu, utilise le mode de vérification.

```powershell
.\Mettre-a-jour-WoW-Forever.cmd --check
```

## Projets reconnus

Auctionator, Azeroth Tripview, Bulo Layer Forever, Deadly Boss Mods (noyau et pack de donjons Forever), ForeverContext, Forever Disenchant Advisor, DungeonJournal, IDExport, LazyXP, Leatrix Maps, OneForAll, Paladin Suite, Plater, Polestar, Questie et QuestieDB. Le noyau et le pack de donjons de Deadly Boss Mods sont suivis séparément.

Le lanceur met à jour les projets reconnus déjà installés. Il signale les dossiers hors catalogue et les laisse en place. Les versions proviennent des publications GitHub des auteurs et du catalogue CurseForge consulté via CFWidget. Une connexion Internet est nécessaire. Le fichier de description de chaque module téléchargé doit annoncer une interface compatible avec le client Forever installé.

## Sauvegardes et récupération

Avant chaque remplacement, le lanceur crée une archive dans `Sauvegardes WoW Forever`, à côté du fichier `.cmd`. Tu peux choisir un autre dossier avec `--backup-dir`. La sauvegarde contient les modules remplacés. Les réglages de personnages dans `WTF` restent en place.

Si la vérification des fichiers installés échoue, le lanceur tente de remettre les anciens modules. Après une coupure du PC, un dossier `_forever_\.mise-a-jour-addons` peut subsister. Vérifie son contenu et la dernière sauvegarde avant de relancer. Pour restaurer manuellement un module, ferme WoW, déplace son dossier actuel hors de `Interface\AddOns` et copie l’ancien dossier depuis l’archive.

## Tests

Sous Windows, lance `python -m unittest discover -s tests -v`. Les tests fonctionnent hors ligne dans des dossiers temporaires, sans toucher à ton jeu.
