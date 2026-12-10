# WoW Forever Addon Updater for Windows

[Download the Windows x64 executable](https://github.com/RaidenIvy/wow-forever-addon-updater/releases/latest/download/WoW-Forever-Addon-Updater.exe). This is the only file players need. The native Rust executable includes all four translations. Neither Rust nor Python needs to be installed. Save it in a writable folder, close WoW Forever and double-click the file. An Internet connection is required to check releases. The executable is unsigned and Windows may show a SmartScreen warning. The [release page](https://github.com/RaidenIvy/wow-forever-addon-updater/releases/latest) includes a SHA-256 checksum.

The updater finds the game folder, reads the installed addon manifests and checks their published versions. Before replacing addons it verifies that the package targets the installed Forever client and backs up the old modules. Your character settings stay in the game’s `WTF` folder. Projects that cannot be identified reliably are reported and left untouched.

## Progress

In an interactive console the top line shows the current step, the number of projects checked and any active archive download. Preparation, backup and verified installation follow when updates are available. The addon report is printed below. In check-only mode there are two steps. Redirected output contains one line per stage.

## Language

The interface follows your Windows display-language preferences. French, English, German and Spanish are built in. Other languages fall back to English if none of your preferred languages is supported. You can override automatic selection with `--lang fr`, `--lang en`, `--lang de` or `--lang es`.

## Check without installing

```powershell
.\WoW-Forever-Addon-Updater.exe --check
```

If the game is not found, the updater offers a Windows folder picker when started interactively. You can also pass `--addons-dir "D:\Games\World of Warcraft\_forever_\Interface\AddOns"`. Type `--help` for the other options. Run `cargo test --release --locked` and `.\tools\build_release.ps1` on Windows x64 to test and build from source. The program uses the Windows copy of curl for HTTPS. All addon discovery, ZIP handling, backup, file verification and rollback run in Rust. See the [French README](./README.md) for additional details.

[Benchmark results and test conditions](./docs/benchmarks/v2-windows-x64.md) · [Raw timings](./docs/benchmarks/v2-windows-x64.csv). GitHub may temporarily rate-limit anonymous checks. Retry later if a project has no available source.
