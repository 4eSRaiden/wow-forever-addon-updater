# Mettre à jour les addons de WoW Forever

Un double-clic pour vérifier **les addons installés chez le joueur** et mettre à jour ceux qu’il reconnaît. Le lanceur Windows parcourt le dossier `_forever_\Interface\AddOns`, lit les fichiers de description des addons (`.toc`) et recherche leurs versions sur GitHub, CurseForge, WoWInterface ou Wago. Aucun compte GitHub ou CurseForge n’est nécessaire.

## Démarrer

1. Vérifie que `python --version` affiche Python 3.13 ou une version ultérieure. Le lanceur utilise aussi `curl.exe`, fourni avec Windows récent.
2. Télécharge [Mettre-a-jour-WoW-Forever.cmd](./Mettre-a-jour-WoW-Forever.cmd) avec le bouton de téléchargement du fichier sur GitHub. Place-le dans un dossier où tu peux écrire.
3. Ferme WoW et double-clique sur le fichier. Chaque ligne affiche le nom du dossier, la version locale et la source retenue. Après une installation réussie, un nouveau passage affiche « À jour ».

Le lanceur cherche l’installation standard et consulte le registre Windows. En lancement interactif, s’il ne trouve pas le jeu, il propose de sélectionner le dossier et mémorise le choix sur le PC. Tu peux aussi indiquer directement le chemin dans PowerShell.

```powershell
.\Mettre-a-jour-WoW-Forever.cmd --addons-dir "D:\Jeux\World of Warcraft\_forever_\Interface\AddOns"
```

Pour vérifier sans installer, y compris pendant que WoW tourne, utilise le mode de vérification. Il peut télécharger des archives dans un dossier temporaire pour vérifier leur compatibilité.

```powershell
.\Mettre-a-jour-WoW-Forever.cmd --check
```

## Comment un addon est reconnu

| Source | Indice lu dans le fichier de l’addon | Publication recherchée |
| --- | --- | --- |
| GitHub | Adresse du dépôt, par exemple dans `X-GitHub`, `X-Source` ou `X-Website` | Archive jointe à la dernière publication stable. Priorité au fichier Forever lorsqu’il y a plusieurs éditions. |
| CurseForge | `X-Curse-Project-ID` ou adresse du projet | Fichier stable annoncé pour la version du client, via CFWidget. |
| WoWInterface | `X-WoWI-ID` ou adresse de la fiche | Fichier publié par le projet sur WoWInterface. |
| Wago Addons | `X-Wago-ID` | Version stable de l’édition Forever. Ce service demande une clé d’accès dans la variable d’environnement `WAGO_API_TOKEN`. |

Si plusieurs sources utilisables sont déclarées, le lanceur compare leurs versions et retient la plus récente qu’il peut confirmer. Pour une mise à jour, il vérifie notamment que l’archive contient le dossier attendu, que son manifeste est compatible avec le client Forever installé et que sa version est comparable. Les archives GitHub ambiguës et les versions illisibles sont signalées. Les modules de Blizzard sont ignorés.

**Addon sans identifiant.** Le lanceur conserve quelques correspondances connues de nom et d’auteur. Pour les autres, il consulte l’[index public d’instawow](https://github.com/layday/instawow-data/tree/data). Pour reconnaître automatiquement un projet CurseForge, il exige un seul candidat au nom de dossier exact et compare tous les fichiers `.toc`, `.lua` et `.xml` locaux avec une archive de la version déjà installée. Une correspondance incertaine laisse le dossier en place. Le jeu et les fichiers locaux ne sont pas envoyés aux services consultés.

**Associer soi-même un projet.** À côté du lanceur, crée un fichier `sources.json` avec le nom exact du dossier local et le projet choisi. Cette association est prioritaire. Voici un exemple pour deux addons réels.

```json
{
  "BugSack": "github:funkydude/BugSack",
  "Leatrix_Plus": "curse:94855"
}
```

Les autres formats acceptés sont `wowi:5995` (identifiant numérique WoWInterface de BugSack) et `wago:rkGrrgGy` (son identifiant Wago). Tu peux fournir un fichier distinct par installation avec `--sources "D:\Jeux\sources.json"`. Le fichier contient uniquement des références de projets. Garde toute clé d’accès hors de ce fichier.

## Sauvegardes et limites

- Avant de remplacer les modules, le lanceur crée et vérifie une archive dans `Sauvegardes WoW Forever`, à côté du fichier `.cmd`. L’option `--backup-dir` permet de choisir un autre dossier. Les réglages de personnages dans `WTF` restent en place.
- Le lanceur met à jour les projets déjà installés. Il ne propose pas de boutique d’addons. Les modules de certains packs, dont Polestar et Deadly Boss Mods, sont traités ensemble. Une dépendance obligatoire manquante peut nécessiter une installation manuelle.
- Si une publication stable est absente, si l’édition Forever manque ou si l’auteur a modifié la numérotation d’une façon non comparable, le lanceur le signale. Une source en panne n’empêche pas d’utiliser une autre source valide pour le même addon.
- Si la vérification des fichiers installés échoue, le lanceur tente de remettre les anciens modules. Après une coupure du PC, un dossier `_forever_\.mise-a-jour-addons` peut subsister. Vérifie son contenu et la dernière sauvegarde avant de relancer. Pour restaurer manuellement un module, ferme WoW, déplace son dossier actuel hors de `Interface\AddOns` et copie l’ancien dossier depuis l’archive.

## Tests

Sous Windows, lance `python -m unittest discover -s tests -v`. Les tests fonctionnent hors ligne dans des dossiers temporaires, sans toucher à ton jeu.
