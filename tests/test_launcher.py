import tempfile
import types
import unittest
import zipfile
from pathlib import Path
from unittest.mock import patch

launcher = Path(__file__).resolve().parents[1] / "Mettre-a-jour-WoW-Forever.cmd"
module = types.ModuleType("wow_forever_updater")
source = launcher.read_bytes().split(b"\n#--WOW-PYTHON--#", 1)[1]
exec(compile(source, str(launcher), "exec"), module.__dict__)
module.LANG = "fr"  # Legacy assertions use the French wording, on any build machine.


class LauncherTests(unittest.TestCase):
    def test_versions(self):
        self.assertEqual(module.version("Plater-v664-Forever"), (664,))
        self.assertLess(module.version("6.8.1"), module.version("6.13.0"))

    def test_forever_manifest(self):
        with tempfile.TemporaryDirectory() as tmp:
            addon = Path(tmp) / "Demo"
            addon.mkdir()
            (addon / "Demo.toc").write_text("## Interface: 00000\n")
            (addon / "Demo_Forever.toc").write_text("## Interface: 16001\n## Version: 1.2\n")
            self.assertEqual(module.manifest(addon, 16001)[:2], ("1.2", True))
            self.assertFalse(module.manifest(addon, 16002)[1])

    def test_restore_after_failed_verification(self):
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            root, stage, copies = base / "AddOns", base / "run" / "stage", base / "copies"
            for parent, value in ((root, b"old"), (stage, b"new")):
                (parent / "Demo").mkdir(parents=True)
                (parent / "Demo" / "main.lua").write_bytes(value)
            with patch.object(module, "game_closed"), self.assertRaises(ValueError):
                module.install(root, stage, {"Demo": {"main.lua": "invalid"}}, copies)
            self.assertEqual((root / "Demo" / "main.lua").read_bytes(), b"old")
            with zipfile.ZipFile(next(copies.glob("*.zip"))) as archive:
                self.assertEqual(archive.read("AddOns/Demo/main.lua"), b"old")
