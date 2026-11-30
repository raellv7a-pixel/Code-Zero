#!/usr/bin/env python3
"""Run signed Code-Zero transactions in disposable Arch Pacman lab roots."""
import gzip
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest
from zipfile import ZipFile


QA = Path(__file__).resolve().parent
CHECKOUT = QA.parents[2]
SOURCE = QA.parent / "style-x-pilot"
PILOT = "ryoku-style-x-pilot"
SHELL = "ryoku-shell"
V1_BRIDGE = "2.33.87-12"
V1_MIGRATION = "2.33.87-13"
V1_SHELL = "1:1.1.1.r6235.g3f4f6ee.czlab-6"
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
LOCAL_EXTRA = Path("usr/share/code-zero-lab/same-version-extra")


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
        signing = tempfile.TemporaryDirectory(prefix="cz-platform-gpg-")
        cls.addClassCleanup(signing.cleanup)
        cls.keys = Path(signing.name)
        cls.addClassCleanup(run, "gpgconf", "--homedir", cls.keys, "--kill", "gpg-agent")
        cls.signers = {}
        cls.generate_key("official")
        cls.archives = cls.work / "archives"
        cls.archives.mkdir()
        cls.gpg("--armor", "--output", cls.archives / "qa-key.asc", "--export", cls.signers["official"])
        cls.gpg("--output", cls.archives / "qa-key.gpg", "--export", cls.signers["official"])

        cls.native = cls.work / "alpm-transaction"
        flags = run("pkg-config", "--cflags", "--libs", "libalpm").stdout.split()
        run("cc", "-std=c11", "-O2", "-Wall", "-Wextra", "-Werror",
            SOURCE / "alpm-transaction.c", "-o", cls.native, *flags)
        cls.bridge = cls.package(PILOT, BRIDGE)
        cls.platform = cls.package(PILOT, PLATFORM, f"depend = {CORE}>=1.0")
        arch = os.uname().machine
        cls.v1_bridge = cls.package(PILOT, V1_BRIDGE, arch=arch)
        cls.v1_migration = cls.package(PILOT, V1_MIGRATION, arch=arch)
        cls.v1_shell = cls.package(SHELL, V1_SHELL, arch=arch)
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
        for variant in ("local", "development", "foreign"):
            cls.generate_key(variant)
            cls.package(PILOT, BRIDGE, variant=variant, signer=variant)

    @classmethod
    def generate_key(cls, label):
        identity = f"Code-Zero Platform Lab {label} (test only)"
        cls.gpg("--quick-generate-key", identity, "ed25519", "sign", "0")
        listing = cls.gpg("--with-colons", "--list-secret-keys", identity).stdout
        cls.signers[label] = next(line.split(":")[9] for line in listing.splitlines() if line.startswith("fpr:"))

    @classmethod
    def gpg(cls, *args):
        return run("gpg", "--no-options", "--homedir", cls.keys, "--batch", "--pinentry-mode", "loopback",
                   "--passphrase", "", *args)

    @classmethod
    def package(cls, name, version="1.0-1", *metadata, arch="any", variant="official", signer="official"):
        directory = cls.archives if variant == "official" else cls.archives / variant
        directory.mkdir(exist_ok=True)
        path = directory / f"{name}-{version.split(':')[-1]}-{arch}.pkg.tar.zst"
        with tempfile.TemporaryDirectory(dir=cls.work) as staging:
            tree = Path(staging)
            (tree / ".PKGINFO").write_text("\n".join((
                f"pkgname = {name}", f"pkgbase = {name}", f"pkgver = {version}",
                "pkgdesc = Code-Zero Platform Lab fixture", "url = ", f"arch = {arch}", "size = 0",
                "packager = Code-Zero Platform Lab", "builddate = 1700000000", *metadata, "",
            )))
            marker = tree / payload(name)
            marker.parent.mkdir(parents=True)
            marker.write_text(f"{name} {version}\n" if variant == "official" else f"{name} {version} ({variant})\n")
            if variant == "local":
                (tree / LOCAL_EXTRA).write_text("Local build only\n")
            if name == PILOT:
                for source, dest, mode in (
                    (SOURCE / "code-zero-update", "usr/bin/code-zero-update", 0o755),
                    (SOURCE / "code_zero_platform.py", "usr/lib/code-zero/code_zero_platform.py", 0o644),
                    (SOURCE / "offline_update.py", "usr/lib/code-zero/offline_update.py", 0o644),
                    (SOURCE / "update_history.py", "usr/lib/code-zero/update_history.py", 0o644),
                    (SOURCE / "user_config.py", "usr/lib/code-zero/user_config.py", 0o644),
                    (cls.native, "usr/lib/code-zero/alpm-transaction", 0o755),
                    (cls.archives / "qa-key.gpg", "usr/share/code-zero/release.gpg", 0o644),
                ):
                    target = tree / dest
                    target.parent.mkdir(parents=True, exist_ok=True)
                    shutil.copyfile(source, target)
                    target.chmod(mode)
            ownership = ("--uid", "0", "--gid", "0", "--uname", "root", "--gname", "root")
            mtree = run("bsdtar", *ownership, "--format=mtree",
                        "--options=mtree:sha256,mtree:type,mtree:link,mtree:size,mtree:mode",
                        "-cf", "-", "-C", tree, "usr").stdout
            (tree / ".MTREE").write_bytes(gzip.compress(mtree.encode(), mtime=0))
            run("bsdtar", "--zstd", *ownership, "-cf", path, "-C", tree, ".PKGINFO", ".MTREE", "usr")
        cls.gpg("--local-user", cls.signers[signer], "--output", signature(path), "--detach-sign", path)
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
        cache = self.root / "var/cache/pacman/pkg"
        for pkg in packages:
            archive = self.assets / pkg["name"]
            for file in (archive, signature(archive)):
                shutil.copyfile(file, cache / file.name)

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
        self.gpg("--local-user", self.signers["official"], "--output", manifest, "--clearsign", body)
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

    def publish_v1(self, version, pilot, *, companion=None):
        tag = f"style-x-{version}"
        bundle = self.assets / ("latest" if companion is None else tag)
        bundle.mkdir()
        arch = os.uname().machine
        release = {"schema": 1, "tag": tag, "package": PILOT, "version": version,
                   "notes": "Signed Style-X migration fixture", "revision": "a" * 40,
                   "assets": {arch: pilot}}
        if companion is None:
            release["next"] = f"style-x-{V1_MIGRATION}"
        else:
            release["companion"] = {arch: companion}
        body = self.assets / "manifest.json"
        body.write_text(json.dumps(release))
        self.gpg("--local-user", self.signers["official"], "--output", bundle / "code-zero.asc", "--clearsign", body)
        for entry in (pilot,) if companion is None else (pilot, companion):
            archive = self.assets / entry["name"]
            for file in (archive, signature(archive)):
                shutil.copyfile(file, bundle / file.name)

    def trust_local(self, mode):
        keys = self.root / "etc/code-zero/update-keys"
        keys.mkdir(parents=True, exist_ok=True)
        self.gpg("--output", keys / f"{mode}.gpg", "--export", self.signers[mode])

    def pack(self, variant="local", *, notes="Offline lab review notes", explicit=True, output=None):
        mode = "development" if variant == "development" else "local"
        if output is None:
            output = f"{variant}.czupdate"
        bundle = f"/target/{output}"
        private_key = self.root / "lab-signing-key"
        self.gpg("--output", private_key, "--export-secret-keys", self.signers[variant])
        options = ["--development", "--revision", "b" * 40] if mode == "development" else []
        if explicit:
            options.extend(("--key", self.signers[variant]))
        try:
            result = json.loads(self.lab("local-pack", *options, bundle, notes,
                                         f"/assets/{variant}/{self.bridge['name']}").stdout)
        finally:
            private_key.unlink()
        self.assertEqual(result, {"path": bundle, "mode": mode})
        return bundle

    def local_status(self):
        result = json.loads(self.lab("local-status").stdout)
        self.assertTrue(result["supported"])
        return result

    def local_plan(self, bundle):
        plan = json.loads(self.lab("local-plan", bundle).stdout)
        self.assertTrue(plan["compatible"])
        self.assertEqual([(row["id"], row["from"], row["to"]) for row in plan["operations"]],
                         [(PILOT, BRIDGE, BRIDGE)])
        return plan

    def local_install(self, bundle, plan, *, status=0):
        return self.lab("local-install", bundle, plan["digest"], plan["planDigest"], status=status)

    def assert_local_pilot(self, plan):
        self.assertEqual(self.versions()[PILOT], BRIDGE)
        self.assertEqual((self.root / payload(PILOT)).read_text(), f"{PILOT} {BRIDGE} ({plan['mode']})\n")
        self.assertIn({"package": PILOT, "mode": plan["mode"], "build": plan["build"]},
                      self.local_status()["installedLocal"])
        self.assertFalse((self.root / "var/lib/pacman/db.lck").exists())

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

    def test_v1_bridge_installs_signed_migration_with_supervisor(self):
        self.pacman_install(self.v1_bridge)
        if SHELL in self.versions():
            self.lab("pacman", "-Rdd", "--dbonly", "--noconfirm", SHELL)
        self.publish_v1(V1_BRIDGE, self.v1_bridge)
        self.publish_v1(V1_MIGRATION, self.v1_migration, companion=self.v1_shell)
        release = self.check()
        self.assertEqual((release["state"], release["tag"], release["installed"]),
                         ("available", f"style-x-{V1_MIGRATION}", V1_BRIDGE))
        self.assertTrue(release["shellDaemonPending"])
        self.lab("install", release["tag"], release["digest"])
        self.assert_packages(installed=(self.v1_migration, self.v1_shell))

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

    def test_local_import_reinstalls_same_version_and_rolls_back_from_official_seed(self):
        self.trust_local("local")
        release = self.publish(self.bridge, version=BRIDGE)
        seed = "/target/baseline.czupdate"
        exported = json.loads(self.lab("local-export-official", f"/assets/{release.name}", seed).stdout)
        self.assertEqual(exported, {"path": seed, "mode": "official"})
        shutil.rmtree(release)
        (self.assets / "releases-1.json").unlink()
        for file in (self.root / "var/cache/pacman/pkg").iterdir():
            file.unlink()
        self.lab("local-seed", seed)
        (self.root / "baseline.czupdate").unlink()

        bundle = self.pack(explicit=False)
        plan = self.local_plan(bundle)
        self.assertEqual((plan["mode"], plan["arch"], plan["fingerprint"], plan["notes"]),
                         ("local", os.uname().machine, self.signers["local"], "Offline lab review notes"))
        self.local_install(bundle, plan)
        self.assert_local_pilot(plan)
        self.assertTrue((self.root / LOCAL_EXTRA).is_file())
        pacman = self.lab("pacman", "-U", "--noconfirm", "--", f"/assets/local/{self.bridge['name']}", status=1)
        self.assertRegex(pacman.stderr, r"(?i)signature|keyring|could not be looked up")
        (self.root / Path(bundle).name).unlink()

        rollback = self.local_status()["rollback"]
        self.assertTrue(any(row["id"] == PILOT for row in rollback["operations"]))
        self.lab("rollback", rollback["digest"])
        self.assert_packages(installed=(self.bridge,))
        self.assertFalse((self.root / LOCAL_EXTRA).exists())
        self.assertEqual(self.local_status()["installedLocal"], [])
        self.assertFalse((self.state / "accepted.asc").exists())

    def test_development_signer_is_separate_and_official_release_supersedes_build(self):
        current = self.publish(self.core)
        self.install(self.check())
        accepted = (current / "code-zero.asc").read_bytes()
        bundle = self.pack("development")  # Build-only machines need no enrolled key.
        self.trust_local("local")
        status = self.local_status()
        self.assertTrue(status["localTrusted"])
        self.assertFalse(status["developmentTrusted"])
        self.lab("local-plan", bundle, status=1)
        self.assert_packages(installed=(self.bridge, self.core))

        self.trust_local("development")
        plan = self.local_plan(bundle)
        self.assertEqual((plan["mode"], plan["fingerprint"]), ("development", self.signers["development"]))
        self.local_install(bundle, plan)
        self.assert_local_pilot(plan)
        self.assertEqual((self.state / "accepted.asc").read_bytes(), accepted)

        upgrade = self.publish(self.platform, version="2.33.87-16")
        self.install(self.check())
        self.assert_packages(installed=(self.platform, self.core))
        self.assertEqual(self.local_status()["installedLocal"], [])
        self.assertEqual((self.state / "accepted.asc").read_bytes(), (upgrade / "code-zero.asc").read_bytes())

    def test_rejects_untrusted_key_tampered_signature_and_changed_bundle(self):
        foreign = self.pack("foreign")
        self.trust_local("local")
        self.lab("local-plan", foreign, status=1)
        bundle = self.pack()
        reviewed = self.local_plan(bundle)
        tampered = "tampered.czupdate"
        sig = f"{self.bridge['name']}.sig"
        with (ZipFile(self.root / Path(bundle).name) as original,
              ZipFile(self.root / tampered, "w", allowZip64=False) as modified):
            for name in original.namelist():
                data = original.read(name)
                modified.writestr(name, data[:-1] + bytes([data[-1] ^ 1]) if name == sig else data)
        self.lab("local-plan", f"/target/{tampered}", status=1)
        changed = self.pack(notes="A different signed bundle", output="changed.czupdate")
        self.assertNotEqual(self.local_plan(changed)["digest"], reviewed["digest"])
        (self.root / Path(changed).name).replace(self.root / Path(bundle).name)
        self.local_install(bundle, reviewed, status=1)
        self.assert_packages(installed=(self.bridge,))
        self.assertEqual(self.local_status()["installedLocal"], [])

    def test_local_install_rejects_changed_installed_version(self):
        self.trust_local("local")
        bundle = self.pack()
        reviewed = self.local_plan(bundle)
        self.pacman_install(self.core, self.platform)
        self.local_install(bundle, reviewed, status=1)
        self.assert_packages(installed=(self.platform, self.core))
        self.assertEqual(self.local_status()["installedLocal"], [])

    def test_interrupted_local_install_recovers_without_imported_bundle(self):
        self.trust_local("local")
        bundle = self.pack()
        plan = self.local_plan(bundle)
        blocker = self.root / LOCAL_EXTRA
        blocker.write_text("Unmanaged file\n")
        failed = self.local_install(bundle, plan, status=1)
        self.assertIn(f"conflicting file /target/{LOCAL_EXTRA}", failed.stderr)
        self.assert_packages(installed=(self.bridge,))
        self.assertEqual(blocker.read_text(), "Unmanaged file\n")
        self.assertTrue(self.local_status()["recovery"])

        (self.root / Path(bundle).name).unlink()
        blocker.unlink()
        self.lab("recover")
        self.assert_local_pilot(plan)
        self.assertEqual(blocker.read_text(), "Local build only\n")
        self.assertFalse(self.local_status()["recovery"])
        self.assertFalse((self.state / "accepted.asc").exists())


if __name__ == "__main__":
    unittest.main()
