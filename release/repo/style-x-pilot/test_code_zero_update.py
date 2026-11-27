import copy
import importlib.machinery
import importlib.util
import json
from pathlib import Path
import subprocess
import tempfile
import unittest


loader = importlib.machinery.SourceFileLoader("code_zero_update", str(Path(__file__).with_name("code-zero-update")))
spec = importlib.util.spec_from_loader(loader.name, loader)
update = importlib.util.module_from_spec(spec)
loader.exec_module(update)


class SignedReleaseTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        tmp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(tmp.cleanup)
        home = Path(tmp.name)
        cls.gpg = ["/usr/bin/gpg", "--homedir", str(home), "--batch", "--pinentry-mode", "loopback", "--passphrase", ""]
        cls.signer = "Style-X Test <code-zero@example.invalid>"
        subprocess.run([*cls.gpg, "--quick-generate-key", cls.signer, "ed25519", "sign", "1d"],
                       capture_output=True, check=True)
        update.SIGNER = subprocess.check_output([*cls.gpg, "--with-colons", "--fingerprint", cls.signer], text=True).split("fpr:::::::::")[1].split(":")[0]
        update.KEYRING = str(home / "release.gpg")
        subprocess.run([*cls.gpg, "--output", update.KEYRING, "--export", update.SIGNER], check=True)

    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.temp = Path(tmp.name)
        self.manifest = {
            "schema": 1, "package": update.PACKAGE, "version": "2.33.87-10",
            "tag": "style-x-2.33.87-10", "revision": "a" * 40,
            "notes": "Ajustes de temperatura\n- Organização de monitores",
            "assets": {"x86_64": {"name": f"{update.PACKAGE}-2.33.87-10-x86_64.pkg.tar.zst",
                                 "size": 500, "sha256": "0" * 64}},
        }
        self.apps = {
            "ryoku-rashin": {"name": "ryoku-rashin-1.1.1-2-x86_64.pkg.tar.zst",
                            "version": "1:1.1.1-2", "sha256": "a" * 64, "size": 300},
            "ryotunes": {"name": "ryotunes-1.2.7-2-x86_64.pkg.tar.zst",
                         "version": "1:1.2.7-2", "sha256": "b" * 64, "size": 400},
        }

    def sign(self, manifest, directory=None):
        directory = directory or self.temp
        body = directory / "unsigned.json"
        body.write_text(json.dumps(manifest, ensure_ascii=False) + "\n", encoding="utf-8")
        signed = directory / "code-zero.asc"
        subprocess.run([*self.gpg, "--output", str(signed), "--clearsign", str(body)], check=True)
        return signed

    def test_signed_release_and_pacman_version_order(self):
        self.assertEqual(update.read_release(self.temp, self.sign(self.manifest)), self.manifest)
        self.assertTrue(update.newer("2.33.87-10", "2.33.87-9"))
        self.assertFalse(update.newer("2.33.87-9", "2.33.87-10"))
        self.assertFalse(update.newer("2.33.87-10", "2.33.87-10"))

    def test_tampered_notes_are_not_displayed(self):
        signed = self.sign(self.manifest)
        signed.write_bytes(signed.read_bytes().replace(b"temperatura", b"adulterado"))
        with self.assertRaises(update.UpdateError):
            update.read_release(self.temp, signed)

    def test_signature_does_not_authorize_out_of_scope_assets(self):
        for field, value in (("name", "../ryoku.pkg.tar.zst"), ("sha256", "../index"), ("size", True)):
            with self.subTest(field=field):
                with tempfile.TemporaryDirectory(dir=self.temp) as tmp:
                    path = Path(tmp)
                    manifest = copy.deepcopy(self.manifest)
                    manifest["assets"]["x86_64"][field] = value
                    with self.assertRaises(update.UpdateError):
                        update.read_release(path, self.sign(manifest, path))

    def test_signed_apps_only_after_pilot_bootstrap_without_new_installs_or_downgrades(self):
        self.manifest["apps"] = {"x86_64": self.apps}
        release = update.read_release(self.temp, self.sign(self.manifest))
        installed = {update.PACKAGE: "2.33.87-9", "ryoku-rashin": "1:1.1.1-1"}
        pending = update.pending_packages(release, "x86_64", installed)
        self.assertEqual(set(pending), {update.PACKAGE, "ryoku-rashin"})
        installed[update.PACKAGE] = release["version"]
        installed["ryotunes"] = "1:1.2.7-3"
        self.assertEqual(update.pending_packages(release, "x86_64", installed),
                         {"ryoku-rashin": self.apps["ryoku-rashin"]})
        installed["ryoku-rashin"] = self.apps["ryoku-rashin"]["version"]
        self.assertEqual(update.pending_packages(release, "x86_64", installed), {})

    def test_installed_components_are_offered_after_bootstrap(self):
        hub = {"name": "ryoku-hub-1.1.1-2-x86_64.pkg.tar.zst",
               "version": "1:1.1.1-2", "size": 300, "sha256": "a" * 64}
        hypr = dict(hub, name="ryoku-desktop-hyprland-1.1.1-2-x86_64.pkg.tar.zst")
        self.manifest["components"] = {"x86_64": {"ryoku-desktop-hyprland": hypr, "ryoku-hub": hub}}
        release = update.read_release(self.temp, self.sign(self.manifest))
        installed = {update.PACKAGE: release["version"], "ryoku-hub": "1:1.1.1-1"}
        self.assertEqual(update.pending_packages(release, "x86_64", installed), {"ryoku-hub": hub})
        installed["ryoku-hub"] = "1:1.1.1-3"
        self.assertEqual(update.pending_packages(release, "x86_64", installed), {})

    def test_signed_manifest_cannot_redirect_an_app_asset_or_add_a_system_package(self):
        music = self.apps["ryotunes"]
        for apps in ({"ryotunes": dict(music, name="../" + music["name"])},
                     {"ryotunes": dict(music, version="1.2.7-2")},
                     {"linux": music}):
            with self.subTest(apps=apps), tempfile.TemporaryDirectory(dir=self.temp) as tmp:
                path = Path(tmp)
                self.manifest["apps"] = {"x86_64": apps}
                with self.assertRaises(update.UpdateError):
                    update.read_release(path, self.sign(self.manifest, path))
        with tempfile.TemporaryDirectory(dir=self.temp) as tmp:
            path = Path(tmp)
            self.manifest.pop("apps")
            self.manifest["components"] = {"x86_64": {"ryotunes": music}}
            with self.assertRaises(update.UpdateError):
                update.read_release(path, self.sign(self.manifest, path))

    def test_package_signature_covers_the_archive_bytes(self):
        package = self.temp / "style-x.pkg.tar.zst"
        package.write_bytes(b"package bytes")
        signature = package.with_suffix(".sig")
        subprocess.run([*self.gpg, "--output", str(signature), "--detach-sign", str(package)], check=True)
        update.verify(self.temp, signature, package=package)
        package.write_bytes(b"other bytes")
        with self.assertRaises(update.UpdateError):
            update.verify(self.temp, signature, package=package)


if __name__ == "__main__":
    unittest.main()
