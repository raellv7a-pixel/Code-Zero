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
