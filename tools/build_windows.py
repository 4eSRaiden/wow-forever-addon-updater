"""Build the standalone Windows x64 release from the same source as the .cmd."""
import argparse
import hashlib
from importlib import metadata
from pathlib import Path
import platform
import re
import struct
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
NAME = "WoW-Forever-Addon-Updater"
SOURCE = ROOT / "Mettre-a-jour-WoW-Forever.cmd"


def notices():
    base = Path(sys.base_prefix)
    paths = [("Python", base / "LICENSE.txt")]
    for item in metadata.files("pyinstaller") or ():
        if item.name == "COPYING.txt" and ".dist-info" in str(item):
            paths.append(("PyInstaller", Path(item.locate())))
    for p in (base / "tcl").glob("*/license.terms"):
        paths.append((p.parent.name, p))
    return "\n\n".join(f"{name}\n{'=' * len(name)}\n{path.read_text(encoding='utf-8', errors='replace')}"
                       for name, path in paths)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out", type=Path, default=ROOT / "dist")
    args = parser.parse_args()
    if sys.platform != "win32" or platform.machine().lower() not in ("amd64", "x86_64") or struct.calcsize("P") != 8:
        parser.error("Use Windows with a 64-bit x86 Python interpreter.")
    out = args.out.resolve()
    out.mkdir(parents=True, exist_ok=True)
    _, marker, source = SOURCE.read_bytes().replace(b"\r\n", b"\n").partition(b"\n#--WOW-PYTHON--#\n")
    if not marker:
        raise ValueError("Python source marker missing")
    version = re.search(rb"(?m)^VERSION='(\d+\.\d+\.\d+)'$", source)[1].decode()
    version4 = tuple(map(int, version.split("."))) + (0,)
    with tempfile.TemporaryDirectory(prefix="wow-forever-build-") as tmp:
        tmp = Path(tmp)
        entry = tmp / "wow_forever.py"
        entry.write_bytes(source)
        notice = tmp / "THIRD-PARTY-NOTICES.txt"
        notice.write_text(notices(), encoding="utf-8")
        fields = {"FileDescription": "Mise à jour des addons de WoW Forever",
                  "FileVersion": version, "ProductName": "WoW Forever Addon Updater",
                  "ProductVersion": version, "OriginalFilename": NAME + ".exe"}
        strings = ",".join(f"StringStruct({k!r},{v!r})" for k,v in fields.items())
        ver = tmp / "version.txt"
        ver.write_text(f"VSVersionInfo(ffi=FixedFileInfo(filevers={version4!r},prodvers={version4!r},"
                       f"mask=63,flags=0,OS=262148,fileType=1,subtype=0,date=(0,0)),kids=["
                       f"StringFileInfo([StringTable('040C04B0',[{strings}])]),"
                       "VarFileInfo([VarStruct('Translation',[1036,1200])])])", encoding="utf-8")
        subprocess.run([sys.executable, "-m", "PyInstaller", "--noconfirm", "--clean",
                        "--onefile", "--console", "--noupx", "--exclude-module", "tkinter", "--name", NAME,
                        "--version-file", str(ver), "--add-data", f"{notice};.",
                        "--workpath", str(tmp / "work"), "--specpath", str(tmp),
                        "--distpath", str(out), str(entry)], check=True)
    exe = out / (NAME + ".exe")
    with exe.open("rb") as f:
        digest = hashlib.file_digest(f, "sha256").hexdigest()
    (out / "SHA256SUMS.txt").write_bytes(f"{digest}  {exe.name}\n".encode("ascii"))
    print(f"{exe.name}  {version}  {exe.stat().st_size:,} bytes  SHA256 {digest}")


if __name__ == "__main__":
    main()
