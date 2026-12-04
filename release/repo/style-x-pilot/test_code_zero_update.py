import copy
from contextlib import redirect_stdout
import importlib.machinery
import importlib.util
import io
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch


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

    def migration_manifest(self, tag):
        version = tag.removeprefix("style-x-")
        manifest = copy.deepcopy(self.manifest)
        manifest.update(version=version, tag=tag)
        manifest["assets"]["x86_64"]["name"] = f"{update.PACKAGE}-{version}-x86_64.pkg.tar.zst"
        if tag == update.BRIDGE_TAG:
            manifest["next"] = update.MIGRATION_TAG
        else:
            shell_version = update.MIGRATION_SHELL
            manifest["companion"] = {"x86_64": {
                "name": f"{update.SHELL}-{shell_version.removeprefix('1:')}-x86_64.pkg.tar.zst",
                "version": shell_version, "sha256": "d" * 64, "size": 2048}}
        return manifest

    def run_check(self, installed, bridge=None, migration=None, *, pages=(), manifests=None, arch="x86_64"):
        latest_url = f"{update.ORIGIN}/latest/download/code-zero.asc"
        migration_url = f"{update.ORIGIN}/download/{update.MIGRATION_TAG}/code-zero.asc"
        routes = {latest_url: bridge.read_bytes()} if bridge is not None else {}
        if migration is not None:
            routes[migration_url] = migration.read_bytes()
        for page, rows in enumerate(pages, 1):
            routes[f"{update.RELEASES_API}?per_page={update.RELEASES_PER_PAGE}&page={page}"] = json.dumps(rows).encode()
        for tag, signed in (manifests or {}).items():
            routes[f"{update.ORIGIN}/download/{tag}/code-zero.asc"] = signed.read_bytes()

        def fetch(url, path, _limit):
            if url not in routes:
                raise update.UpdateError("release not found")
            path.write_bytes(routes[url])

        stdout = io.StringIO()
        directory = Path(tempfile.mkdtemp(dir=self.temp))
        with patch.object(update, "fetch", side_effect=fetch) as request, \
                patch.object(update, "installed_versions", return_value=installed), \
                patch.object(update.os, "uname", return_value=type("Platform", (), {"machine": arch})()), \
                redirect_stdout(stdout):
            update.check(directory)
        return json.loads(stdout.getvalue()), [call.args[0] for call in request.call_args_list]

    def sign(self, manifest, directory=None):
        directory = directory or self.temp
        body = directory / "unsigned.json"
        body.write_text(json.dumps(manifest, ensure_ascii=False) + "\n", encoding="utf-8")
        signed = directory / "code-zero.asc"
        subprocess.run([*self.gpg, "--output", str(signed), "--clearsign", str(body)], check=True)
        return signed

    def published_row(self, manifest, signed):
        assets = [{"name": "code-zero.asc", "state": "uploaded", "size": signed.stat().st_size,
                   "digest": f"sha256:{update.sha256(signed)}"}]
        packages = list(manifest["assets"].values()) + list(manifest.get("companion", {}).values())
        for field in ("apps", "components"):
            for packages_by_name in manifest.get(field, {}).values():
                packages.extend(packages_by_name.values())
        for asset in packages:
            assets.extend([{"name": asset["name"], "state": "uploaded", "size": asset["size"],
                            "digest": f'sha256:{asset["sha256"]}'},
                           {"name": f'{asset["name"]}.sig', "state": "uploaded", "size": 119}])
        return {"tag_name": manifest["tag"], "draft": False, "prerelease": True, "assets": assets}

    def live_fixture(self, version):
        manifest = self.migration_manifest(f"style-x-{version}")
        signed = self.sign(manifest, Path(tempfile.mkdtemp(dir=self.temp)))
        return self.published_row(manifest, signed), signed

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

    def test_signed_shell_companion_is_selected_with_the_pilot_upgrade(self):
        shell = {"name": "ryoku-shell-1.1.1-6-x86_64.pkg.tar.zst",
                 "version": "1:1.1.1-6", "sha256": "d" * 64, "size": 2048}
        self.manifest["companion"] = {"x86_64": shell}
        release = update.read_release(self.temp, self.sign(self.manifest))
        current = release["version"]
        older = current.rsplit("-", 1)[0] + "-1"
        self.assertIn(update.SHELL, update.pending_packages(
            release, "x86_64", {update.PACKAGE: older, update.SHELL: "1:1.1.1-5"}))
        self.assertNotIn(update.SHELL, update.pending_packages(
            release, "x86_64", {update.PACKAGE: older, update.SHELL: "1:1.1.1-7"}))
        self.assertEqual(update.pending_packages(
            release, "x86_64", {update.PACKAGE: current, update.SHELL: "1:1.1.1-5"}), {})

    def test_signed_shell_companion_cannot_select_another_package(self):
        self.manifest["companion"] = {"x86_64": {
            "name": "ryoku-hub-1.1.1-6-x86_64.pkg.tar.zst",
            "version": "1:1.1.1-6", "sha256": "d" * 64, "size": 2048}}
        with self.assertRaisesRegex(update.UpdateError, "Pacote do supervisor"):
            update.read_release(self.temp, self.sign(self.manifest))

    def test_old_installation_only_sees_the_compatible_latest_bridge(self):
        bridge = self.sign(self.migration_manifest(update.BRIDGE_TAG))
        result, requests = self.run_check({update.PACKAGE: "2.33.87-11"}, bridge)
        self.assertEqual(requests, [f"{update.ORIGIN}/latest/download/code-zero.asc"])
        self.assertEqual(result["state"], "available")
        self.assertEqual(result["tag"], update.BRIDGE_TAG)
        self.assertEqual(result["digest"], update.sha256(bridge))
        self.assertFalse(result["shellDaemonPending"])

    def test_bridge_sees_pinned_migration_and_binds_digest_with_apps_and_supervisor(self):
        bridge = self.sign(self.migration_manifest(update.BRIDGE_TAG))
        final = self.migration_manifest(update.MIGRATION_TAG)
        final["apps"] = {"x86_64": self.apps}
        migration = self.sign(final, Path(tempfile.mkdtemp(dir=self.temp)))
        installed = {update.PACKAGE: update.BRIDGE_VERSION, update.SHELL: "1:1.1.1.r6235.g3f4f6ee.czlab-5",
                     "ryoku-rashin": "1:1.1.1-1"}
        result, requests = self.run_check(installed, bridge, migration)
        self.assertEqual(requests, [f"{update.ORIGIN}/latest/download/code-zero.asc",
                                    f"{update.ORIGIN}/download/{update.MIGRATION_TAG}/code-zero.asc"])
        self.assertEqual(result["state"], "available")
        self.assertEqual(result["tag"], update.MIGRATION_TAG)
        self.assertEqual(result["digest"], update.sha256(migration))
        self.assertTrue(result["pilotPending"])
        self.assertTrue(result["shellDaemonPending"])
        self.assertEqual(result["apps"], ["X IA"])
        installed.update({update.PACKAGE: final["version"], update.SHELL: update.MIGRATION_SHELL,
                          "ryoku-rashin": self.apps["ryoku-rashin"]["version"]})
        result, requests = self.run_check(installed, pages=[[self.published_row(final, migration)]],
                                          manifests={update.MIGRATION_TAG: migration})
        self.assertEqual(requests, [f"{update.RELEASES_API}?per_page={update.RELEASES_PER_PAGE}&page=1",
                                    f"{update.ORIGIN}/download/{update.MIGRATION_TAG}/code-zero.asc"])
        self.assertEqual(result["state"], "current")
        self.assertEqual(result["tag"], update.MIGRATION_TAG)

    def test_migration_unavailable_or_wrong_tag_is_not_reported_as_current(self):
        bridge = self.sign(self.migration_manifest(update.BRIDGE_TAG))
        installed = {update.PACKAGE: update.BRIDGE_VERSION}
        with self.assertRaisesRegex(update.UpdateError, update.MIGRATION_TAG):
            self.run_check(installed, bridge)
        wrong = self.sign(self.manifest, Path(tempfile.mkdtemp(dir=self.temp)))
        with self.assertRaisesRegex(update.UpdateError, "não corresponde à tag"):
            self.run_check(installed, bridge, wrong)
        with self.assertRaisesRegex(update.UpdateError, "não está em /latest"):
            self.run_check(installed, wrong)
        migration = self.sign(self.migration_manifest(update.MIGRATION_TAG), Path(tempfile.mkdtemp(dir=self.temp)))
        with self.assertRaisesRegex(update.UpdateError, "canal Style-X legado"):
            self.run_check({update.PACKAGE: "2.33.87-11"}, migration)

    def test_live_channel_picks_highest_numeric_version_across_pages_not_latest(self):
        winner, signed = self.live_fixture("2.33.88-10")
        older = {"tag_name": "style-x-2.33.88-9", "draft": False, "prerelease": True}
        draft = {"tag_name": "style-x-2.33.89-1", "draft": True, "prerelease": True}
        unrelated = {"tag_name": "v9.0.0", "draft": False, "prerelease": False}
        installed = {update.PACKAGE: update.MIGRATION_VERSION, update.SHELL: update.MIGRATION_SHELL}
        with patch.object(update, "RELEASES_PER_PAGE", 2):
            result, requests = self.run_check(installed, pages=[[older, draft], [winner, unrelated], []],
                                              manifests={winner["tag_name"]: signed})
        self.assertEqual(result["tag"], winner["tag_name"])
        self.assertEqual(result["state"], "available")
        self.assertEqual(result["digest"], update.sha256(signed))
        self.assertFalse(result["shellDaemonPending"])
        self.assertEqual(requests, [f"{update.RELEASES_API}?per_page=2&page={n}" for n in (1, 2, 3)]
                         + [f'{update.ORIGIN}/download/{winner["tag_name"]}/code-zero.asc'])

    def test_live_channel_never_reports_older_or_empty_list_as_current(self):
        installed = {update.PACKAGE: "2.33.87-14"}
        old = {"tag_name": update.MIGRATION_TAG, "draft": False, "prerelease": True}
        for rows in ([], [old]):
            with self.subTest(rows=rows), self.assertRaisesRegex(update.UpdateError, "2.33.87-14 ou superior"):
                self.run_check(installed, pages=[rows])
        with self.assertRaisesRegex(update.UpdateError, "release not found"):
            self.run_check(installed)
        with self.assertRaisesRegex(update.UpdateError, "Lista de releases"):
            self.run_check(installed, pages=[{"message": "API rate limit exceeded"}])

    def test_live_channel_rejects_truncation_and_version_alias(self):
        row = {"tag_name": "style-x-2.33.87-013", "draft": False, "prerelease": True}
        installed = {update.PACKAGE: update.MIGRATION_VERSION}
        with patch.object(update, "RELEASES_PER_PAGE", 1), patch.object(update, "MAX_RELEASE_PAGES", 1):
            with self.assertRaisesRegex(update.UpdateError, "limite de consulta"):
                self.run_check(installed, pages=[[row]])
        with self.assertRaisesRegex(update.UpdateError, "Versões Style-X equivalentes"):
            self.run_check(installed, pages=[[row]])

    def test_live_channel_rejects_unavailable_tampered_or_wrong_highest_manifest(self):
        migration, migration_signed = self.live_fixture(update.MIGRATION_VERSION)
        next_release, signed = self.live_fixture("2.33.87-14")
        installed = {update.PACKAGE: update.MIGRATION_VERSION}
        pages = [[migration, next_release]]
        manifests = {migration["tag_name"]: migration_signed}
        with self.assertRaisesRegex(update.UpdateError, next_release["tag_name"]):
            self.run_check(installed, pages=pages, manifests=manifests)
        manifests[next_release["tag_name"]] = migration_signed
        with self.assertRaisesRegex(update.UpdateError, "não corresponde à tag"):
            self.run_check(installed, pages=pages, manifests=manifests)
        signed.write_bytes(signed.read_bytes().replace(b"temperatura", b"Temperatura"))
        manifests[next_release["tag_name"]] = signed
        with self.assertRaises(update.UpdateError):
            self.run_check(installed, pages=pages, manifests=manifests)

    def test_live_channel_requires_all_declared_artifacts_even_for_current(self):
        manifest = self.migration_manifest("style-x-2.33.87-14")
        manifest["apps"] = {"x86_64": self.apps}
        signed = self.sign(manifest)
        row = self.published_row(manifest, signed)
        installed = {update.PACKAGE: manifest["version"], update.SHELL: update.MIGRATION_SHELL}
        manifests = {manifest["tag"]: signed}
        for field, value in (("name", "missing"), ("state", "new"), ("size", 0), ("digest", "sha256:" + "c" * 64)):
            with self.subTest(field=field):
                incomplete = copy.deepcopy(row)
                incomplete["assets"][-2][field] = value
                with self.assertRaisesRegex(update.UpdateError, "Arquivo ausente, incompleto ou divergente"):
                    self.run_check(installed, pages=[[incomplete]], manifests=manifests)
        with self.assertRaisesRegex(update.UpdateError, r"\.sig"):
            self.run_check(installed, pages=[[dict(row, assets=row["assets"][:-1])]], manifests=manifests)
        with self.assertRaisesRegex(update.UpdateError, "pré-release"):
            self.run_check(installed, pages=[[dict(row, prerelease=False)]], manifests=manifests)

    def test_live_channel_reports_unsupported_for_the_verified_release(self):
        row, signed = self.live_fixture("2.33.87-14")
        installed = {update.PACKAGE: update.MIGRATION_VERSION}
        result, _ = self.run_check(installed, pages=[[row]], manifests={row["tag_name"]: signed}, arch="aarch64")
        self.assertEqual(result["state"], "unsupported")
        self.assertEqual(result["tag"], row["tag_name"])

    def test_live_channel_keeps_the_migration_gate_for_exact_install(self):
        manifest = self.migration_manifest("style-x-2.33.87-14")
        signed = self.sign(manifest)
        with self.assertRaisesRegex(update.UpdateError, "Instale primeiro a migração"):
            update.pending_packages(update.read_release(self.temp, signed), "x86_64",
                                    {update.PACKAGE: update.BRIDGE_VERSION})

        directory = Path(tempfile.mkdtemp(dir=self.temp))

        def fetch(_url, dest, _limit):
            dest.write_bytes(signed.read_bytes())

        with patch.object(update, "fetch", side_effect=fetch) as request:
            with self.assertRaisesRegex(update.UpdateError, "mudou após a consulta"):
                update.install(directory, manifest["tag"], "0" * 64)
        request.assert_called_once_with(f'{update.ORIGIN}/download/{manifest["tag"]}/code-zero.asc',
                                        directory / f'{manifest["tag"]}.asc', update.MAX_MANIFEST)

    def test_future_manifest_requires_a_compatible_companion(self):
        manifest = self.migration_manifest("style-x-2.33.87-14")
        del manifest["companion"]
        with self.assertRaisesRegex(update.UpdateError, "supervisor compatível"):
            update.read_release(self.temp, self.sign(manifest))

    def test_bridge_refuses_a_different_signed_next_tag(self):
        manifest = self.migration_manifest(update.BRIDGE_TAG)
        manifest["next"] = self.manifest["tag"]
        with self.assertRaisesRegex(update.UpdateError, "Manifesto da ponte"):
            update.read_release(self.temp, self.sign(manifest))

    def test_migration_requires_the_exact_supervisor_and_a_completed_bridge(self):
        manifest = self.migration_manifest(update.MIGRATION_TAG)
        signed = self.sign(manifest)
        release = update.read_release(self.temp, signed)
        with self.assertRaisesRegex(update.UpdateError, "Instale primeiro a ponte"):
            update.pending_packages(release, "x86_64", {update.PACKAGE: "2.33.87-11"})
        for companion in (None, dict(manifest["companion"]["x86_64"],
                                     name="ryoku-shell-1.1.1-5-x86_64.pkg.tar.zst", version="1:1.1.1-5")):
            with self.subTest(companion=companion):
                variant = copy.deepcopy(manifest)
                variant["companion"] = {"x86_64": companion} if companion else {}
                path = Path(tempfile.mkdtemp(dir=self.temp))
                with self.assertRaisesRegex(update.UpdateError, "pacote correspondente"):
                    update.read_release(path, self.sign(variant, path))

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

    def test_personal_state_failure_does_not_hide_signed_package_plan_or_recovery(self):
        platform, _ = update.platform()
        plan = {
            "packages": [{"package": update.PACKAGE, "name": f"{update.PACKAGE}-2.33.87-15-x86_64.pkg.tar.zst",
                          "version": "2.33.87-15", "size": 500, "sha256": "0" * 64, "role": "owned",
                          "mode": "required", "description": "New pilot"}],
            "remove": [],
            "configuration": [{"id": "workspace", "kind": "materialize", "required": True,
                               "title": "Review workspace script", "description": "Keep your overrides.",
                               "paths": ["hypr/scripts/ryoku-workspace"]}],
        }
        manifest = {"schema": 2, "tag": "code-zero-1.0.0-1", "version": "1.0.0-1", "revision": "a" * 40,
                    "notes": "New pilot", "plans": {"x86_64": plan}}
        signed = self.sign(manifest)
        system = self.temp / "system"
        system.mkdir()
        state = self.temp / "personal-state"
        config, base = self.temp / "config", self.temp / "base"
        for root in (config, base):
            workspace = root / "hypr/scripts/ryoku-workspace"
            workspace.parent.mkdir(parents=True)
            workspace.write_bytes(b"current shipped script")
        asset = plan["packages"][0]
        assets = [{"name": signed.name, "state": "uploaded", "size": signed.stat().st_size},
                  {"name": asset["name"], "state": "uploaded", "size": asset["size"]},
                  {"name": asset["name"] + ".sig", "state": "uploaded", "size": 119}]
        tag = manifest["tag"]
        entry = {"tag_name": tag, "draft": False, "prerelease": True, "assets": assets}
        installed = {update.PACKAGE: "2.33.87-14"}
        original_run = update.run

        def run(*args):
            if args == ("/usr/bin/pacman", "-Q"):
                return f"{update.PACKAGE} 2.33.87-14\n".encode()
            return original_run(*args)

        environment = {"XDG_STATE_HOME": str(state), "XDG_CONFIG_HOME": str(config), "RYOKU_CONFIG_BASE": str(base)}
        with patch.object(platform, "STATE", system), patch.dict(os.environ, environment), \
                patch.object(update, "run", side_effect=run):
            waiting, _ = self.run_check(installed, pages=([entry],), manifests={tag: signed})
            self.assertEqual(waiting["configuration"][0]["state"], "waiting")
            self.assertTrue(waiting["configurationPending"])
            self.assertFalse(waiting["configurationAvailable"])
            state.symlink_to(system, target_is_directory=True)
            available, _ = self.run_check(installed, pages=([entry],), manifests={tag: signed})
            self.assertEqual(available["state"], "available")
            self.assertEqual([row["name"] for row in available["operations"]], [update.PACKAGE])
            self.assertEqual(available["planDigest"], waiting["planDigest"])
            self.assertTrue(available["configurationPending"])
            self.assertFalse(available["configurationAvailable"])
            self.assertIn("cannot inspect config migration state", available["configurationError"])
            (system / "staged.asc").write_bytes(signed.read_bytes())
            (system / "journal.json").write_text(json.dumps(
                {"phase": "interrupted", "add": {update.PACKAGE: {"asset": asset, "from": "2.33.87-14"}}}))
            recovering, requests = self.run_check(installed)
            self.assertEqual(recovering["state"], "recovery")
            self.assertTrue(recovering["pilotPending"])
            self.assertEqual(requests, [])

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
