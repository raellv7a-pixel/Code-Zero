import copy
import fcntl
import hashlib
import json
import os
from pathlib import Path
import stat
import tempfile
import unittest
from unittest.mock import patch

import user_config as migrations


ABSENT = {"present": False}
WORKSPACE = "hypr/scripts/ryoku-workspace"
BINDS = "hypr/modules/binds.lua"
PILOT_PREFS = "ryoku/style-x/config.json"


def present(value):
    return {"present": True, "value": value}


def json_rule(rid="clock-format", *, path=migrations.SHELL, key=("general", "clock_format_24_h"),
              before=None, after=None, required=False):
    return {"id": rid, "title": "Adjust preference", "description": "Keep your own setting if it differs.",
            "required": required, "kind": "json", "path": path, "key": list(key),
            "before": present(False) if before is None else before,
            "after": present(True) if after is None else after}


def action(kind, *paths, required=False):
    return {"id": kind, "title": "Review desktop files", "description": "Read the local instructions.",
            "required": required, "kind": kind, "paths": list(paths)}


class UserConfigTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.tmp = Path(tmp.name)
        self.roots = {"config_home": self.tmp / "config", "state_home": self.tmp / "state", "base": self.tmp / "base"}
        self.config, self.state, self.base = self.roots.values()
        self.shell = self.config / migrations.SHELL

    @staticmethod
    def put(path, contents):
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(contents)
        return path

    def preview(self, *rules):
        return migrations.preview(list(rules), **self.roots)

    def apply(self, rules, plan, choices):
        with patch.object(migrations.os, "geteuid", return_value=1000):
            return migrations.apply(rules, plan["digest"], choices, **self.roots)

    def expect_row(self, plan, state, choices, index=0):
        row = plan["rows"][index]
        self.assertEqual((row["state"], row["choices"]), (state, choices))
        return row

    def test_strict_signed_schema_and_unsafe_payloads(self):
        good = json_rule()
        for invalid in (
            dict(good, id="../odd"), dict(good, description="\x1b[0m"), dict(good, required=1),
            dict(good, path="ryoku/../shell.json"), dict(good, key="general.clock_format_24_h"),
            dict(good, before={"present": False, "value": None}), dict(good, after={"present": 1, "value": True}),
            dict(good, before=present(float("nan"))), dict(good, after=present(1)),
            dict(good, after=present({"command": "sh"})), dict(good, shell="echo unexpected"),
            dict(good, key=["codeZeroUpdates", "notify"]), dict(good, key=["general"]),
            dict(good, path=PILOT_PREFS, key=["iris", "bar", "notch"]),
            dict(good, path=migrations.DESKTOP, key=["desktop", "keybinds", "launch", "command"]),
            dict(good, path=migrations.DESKTOP, key=["desktop", "autostart"]),
            action("materialize", "hypr/user.lua"), action("materialize", "quickshell/a.qml"),
            action("manual", "../outside"), action("manual", "/etc/passwd"),
            action("manual", "hypr//user.lua"), action("manual", "hypr/user.lua", "hypr/user.lua"),
        ):
            with self.subTest(invalid=invalid), self.assertRaises(ValueError):
                migrations.validate([invalid])
        with self.assertRaisesRegex(ValueError, "duplicate"):
            migrations.validate([good, good])
        with self.assertRaisesRegex(ValueError, "overlapping"):
            migrations.validate([good, dict(good, id="other-rule")])
        with self.assertRaises(ValueError):
            migrations.validate({"rules": [good]})
        migrations.validate([good, action("manual", "hypr/user.lua"), action("materialize", WORKSPACE, BINDS)])

    def test_json_apply_exact_backup_and_idempotence(self):
        original = b'{"general":{"clock_format_24_h":false}, "unrelated": [null, {"custom": "yes"}]}\n'
        self.put(self.shell, original).chmod(0o640)
        rule = json_rule(required=True)
        plan = self.preview(rule)
        self.assertRegex(plan["digest"], r"^[a-f0-9]{64}$")
        row = self.expect_row(plan, "ready", ["apply"])
        self.assertIn("false → true", row["detail"])
        self.assertTrue(row["required"])
        self.assertEqual(self.preview(rule), plan)
        self.assertEqual(self.shell.read_bytes(), original)
        self.assertFalse(self.state.exists())
        with self.assertRaisesRegex(ValueError, "explicit choice"):
            self.apply([rule], plan, {})
        result = self.apply([rule], plan, {rule["id"]: "apply"})
        self.assertEqual((result["applied"], result["skipped"]), ([rule["id"]], []))
        self.assertEqual(len(result["backups"]), 1)
        backup = Path(result["backups"][0])
        self.assertTrue(backup.is_relative_to(self.state / "code-zero/config-backups"))
        self.assertEqual(backup.read_bytes(), original)
        self.assertEqual(stat.S_IMODE(backup.stat().st_mode), 0o600)
        self.assertEqual(stat.S_IMODE(self.shell.stat().st_mode), 0o640)
        self.assertEqual(json.loads(self.shell.read_bytes()),
                         {"general": {"clock_format_24_h": True}, "unrelated": [None, {"custom": "yes"}]})
        refreshed = self.preview(rule)
        self.expect_row(refreshed, "applied", [])
        self.assertEqual(self.apply([rule], refreshed, {}), {"applied": [], "skipped": [rule["id"]], "backups": []})
        with self.assertRaisesRegex(ValueError, "preview changed"):
            self.apply([rule], plan, {rule["id"]: "apply"})

    def test_disjoint_add_and_remove_are_grouped_and_presence_is_exact(self):
        original = b'{"general":{"clock_format_24_h":null},"theme":{}}\n'
        self.put(self.shell, original)
        remove = json_rule("remove", before=present(None), after=ABSENT, required=True)
        add = json_rule("add", key=("theme", "motion", "reduce"), before=ABSENT, after=present(True), required=True)
        plan = self.preview(remove, add)
        self.expect_row(plan, "ready", ["apply"])
        self.expect_row(plan, "ready", ["apply"], index=1)
        with self.assertRaisesRegex(ValueError, "explicit choice"):
            self.apply([remove, add], plan, {"remove": "apply"})
        self.assertEqual(self.shell.read_bytes(), original)
        result = self.apply([remove, add], plan, {"remove": "apply", "add": "apply"})
        self.assertEqual(result["applied"], ["remove", "add"])
        self.assertEqual(len(result["backups"]), 1)
        self.assertEqual(json.loads(self.shell.read_bytes()), {"general": {}, "theme": {"motion": {"reduce": True}}})

    def test_required_conflict_rejects_all_config_writes(self):
        original = b'{"general":{"clock_format_24_h":0}}\n'
        self.put(self.shell, original)
        optional = json_rule("optional", key=("notifications", "show_images"), before=ABSENT)
        required = json_rule(required=True)
        plan = self.preview(optional, required)
        self.expect_row(plan, "ready", ["apply", "keep"])
        self.expect_row(plan, "conflict", [], index=1)
        with self.assertRaisesRegex(ValueError, "required config migration conflicts"):
            self.apply([optional, required], plan, {"optional": "apply"})
        self.assertFalse(self.state.exists())
        self.assertEqual(self.shell.read_bytes(), original)

    def test_missing_and_malformed_stores_are_not_rewritten(self):
        rule = json_rule(before=ABSENT)
        self.expect_row(self.preview(rule), "conflict", ["keep"])
        for malformed in (b'{"general":', b'[]', b'{"general":[]}', b'{"general":false}',
                          b'{"general":{},"general":{}}', b'{"temp":1.23456789123456789123456789}',
                          b'{"temp":NaN}'):
            with self.subTest(data=malformed):
                self.put(self.shell, malformed)
                plan = self.preview(rule)
                self.expect_row(plan, "conflict", ["keep"])
                with self.assertRaisesRegex(ValueError, "invalid config migration choice"):
                    self.apply([rule], plan, {rule["id"]: "apply"})
                self.assertEqual(self.shell.read_bytes(), malformed)
        self.assertFalse(self.state.exists())

    def test_drift_in_unrelated_fields_and_stale_choices_fail_closed(self):
        self.put(self.shell, b'{"general":{"clock_format_24_h":false}}')
        rule = json_rule()
        old = self.preview(rule)
        updated = b'{"general":{"clock_format_24_h":false},"unrelated":1}'
        self.put(self.shell, updated)
        new = self.preview(rule)
        self.assertEqual(new["rows"], old["rows"])
        self.assertNotEqual(new["digest"], old["digest"])
        with self.assertRaisesRegex(ValueError, "preview changed"):
            self.apply([rule], old, {rule["id"]: "apply"})
        with self.assertRaisesRegex(ValueError, "keyed by migration ID"):
            self.apply([rule], new, {"another-id": "apply"})
        self.assertEqual(self.shell.read_bytes(), updated)
        self.assertFalse(self.state.exists())

    def test_symlink_files_and_ancestors_are_conflicts(self):
        raw = b'{"general":{"clock_format_24_h":false}}'
        target = self.put(self.tmp / "outside/shell.json", raw)
        self.shell.parent.mkdir(parents=True)
        self.shell.symlink_to(target)
        rule = json_rule()
        self.expect_row(self.preview(rule), "conflict", ["keep"])
        self.shell.unlink()
        self.shell.parent.rmdir()
        self.shell.parent.symlink_to(target.parent, target_is_directory=True)
        plan = self.preview(rule)
        self.expect_row(plan, "conflict", ["keep"])
        with self.assertRaisesRegex(ValueError, "invalid config migration choice"):
            self.apply([rule], plan, {rule["id"]: "apply"})
        self.assertEqual(target.read_bytes(), raw)

    def test_hardlinked_store_is_not_overwritten(self):
        raw = b'{"general":{"clock_format_24_h":false}}'
        target = self.put(self.tmp / "outside/shell.json", raw)
        self.shell.parent.mkdir(parents=True)
        os.link(target, self.shell)
        row = self.expect_row(self.preview(json_rule()), "conflict", ["keep"])
        self.assertIn("regular", row["detail"])
        self.assertEqual(target.read_bytes(), raw)

    def test_backup_symlink_blocks_writes(self):
        original = b'{"general":{"clock_format_24_h":false}}'
        self.put(self.shell, original)
        outside = self.tmp / "outside"
        outside.mkdir()
        directory = self.state / "code-zero"
        directory.mkdir(parents=True)
        (directory / "config-backups").symlink_to(outside, target_is_directory=True)
        rule = json_rule()
        with self.assertRaisesRegex(ValueError, "could not write"):
            self.apply([rule], self.preview(rule), {rule["id"]: "apply"})
        self.assertEqual(self.shell.read_bytes(), original)
        self.assertEqual(list(outside.iterdir()), [])

    def test_root_rejected_before_config_or_state_write(self):
        rule = json_rule()
        original = b'{"general":{"clock_format_24_h":false}}'
        self.put(self.shell, original)
        with patch.object(migrations.os, "geteuid", return_value=0), self.assertRaisesRegex(ValueError, "never as root"):
            migrations.apply([rule], self.preview(rule)["digest"], {rule["id"]: "apply"}, **self.roots)
        self.assertFalse(self.state.exists())
        self.assertEqual(self.shell.read_bytes(), original)

    def test_manual_and_keep_decisions_survive_refresh_but_not_changed_rules(self):
        original = b'{"general":{"clock_format_24_h":false}}'
        self.put(self.shell, original)
        user_lua = self.put(self.config / "hypr/user.lua", b"custom_user_lua()")
        optional = json_rule()
        manual = action("manual", "hypr/user.lua", required=True)
        plan = self.preview(optional, manual)
        self.expect_row(plan, "ready", ["apply", "keep"])
        self.expect_row(plan, "manual", ["acknowledge"], index=1)
        with self.assertRaisesRegex(ValueError, "explicit choice"):
            self.apply([optional, manual], plan, {optional["id"]: "keep"})
        self.assertFalse(self.state.exists())
        self.assertEqual(self.apply([optional, manual], plan, {optional["id"]: "keep", "manual": "acknowledge"}),
                         {"applied": [], "skipped": [optional["id"], "manual"], "backups": []})
        reviewed = self.preview(optional, manual)
        self.expect_row(reviewed, "kept", [])
        self.expect_row(reviewed, "acknowledged", [], index=1)
        changed = copy.deepcopy(optional)
        changed["description"] = "Review this new migration before choosing."
        self.expect_row(self.preview(changed), "ready", ["apply", "keep"])
        self.assertEqual(user_lua.read_bytes(), b"custom_user_lua()")
        self.assertEqual(self.shell.read_bytes(), original)

    def test_materialize_uses_ownership_evidence_without_invoking_global_write(self):
        rule = action("materialize", WORKSPACE, BINDS)
        shipped_workspace = self.put(self.base / WORKSPACE, b"upstream workspace")
        self.put(self.base / BINDS, b"upstream binds")
        old_workspace = b"previous workspace"
        live_workspace = self.put(self.config / WORKSPACE, old_workspace)
        self.put(self.config / BINDS, b"upstream binds")
        self.expect_row(self.preview(rule), "conflict", ["keep"])
        ledger = self.state / migrations.MATERIALIZED
        self.put(ledger, f"{WORKSPACE}\t{hashlib.sha256(old_workspace).hexdigest()}\n".encode())
        plan = self.preview(rule)
        row = self.expect_row(plan, "manual", ["acknowledge"])
        self.assertIn("config-tree copy", row["detail"])
        self.assertIn("refreshes the whole tree", row["detail"])
        self.assertEqual(self.apply([rule], plan, {"materialize": "acknowledge"}),
                         {"applied": [], "skipped": ["materialize"], "backups": []})
        self.assertEqual(live_workspace.read_bytes(), old_workspace)
        self.expect_row(self.preview(rule), "acknowledged", [])
        overlay = self.put(self.config / "ryoku/user_edits" / WORKSPACE, b"user override")
        self.expect_row(self.preview(rule), "conflict", ["keep"])
        self.assertEqual(overlay.read_bytes(), b"user override")
        overlay.unlink()
        self.put(live_workspace, shipped_workspace.read_bytes())
        self.expect_row(self.preview(rule), "applied", [])

    def test_required_materialization_cannot_be_acknowledged_or_skipped(self):
        rule = action("materialize", WORKSPACE, required=True)
        shipped = self.put(self.base / WORKSPACE, b"shipped workspace")
        plan = self.preview(rule)
        self.expect_row(plan, "manual", [])
        for choices in ({}, {"materialize": "acknowledge"}):
            with self.assertRaisesRegex(ValueError, "needs materialization"):
                self.apply([rule], plan, choices)
        self.assertFalse((self.config / WORKSPACE).exists())
        self.put(self.config / WORKSPACE, shipped.read_bytes())
        self.expect_row(self.preview(rule), "applied", [])

    def test_materialize_shipped_and_live_drift_invalidates_preview(self):
        rule = action("materialize", BINDS)
        shipped = self.put(self.base / BINDS, b"upstream binds")
        plan = self.preview(rule)
        self.expect_row(plan, "manual", ["acknowledge"])
        self.put(shipped, b"updated shipped binds")
        with self.assertRaisesRegex(ValueError, "preview changed"):
            self.apply([rule], plan, {"materialize": "acknowledge"})
        self.put(self.config / BINDS, b"custom binds")
        self.expect_row(self.preview(rule), "conflict", ["keep"])

    def test_unshipped_path_in_managed_tree_is_a_conflict(self):
        rule = action("materialize", "hypr/modules/local.lua")
        row = self.expect_row(self.preview(rule), "conflict", ["keep"])
        self.assertIn("not shipped", row["detail"])

    def test_detects_late_drift_without_overwriting_it(self):
        original = b'{"general":{"clock_format_24_h":false}}'
        drift = b'{"general":{"clock_format_24_h":false},"unrelated":"new"}'
        self.put(self.shell, original)
        rule = json_rule()
        plan = self.preview(rule)
        publish = migrations._publish

        def publish_after_edit(path, *args, **kwargs):
            if path == self.shell:
                self.put(path, drift)
            return publish(path, *args, **kwargs)

        with patch.object(migrations, "_publish", side_effect=publish_after_edit):
            with self.assertRaisesRegex(ValueError, "config changed since review"):
                self.apply([rule], plan, {rule["id"]: "apply"})
        self.assertEqual(self.shell.read_bytes(), drift)
        backups = list((self.state / "code-zero/config-backups").glob("*/ryoku/shell.json"))
        self.assertEqual([backup.read_bytes() for backup in backups], [original])

    def test_existing_preference_writer_lock_blocks_migration(self):
        desktop = self.config / migrations.DESKTOP
        gaps = json_rule("gaps", path=migrations.DESKTOP, key=("desktop", "appearance", "gapsIn"),
                         before=present(8), after=present(12))
        for path, key, rule, original, expected in (
            (desktop, "ryoku/.desktop.lock", gaps,
             {"desktop": {"appearance": {"gapsIn": 8}}}, {"desktop": {"appearance": {"gapsIn": 12}}}),
            (self.shell, "ryoku/shell.json.lock", json_rule(),
             {"general": {"clock_format_24_h": False}}, {"general": {"clock_format_24_h": True}}),
        ):
            with self.subTest(path=path):
                self.put(path, json.dumps(original).encode())
                plan = self.preview(rule)
                with (self.config / key).open("ab") as writer:
                    fcntl.flock(writer.fileno(), fcntl.LOCK_EX)
                    with self.assertRaisesRegex(ValueError, "preferences are being saved"):
                        self.apply([rule], plan, {rule["id"]: "apply"})
                    self.assertEqual(json.loads(path.read_bytes()), original)
                self.apply([rule], plan, {rule["id"]: "apply"})
                self.assertEqual(json.loads(path.read_bytes()), expected)


if __name__ == "__main__":
    unittest.main()
