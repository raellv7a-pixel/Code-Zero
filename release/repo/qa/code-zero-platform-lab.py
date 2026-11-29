#!/usr/bin/env python3
"""Run signed Code-Zero v2 transactions in disposable Arch Pacman lab roots."""
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest


QA = Path(__file__).resolve().parent
CHECKOUT = QA.parents[2]
SOURCE = QA.parent / "style-x-pilot"
PILOT = "ryoku-style-x-pilot"
BRIDGE = "2.33.87-14"
PLATFORM = "2.33.87-15"
CORE = "code-zero-lab-core"
ADDITION = "code-zero-lab-addition"
LEGACY = "code-zero-lab-legacy"
OBSOLETE = "code-zero-lab-obsolete"
RETAINED = "code-zero-lab-retained"
OPTIONAL = "code-zero-lab-optional"
IF_INSTALLED = "code-zero-lab-if-installed"
MISSING = "code-zero-lab-missing"
UNAVAILABLE = "code-zero-lab-unavailable"
CONFLICT = "code-zero-lab-conflict"


def run(*args, status=0):
    result = subprocess.run(args, capture_output=True, text=True, timeout=30)
    if result.returncode != status:
        raise AssertionError(f"{args!r}: expected exit {status}, got {result.returncode}\n"
                             f"stdout:\n{result.stdout}\nstderr:\n{result.stderr}")
    return result


def sha256(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def signature(path):
    return path.with_name(path.name + ".sig")


def payload(package):
    return Path("usr/share/code-zero-lab") / package


class PlatformLab(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        local = CHECKOUT / "local"
        local.mkdir(exist_ok=True)
        work = tempfile.TemporaryDirectory(prefix="cz-platform-", dir=local)
        cls.addClassCleanup(work.cleanup)
        cls.work = Path(work.name)
        cls.keys = cls.work / "gpg"
        cls.keys.mkdir(mode=0o700)
        cls.addClassCleanup(run, "gpgconf", "--homedir", cls.keys, "--kill", "gpg-agent")
        cls.gpg("--quick-generate-key", "Code-Zero Platform Lab (test only)", "ed25519", "sign", "0")
        cls.archives = cls.work / "archives"
        cls.archives.mkdir()
        cls.gpg("--armor", "--output", cls.archives / "qa-key.asc", "--export")
        cls.gpg("--output", cls.archives / "qa-key.gpg", "--export")

        cls.native = cls.work / "alpm-transaction"
        flags = run("pkg-config", "--cflags", "--libs", "libalpm").stdout.split()
        run("cc", "-std=c11", "-O2", "-Wall", "-Wextra", "-Werror",
            SOURCE / "alpm-transaction.c", "-o", cls.native, *flags)
        cls.bridge = cls.package(PILOT, BRIDGE)
        cls.platform = cls.package(PILOT, PLATFORM, f"depend = {CORE}>=1.0")
        cls.core = cls.package(CORE)
        cls.core_changed = cls.package(CORE, "1.1-1")
        cls.core_update = cls.package(CORE, "2.0-1")
        cls.legacy = cls.package(LEGACY)
        cls.obsolete = cls.package(OBSOLETE)
        cls.retained = cls.package(RETAINED, "1.0-1", f"depend = {LEGACY}")
        cls.addition = cls.package(ADDITION, "1.0-1", f"depend = {CORE}>=2.0",
                                   f"conflict = {LEGACY}", f"replaces = {LEGACY}", f"provides = {LEGACY}")
        cls.replacement = cls.package(ADDITION, "1.1-1")
        cls.optional = cls.package(OPTIONAL)
        cls.optional_newer = cls.package(OPTIONAL, "1.0-2")
        cls.replacement_newer = cls.package(ADDITION, "1.1-2")
        cls.if_installed = cls.package(IF_INSTALLED)
        cls.missing = cls.package(MISSING, "1.0-1", f"depend = {UNAVAILABLE}>=2")
        cls.conflict = cls.package(CONFLICT)

    @classmethod
    def gpg(cls, *args):
        return run("gpg", "--no-options", "--homedir", cls.keys, "--batch", "--pinentry-mode", "loopback",
                   "--passphrase", "", *args)

    @classmethod
    def package(cls, name, version="1.0-1", *metadata):
        path = cls.archives / f"{name}-{version}-any.pkg.tar.zst"
        with tempfile.TemporaryDirectory(dir=cls.work) as staging:
            tree = Path(staging)
            (tree / ".PKGINFO").write_text("\n".join((
                f"pkgname = {name}", f"pkgbase = {name}", f"pkgver = {version}",
                "pkgdesc = Code-Zero Platform Lab fixture", "arch = any", "size = 0", *metadata, "",
            )))
            marker = tree / payload(name)
            marker.parent.mkdir(parents=True)
            marker.write_text(f"{name} {version}\n")
            if name == PILOT:
                for source, dest, mode in (
                    (SOURCE / "code-zero-update", "usr/bin/code-zero-update", 0o755),
                    (SOURCE / "code_zero_platform.py", "usr/lib/code-zero/code_zero_platform.py", 0o644),
                    (SOURCE / "user_config.py", "usr/lib/code-zero/user_config.py", 0o644),
                    (cls.native, "usr/lib/code-zero/alpm-transaction", 0o755),
                    (cls.archives / "qa-key.gpg", "usr/share/code-zero/release.gpg", 0o644),
                ):
                    target = tree / dest
                    target.parent.mkdir(parents=True, exist_ok=True)
                    shutil.copyfile(source, target)
                    target.chmod(mode)
            run("bsdtar", "--zstd", "--uid", "0", "--gid", "0", "--uname", "root", "--gname", "root",
                "-cf", path, "-C", tree, ".PKGINFO", "usr")
        cls.gpg("--output", signature(path), "--detach-sign", path)
        entry = {"package": name, "version": version, "name": path.name, "size": path.stat().st_size,
                 "sha256": sha256(path), "role": "owned", "mode": "required", "description": f"Lab: {name}"}
        return entry

    def setUp(self):
        with_work = tempfile.TemporaryDirectory(prefix="case-", dir=self.work)
        self.addCleanup(with_work.cleanup)
        work = Path(with_work.name)
        self.root = work / "root"
        self.assets = work / "assets"
        shutil.copytree(self.archives, self.assets, copy_function=os.link)
        self.state = self.root / "var/lib/code-zero/update-v2"
        self.lab("init", self.assets / "qa-key.asc")
        self.lab("trust-test-key")
        self.pacman_install(self.bridge)

    def lab(self, action, *args, status=0):
        return run(sys.executable, QA / "style-x-pacman-lab.py", self.root, self.assets, action, *args, status=status)

    def pacman_install(self, *packages):
        self.lab("pacman", "-U", "--noconfirm", "--", *(f"/assets/{pkg['name']}" for pkg in packages))

    def versions(self):
        return dict(line.split(maxsplit=1) for line in self.lab("pacman", "-Q").stdout.splitlines())

    def publish(self, *packages, remove=(), version=PLATFORM):
        tag = f"code-zero-{version}"
        bundle = self.assets / tag
        bundle.mkdir()
        manifest = bundle / "code-zero.asc"
        body = self.assets / "manifest.json"
        body.write_text(json.dumps({"schema": 2, "version": version, "tag": tag, "revision": "a" * 40,
                                    "notes": "Signed offline lab release",
                                    "plans": {os.uname().machine: {"packages": packages, "remove": remove,
                                                                  "configuration": []}}}))
        self.gpg("--output", manifest, "--clearsign", body)
        published = [manifest]
        for pkg in packages:
            archive = self.archives / pkg["name"]
            for source in (archive, signature(archive)):
                target = bundle / source.name
                shutil.copyfile(source, target)
                published.append(target)
        (self.assets / "releases-1.json").write_text(json.dumps([{
            "tag_name": tag, "draft": False, "prerelease": True,
            "assets": [{"name": file.name, "state": "uploaded", "size": file.stat().st_size,
                        "digest": f"sha256:{sha256(file)}"} for file in published],
        }]))
        return bundle

    def check(self):
        return json.loads(self.lab("check").stdout)

    def plan(self, release, *options):
        return json.loads(self.lab("plan", release["tag"], release["digest"], *options).stdout)

    def install(self, plan, *options, error=None):
        result = self.lab("install", plan["tag"], plan["digest"], plan["planDigest"], *options,
                          status=1 if error else 0)
        if error:
            self.assertIn(error, result.stderr)
        return [json.loads(line) for line in result.stdout.splitlines()]

    def assert_operations(self, plan, **expected):
        self.assertEqual({row["id"]: (row["action"], row["selected"], row["required"], row.get("replaces", []))
                          for row in plan["operations"]}, expected)

    def assert_packages(self, *, installed=(), absent=()):
        versions = self.versions()
        for entry in installed:
            name, version = entry["package"], entry["version"]
            self.assertEqual(versions.get(name), version, name)
            self.assertEqual((self.root / payload(name)).read_text(), f"{name} {version}\n")
        for name in absent:
            self.assertNotIn(name, versions)
            self.assertFalse((self.root / payload(name)).exists(), name)
        self.assertFalse((self.root / "var/lib/pacman/db.lck").exists())

    def assert_phase(self, phase):
        self.assertEqual(json.loads((self.state / "journal.json").read_bytes())["phase"], phase)

    def test_bootstrap_without_preinstalled_components(self):
        self.assert_packages(installed=(self.bridge,), absent=(CORE, IF_INSTALLED, OPTIONAL))
        bundle = self.publish(self.platform, self.core, dict(self.if_installed, mode="if-installed"),
                              dict(self.optional, mode="optional"))
        checked = self.check()
        self.assertEqual((checked["schema"], checked["state"], checked["installed"], checked["digest"]),
                         (2, "available", BRIDGE, sha256(bundle / "code-zero.asc")))
        self.assert_operations(checked, **{PILOT: ("update", True, True, []), CORE: ("install", True, True, []),
                                           OPTIONAL: ("install", False, False, [])})
        events = self.install(checked)
        self.assertEqual([event["package"] for event in events if event["stage"] == "verified"], [PILOT, CORE])
        self.assert_packages(installed=(self.platform, self.core), absent=(IF_INSTALLED, OPTIONAL))
        self.assertEqual(self.check()["installed"], PLATFORM)
        self.assertEqual((self.state / "accepted.asc").read_bytes(), (bundle / "code-zero.asc").read_bytes())

    def test_existing_replacement_and_retirement_share_a_transaction(self):
        replacement = self.replacement
        self.pacman_install(replacement, self.legacy)
        self.publish(dict(replacement, replaces=[LEGACY]))
        plan = self.check()
        self.assert_operations(plan, **{ADDITION: ("replace", True, True, [LEGACY])})
        events = self.install(plan)
        self.assertEqual([event["package"] for event in events if event["stage"] == "verified"], [ADDITION])
        self.assert_packages(installed=(replacement,), absent=(LEGACY,))

    def test_reviewed_changes_and_optional_selection(self):
        self.pacman_install(self.core, self.legacy, self.obsolete, self.retained)
        bundle = self.publish(self.core_update, dict(self.addition, replaces=[LEGACY]),
                              dict(self.optional, mode="optional"),
                              remove=({"package": OBSOLETE, "mode": "required", "description": "Retire old fixture"},))
        stale = self.check()
        self.assert_operations(stale, **{CORE: ("update", True, True, []), ADDITION: ("replace", True, True, [LEGACY]),
                                         OBSOLETE: ("remove", True, True, []), OPTIONAL: ("install", False, False, [])})
        self.pacman_install(self.core_changed)  # Change the reviewed state, not the signed manifest.
        self.install(stale, error="O plano de instalação mudou")
        plan = self.plan(stale)
        self.assertNotEqual(plan["planDigest"], stale["planDigest"])
        self.assertEqual(next(row for row in plan["operations"] if row["id"] == CORE)["from"], "1.1-1")
        self.install(plan, OPTIONAL, error="O plano de instalação mudou")

        archive = bundle / self.core_update["name"]
        original = archive.read_bytes()
        archive.write_bytes(original[:-1] + bytes([original[-1] ^ 1]))  # Size and release index still match.
        try:
            self.assertEqual(self.install(plan, error=f"{CORE}: o arquivo diverge do manifesto assinado"),
                             [{"stage": "download", "package": CORE, "completed": 0, "total": 2}])
        finally:
            archive.write_bytes(original)
        self.assertFalse((self.state / "journal.json").exists())
        self.assertFalse((self.state / "accepted.asc").exists())
        self.assert_packages(installed=(self.core_changed, self.legacy, self.obsolete, self.retained),
                             absent=(ADDITION, OPTIONAL))

        events = self.install(plan)
        self.assertEqual([event["stage"] for event in events][-3:], ["prepare", "transaction", "done"])
        self.assert_packages(installed=(self.core_update, self.addition, self.retained), absent=(LEGACY, OBSOLETE, OPTIONAL))
        chosen = self.plan(self.check(), OPTIONAL)
        self.assert_operations(chosen, **{OPTIONAL: ("install", True, False, [])})
        self.install(chosen, OPTIONAL)
        self.assert_packages(installed=(self.core_update, self.addition, self.optional, self.retained),
                             absent=(LEGACY, OBSOLETE))
        self.assertEqual(self.check()["state"], "current")

    def test_newer_installed_optional_package_is_not_a_pending_change(self):
        newer = self.optional_newer
        self.pacman_install(newer)
        self.publish(dict(self.optional, mode="optional"))

        checked = self.check()
        self.assertEqual(checked["state"], "current")
        self.assert_operations(checked)
        requested = self.plan(checked, OPTIONAL)
        self.assert_operations(requested)
        self.install(requested, OPTIONAL, error="Não há operações de pacote selecionadas")
        self.assert_packages(installed=(newer,))

    def test_newer_installed_packages_still_block_required_changes_and_replacements(self):
        newer_replacement = self.replacement_newer
        self.pacman_install(self.core_changed, self.legacy, newer_replacement)
        self.publish(self.core, dict(self.replacement, mode="optional", replaces=[LEGACY]))

        checked = self.check()
        self.assert_operations(checked, **{CORE: ("blocked", True, True, []),
                                           ADDITION: ("blocked", False, False, [LEGACY])})
        self.install(checked, error="O plano contém uma substituição incompatível")
        self.assert_packages(installed=(self.core_changed, self.legacy, newer_replacement))

    def test_preparation_rejects_implicit_removal_and_missing_dependency(self):
        self.pacman_install(self.core, self.legacy)
        self.publish(self.core_update, self.addition)  # Archive declares a conflict; manifest does not approve removal.
        first = self.check()
        self.assert_operations(first, **{CORE: ("update", True, True, []), ADDITION: ("install", True, True, [])})
        events = self.install(first, error=f"{ADDITION} conflicts with {LEGACY}")
        self.assertNotIn("transaction", [event["stage"] for event in events])
        self.assert_phase("rejected")
        self.assert_packages(installed=(self.core, self.legacy), absent=(ADDITION,))

        self.publish(self.core_update, self.missing, version="2.33.87-16")
        events = self.install(self.check(), error=f"{MISSING} requires {UNAVAILABLE}>=2")
        self.assertNotIn("transaction", [event["stage"] for event in events])
        self.assert_phase("rejected")
        self.assertFalse((self.state / "accepted.asc").exists())
        self.assert_packages(installed=(self.core, self.legacy), absent=(MISSING, UNAVAILABLE))

    def test_recovery_replays_verified_batch_without_release_transport(self):
        self.pacman_install(self.core)
        bundle = self.publish(self.core_update, self.conflict)
        plan = self.check()
        blocker = self.root / payload(CONFLICT)
        blocker.write_text("unmanaged file\n")
        events = self.install(plan, error=f"{CONFLICT}: conflicting file /target/{payload(CONFLICT)}")
        self.assertEqual([event["stage"] for event in events][-2:], ["prepare", "transaction"])
        self.assertEqual(blocker.read_text(), "unmanaged file\n")
        self.assertNotIn(CONFLICT, self.versions())
        self.assert_packages(installed=(self.core,))
        self.assert_phase("interrupted")
        self.assertFalse((self.state / "accepted.asc").exists())

        self.assertEqual(self.check()["state"], "recovery")
        self.install(plan, error="Recupere a transação anterior primeiro")
        signed = (bundle / "code-zero.asc").read_bytes()
        bundle.rename(self.assets / "offline-bundle")
        (self.assets / "releases-1.json").unlink()
        blocker.unlink()
        cached = self.state / "archives" / self.conflict["name"]
        original = cached.read_bytes()
        cached.write_bytes(original[:-1])
        self.assertIn(f"{CONFLICT}: o arquivo diverge do manifesto assinado", self.lab("recover", status=1).stderr)
        self.assert_phase("interrupted")
        self.assert_packages(installed=(self.core,), absent=(CONFLICT,))
        cached.write_bytes(original)

        events = [json.loads(line)["stage"] for line in self.lab("recover").stdout.splitlines()]
        self.assertEqual(events, ["prepare", "transaction", "done"])
        self.assert_phase("done")
        self.assertEqual((self.state / "accepted.asc").read_bytes(), signed)
        self.assertFalse((self.state / "archives").exists())
        self.assert_packages(installed=(self.core_update, self.conflict))


if __name__ == "__main__":
    unittest.main()
