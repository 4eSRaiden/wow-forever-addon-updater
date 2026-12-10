# WoW Forever Addon Updater for Windows

[Download the Windows x64 executable](https://github.com/4eSRaiden/wow-forever-addon-updater/releases/latest/download/WoW-Forever-Addon-Updater.exe). This is the only file players need. It contains the program, Python and the translations. Save it in a writable folder, close WoW Forever and double-click the file. An Internet connection is required to check releases. The executable is unsigned and Windows may show a SmartScreen warning. The [release page](https://github.com/4eSRaiden/wow-forever-addon-updater/releases/latest) includes a SHA-256 checksum.

The updater finds the game folder, reads the installed addon manifests and checks their published versions. Before replacing addons it verifies that the package targets the installed Forever client and backs up the old modules. Your character settings stay in the game’s `WTF` folder. Projects that cannot be identified reliably are reported and left untouched.

## Language

The interface follows your Windows display-language preferences. French, English, German and Spanish are built in. Other languages fall back to English if none of your preferred languages is supported. You can override automatic selection with `--lang fr`, `--lang en`, `--lang de` or `--lang es`.

## Check without installing

```powershell
.\WoW-Forever-Addon-Updater.exe --check
```

If the game is not found, the updater offers a Windows folder picker when started interactively. You can also pass `--addons-dir "D:\Games\World of Warcraft\_forever_\Interface\AddOns"`. Type `--help` for the other options. For technical details and build instructions see the [French README](./README.md).
