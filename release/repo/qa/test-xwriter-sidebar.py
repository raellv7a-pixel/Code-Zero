#!/usr/bin/env python3
"""Exercise the pinned sidebar owners and Writer IPC, using a private runtime."""
from datetime import datetime, timedelta, timezone
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time
import unittest

ROOT = Path(__file__).resolve().parents[3]
PORT = ROOT / "ryoku/shell/quickshell/inir/port"
PIN = "8b5f92a763f02a39f9081675cca7abef5f6832f8"
UPSTREAM = Path(os.environ.get("XWRITER_INIR_CHECKOUT", ROOT.parent / "iNiR"))


class WriterSidebar(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory(prefix="xwriter-sidebar-")
        self.addCleanup(tmp.cleanup)
        self.home = Path(tmp.name)
        self.config = self.home / "config"
        self.state = self.home / "state"
        self.runtime = self.home / "runtime"
        bin_dir = self.home / "bin"
        for path in (self.state, self.runtime, bin_dir, self.config / "services",
                     self.config / "modules/common", self.config / "ryokuPort"):
            path.mkdir(mode=0o700, parents=True)
        self.log = self.home / "shell.log"
        self.argv = self.home / "actions.jsonl"
        self.document = "14f39630-d63f-42d7-9ed8-a86ddf90e104"
        self.env = os.environ | {
            "QT_QPA_PLATFORM": "offscreen", "XDG_RUNTIME_DIR": str(self.runtime), "HOME": str(self.home),
            "XDG_CONFIG_HOME": str(self.home / "xdg-config"), "XDG_STATE_HOME": str(self.home / "xdg-state"),
            "TZ": "UTC",
            "XDG_DATA_HOME": str(self.home / "xdg-data"), "XWRITER_TEST_STATE": str(self.state),
            "XWRITER_TEST_ACTIONS": str(self.argv), "PATH": str(bin_dir) + ":" + os.environ["PATH"],
        }
        for name in ("WAYLAND_DISPLAY", "DISPLAY", "QS_CONFIG_PATH", "QS_CONFIG_NAME", "DBUS_SESSION_BUS_ADDRESS"):
            self.env.pop(name, None)
        (self.config / "shell.qml").write_text('''import Quickshell
import Quickshell.Io
import qs.services
import "ryokuPort"
ShellRoot {
    IrisWriterIpc {}
    IpcHandler {
        target: "fixtureClock"
        function tick(timestamp: string): void { Events.checkDueEvents(Number(timestamp)) }
        function reschedule(id: int, dateTime: string): bool { return Events.updateEvent(id, {dateTime}) }
    }
}
''')
        for name in ("Notepad", "Todo", "Events"):
            (self.config / f"services/{name}.qml").write_bytes(subprocess.check_output(
                ["git", "-C", UPSTREAM, "show", f"{PIN}:services/{name}.qml"]))
        subprocess.run(["patch", "--batch", "--fuzz=0", "-p1", "-d", self.config, "-i", PORT / "writer.patch"],
                       check=True, stdout=subprocess.DEVNULL)
        for name in ("IrisWriterIpc.qml", "WriterRecords.js"):
            (self.config / "ryokuPort" / name).write_bytes((PORT / name).read_bytes())
        (self.config / "services/qmldir").write_text("\n".join(
            f"singleton {name} 1.0 {name}.qml" for name in ("Notepad", "Todo", "Events", "CalendarSync")))
        (self.config / "services/CalendarSync.qml").write_text('''pragma Singleton
import Quickshell
Singleton {
    property bool ready: true
    property bool enabled: true
    property var events: [{sourceId: "sample", uid: "sample", title: "Fixture ICS", startDate: "2030-02-03T04:05:00Z"}]
}
''')
        (self.config / "modules/common/qmldir").write_text("\n".join(
            f"singleton {name} 1.0 {name}.qml" for name in ("Directories", "Undo", "Translation")))
        (self.config / "modules/common/Directories.qml").write_text('''pragma Singleton
import Quickshell
Singleton {
    readonly property string stateUserPath: Quickshell.env("XWRITER_TEST_STATE")
    readonly property string notepadPath: stateUserPath + "/notepad.txt"
    readonly property string todoPath: stateUserPath + "/todo.json"
    readonly property string todoTxtPath: stateUserPath + "/todo.txt"
    readonly property string eventsPath: stateUserPath + "/events.json"
}
''')
        (self.config / "modules/common/Undo.qml").write_text('''pragma Singleton
import Quickshell
Singleton { function offer(label, action) {} }
''')
        (self.config / "modules/common/Translation.qml").write_text('''pragma Singleton
import Quickshell
Singleton { function tr(value) { return value } }
''')
        for binary in ("notify-send", "xwriter"):
            path = bin_dir / binary
            path.write_text(f'''#!{sys.executable}
import json, os, pathlib, sys, time
name, *args = sys.argv
with open(os.environ["XWRITER_TEST_ACTIONS"], "a") as output:
    output.write(json.dumps([os.path.basename(name), *args]) + "\\n")
if name.endswith("notify-send") and any(arg.startswith("--action=") for arg in args):
    if args[-2].startswith("Deferred "):
        gate = pathlib.Path(os.environ["XWRITER_TEST_STATE"])
        (gate / (args[-2] + ".pid")).write_text(str(os.getpid()))
        for _ in range(300):
            if (gate / "notification-open").exists():
                break
            time.sleep(0.01)
        else:
            sys.exit(1)
    print("open")
''')
            path.chmod(0o700)
        (self.state / "notepad.txt").write_text("Legacy note")
        (self.state / "todo.json").write_text(json.dumps([{"content": "Legacy task", "done": False, "custom": "keep"}]))
        (self.state / "events.json").write_text(json.dumps({"nextId": 8, "events": []}))
        self.shell = None
        self.addCleanup(self.stop)

    def start(self):
        with self.log.open("ab") as log:
            self.shell = subprocess.Popen(["quickshell", "-p", self.config], env=self.env, stdout=log, stderr=log)
        return self.until(lambda: self.ipc("snapshot").get("data"))

    def stop(self):
        if self.shell is not None and self.shell.poll() is None:
            self.shell.terminate()
            self.shell.wait(timeout=3)

    def until(self, action):
        for _ in range(100):
            value = action()
            if value:
                return value
            if self.shell.poll() is not None:
                break
            time.sleep(0.04)
        self.fail(self.log.read_text())

    def ipc(self, operation, **fields):
        result = subprocess.run(["quickshell", "ipc", "--pid", str(self.shell.pid), "call", "xwriter", "request",
                                 operation, json.dumps(fields)], env=self.env, capture_output=True, text=True, timeout=2)
        return json.loads(result.stdout) if result.returncode == 0 and result.stdout else {}

    def tick(self, value):
        self.clock("tick", str(int(value.timestamp() * 1000)))

    def clock(self, method, *args):
        result = subprocess.run(["quickshell", "ipc", "--pid", str(self.shell.pid), "call", "fixtureClock",
                                 method, *args], env=self.env, check=True, capture_output=True, text=True, timeout=2)
        return result.stdout.strip()

    def actions(self):
        return [json.loads(line) for line in self.argv.read_text().splitlines()] if self.argv.exists() else []

    def event(self, id):
        return next(row for row in self.ipc("snapshot")["data"]["events"] if row["id"] == id)

    def test_crud_mirror_and_restart_delivery(self):
        view = self.start()
        self.assertFalse(self.ipc("event.update", id=view["events"][0]["id"], rev=1, title="Cannot edit imported ICS")["ok"])
        self.assertEqual(view["notes"][0]["text"], "Legacy note")
        self.assertTrue(view["events"][0]["readOnly"])
        original = self.ipc("note.create", title="IPC note", text="One\nTwo")["item"]
        updated = self.ipc("note.update", id=original["id"], rev=original["rev"], text="Three")["item"]
        conflict = self.ipc("note.delete", id=original["id"], rev=original["rev"])
        self.assertFalse(conflict["ok"])
        self.assertEqual(conflict["data"]["notes"][-1]["text"], "Three")
        self.assertTrue(self.ipc("note.delete", id=updated["id"], rev=updated["rev"])["ok"])

        task = view["tasks"][0]
        task = self.ipc("task.update", id=task["id"], rev=task["rev"], document=self.document,
                        excerpt="Selected text", due="2030-01-02T03:04:00Z")["item"]
        mirror = self.state / "todo.txt"
        mirror.write_text(mirror.read_text().replace("[ ] Legacy task", "[x] Renamed task"))
        view = self.until(lambda: (data if (data := self.ipc("snapshot").get("data")) and data["tasks"][0]["done"] else None))
        mirrored = view["tasks"][0]
        self.assertEqual(mirrored["id"], task["id"])
        self.assertEqual(mirrored["content"], "Renamed task")
        self.assertEqual(mirrored["document"], self.document)
        self.assertEqual(mirrored["excerpt"], "Selected text")
        self.assertGreater(mirrored["rev"], task["rev"])
        self.assertEqual(json.loads((self.state / "todo.json").read_text())[0]["custom"], "keep")
        added = self.ipc("task.create", content="New task")["item"]
        self.assertTrue(self.ipc("task.delete", id=added["id"], rev=added["rev"])["ok"])

        self.assertFalse(self.ipc("task.update", id=task["id"], rev=mirrored["rev"], document="--help")["ok"])
        event = self.ipc("event.create", title="Linked event", dateTime="2030-02-03T04:05:00Z", task=task["id"])["item"]
        self.assertEqual(event["id"], 8)
        event = self.ipc("event.update", id=event["id"], rev=event["rev"], title="--literal event")["item"]
        self.assertFalse(self.ipc("event.delete", id=event["id"], rev=event["rev"] - 1)["ok"])
        self.stop()
        store = self.state / "events.json"
        disk = json.loads(store.read_text())
        disk["events"][0]["dateTime"] = "2020-01-01T00:00:00Z"
        store.write_text(json.dumps(disk))
        self.start()
        actions = self.until(lambda: (rows if self.argv.exists() and len(rows := self.argv.read_text().splitlines()) >= 2 else None))
        self.assertIn("--literal event", json.loads(actions[0]))
        self.assertEqual(json.loads(actions[1]), ["xwriter", "--document", self.document])
        self.stop()
        view = self.start()
        restarted = next(row for row in view["events"] if row["id"] == event["id"])
        self.assertTrue(restarted["notified"])
        self.assertEqual(len(self.argv.read_text().splitlines()), 2)
        self.assertTrue(self.ipc("event.delete", id=restarted["id"], rev=restarted["rev"])["ok"])

    def test_bootstrap_missing_state_directory(self):
        for path in self.state.iterdir():
            path.unlink()
        self.state.rmdir()
        data = self.start()
        self.assertEqual(data["tasks"], [])
        self.assertEqual(len(data["notes"]), 1)
        empty = data["notes"][0]
        self.assertEqual(empty["text"], "")
        result = self.ipc("note.delete", id=empty["id"], rev=empty["rev"])
        self.assertTrue(result["ok"])
        self.assertNotEqual(result["data"]["notes"][0]["id"], empty["id"])

    def test_controlled_deadline_reschedule_and_cancel(self):
        self.start()
        origin = datetime.now(timezone.utc) + timedelta(days=2)
        later = origin + timedelta(minutes=45)
        cancelled = self.ipc("event.create", title="Cancelled alert", dateTime=origin.isoformat(timespec="milliseconds"))["item"]
        self.assertTrue(self.ipc("event.delete", id=cancelled["id"], rev=cancelled["rev"])["ok"])
        event = self.ipc("event.create", title="Rescheduled alert", dateTime=origin.isoformat(timespec="milliseconds"))["item"]
        event = self.ipc("event.update", id=event["id"], rev=event["rev"], dateTime=later.isoformat(timespec="milliseconds"))["item"]

        self.tick(origin + timedelta(minutes=1))
        snapshot = self.ipc("snapshot")["data"]["events"]
        self.assertFalse(next(row for row in snapshot if row["id"] == event["id"])["notified"])
        self.assertFalse(any(row["id"] == cancelled["id"] for row in snapshot))
        self.tick(later + timedelta(seconds=1))
        self.tick(later - timedelta(minutes=1))  # Never send advance after the event itself.
        self.assertFalse(self.event(event["id"])["reminderNotified"])
        self.tick(later + timedelta(days=1))
        actions = self.until(lambda: self.argv.exists() and self.argv.read_text().splitlines())
        self.assertEqual([json.loads(line)[-2] for line in actions], ["Rescheduled alert"])

    def test_reschedule_after_delivery_from_native_calendar(self):
        self.start()
        first = datetime.now(timezone.utc).replace(microsecond=0) + timedelta(days=2)
        later = first + timedelta(days=1)
        event = self.ipc("event.create", title="Native reschedule", dateTime=first.isoformat())["item"]
        self.tick(first - timedelta(minutes=10))
        self.assertTrue(self.event(event["id"])["reminderNotified"])
        event = self.ipc("event.update", id=event["id"], rev=event["rev"], reminderMinutes=20)["item"]
        self.assertTrue(event["reminderNotified"])
        self.tick(first)
        self.assertTrue(self.event(event["id"])["notified"])
        self.assertEqual(self.clock("reschedule", str(event["id"]), first.isoformat()), "true")
        self.assertTrue(self.event(event["id"])["notified"])  # Same instant, different spelling.
        self.assertEqual(self.clock("reschedule", str(event["id"]), later.isoformat()), "true")
        rearmed = self.event(event["id"])
        self.assertFalse(rearmed["notified"])
        self.assertFalse(rearmed["reminderNotified"])
        self.tick(later - timedelta(minutes=20))
        self.tick(later)
        self.until(lambda: len(self.actions()) >= 4)
        self.assertCountEqual([row[-1] for row in self.actions()], ["Starts in 15 min", "", "Starts in 20 min", ""])

    def test_simultaneous_deadlines_commit_together_before_delivery(self):
        self.start()
        when = datetime.now(timezone.utc).replace(microsecond=0) + timedelta(days=2)
        repeating = self.ipc("event.create", title="Daily event", dateTime=when.isoformat(), recurrence="daily")["item"]
        other = self.ipc("event.create", title="Same deadline", dateTime=when.isoformat())["item"]
        self.tick(when - timedelta(minutes=15))
        self.until(lambda: len(self.actions()) >= 2)
        self.stop()
        self.start()
        self.tick(when - timedelta(minutes=10))
        store = self.state / "events.json"
        before = store.read_bytes()
        store.unlink()
        store.mkdir()  # Atomic save must fail even if the test runner is root.
        self.tick(when)
        self.assertFalse(self.event(repeating["id"])["notified"])
        self.assertFalse(self.event(other["id"])["notified"])
        self.assertEqual(len(self.actions()), 2)
        store.rmdir()
        store.write_bytes(before)
        self.tick(when)
        self.until(lambda: len(self.actions()) >= 4)
        persisted = json.loads(store.read_text())
        self.assertEqual([row["notified"] for row in persisted["events"]], [True, True, False])
        following = persisted["events"][-1]
        self.assertEqual(following["title"], "Daily event")
        self.assertEqual(datetime.fromisoformat(following["dateTime"]), when + timedelta(days=1))
        self.stop()
        self.start()
        self.tick(when)
        self.assertEqual(json.loads(store.read_text()), persisted)
        self.assertCountEqual([row[-2:] for row in self.actions()], [
            ["Daily event", "Starts in 15 min"], ["Same deadline", "Starts in 15 min"],
            ["Daily event", ""], ["Same deadline", ""],
        ])

    def test_missing_task_can_be_removed_or_left_unchanged(self):
        self.start()
        when = datetime.now(timezone.utc).replace(microsecond=0) + timedelta(days=2)
        task = self.ipc("task.create", content="Linked task", document=self.document)["item"]
        result = self.ipc("event.create", title="Linked event", dateTime=when.isoformat(), task=task["id"].upper())
        self.assertTrue(result["ok"], result)
        event = result["item"]
        self.assertTrue(self.ipc("task.delete", id=task["id"], rev=task["rev"])["ok"])
        self.assertFalse(self.ipc("event.create", title="Missing task", dateTime=when.isoformat(), task=task["id"])["ok"])
        moved = when + timedelta(hours=1)
        result = self.ipc("event.update", id=event["id"], rev=event["rev"], dateTime=moved.isoformat(), task=task["id"])
        self.assertTrue(result["ok"], result)
        self.tick(moved)
        self.until(self.actions)
        self.assertFalse(any(arg.startswith("--action=") for arg in self.actions()[0]))
        self.assertTrue(self.ipc("event.update", id=event["id"], rev=result["item"]["rev"], task="")["ok"])

    def test_rejects_obsolete_notification_actions(self):
        self.start()
        when = datetime.now(timezone.utc).replace(microsecond=0) + timedelta(days=2)
        task = self.ipc("task.create", content="Linked task", document=self.document)["item"]
        cases = {"Deferred task": {"task": task["id"]},
                 "Deferred cancel": {"document": self.document}, "Deferred move": {"document": self.document}}
        events = {title: self.ipc("event.create", title=title, dateTime=when.isoformat(), **link)["item"]
                  for title, link in cases.items()}
        self.tick(when)
        pids = []
        for title in cases:
            path = self.state / (title + ".pid")
            pids.append(self.until(lambda: path.read_text() if path.exists() else None))
        self.assertTrue(self.ipc("task.delete", id=task["id"], rev=task["rev"])["ok"])
        cancelled = events["Deferred cancel"]
        self.assertTrue(self.ipc("event.delete", id=cancelled["id"], rev=cancelled["rev"])["ok"])
        moved = events["Deferred move"]
        self.assertTrue(self.ipc("event.update", id=moved["id"], rev=moved["rev"],
                                 dateTime=(when + timedelta(hours=1)).isoformat())["ok"])
        (self.state / "notification-open").touch()
        self.until(lambda: all(not Path(f"/proc/{pid}").exists() for pid in pids))
        current_document = "479cd5ca-05bc-4995-90a1-5b3c88f0dfcd"
        self.ipc("event.create", title="Current action", dateTime=when.isoformat(), document=current_document)
        self.tick(when)
        launched = ["xwriter", "--document", current_document]
        self.until(lambda: launched in self.actions())
        self.assertEqual([row for row in self.actions() if row[0] == "xwriter"], [launched])


if __name__ == "__main__":
    unittest.main()
