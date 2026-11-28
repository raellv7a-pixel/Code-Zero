#!/usr/bin/env python3
"""Exercise real freedesktop notifications in an isolated Style-X Desktop Lab.

From the checkout, with an already-running --desktop-lab:

    preview=release/repo/qa/style-x-preview.py
    scratch=$(python3 "$preview" report | jq -r .scratch)
    cp tests/ui/style-x-{notifications,media}.py "$scratch/"
    notices() { python3 "$preview" exec /usr/bin/python3 -B /preview/style-x-notifications.py "$@"; }
    notices start                   # foreground; leave this sender connected

Define notices() in another terminal. Use a fresh Lab with notification
policy allowing normal banners (no DND/fullscreen); do not open the history
surface during check. The harness never clears the shell's entire history.

    notices check --keep             # real sender signals + written history
    notices check-private            # enable Streamer Mode and select only Lab Chat first
    notices send all                 # independent fixtures for visual review
    notices send original           # inspect before/after a same-ID update
    notices replace
    notices send complex             # rich text, raw image, real action buttons
    notices send reply               # native inline reply and NotificationReplied signal
    notices layers
    notices click X Y                # global logical coordinates
    notices capture notification.png # saved under scratch/style-x-media/
    notices status                   # action/close signals received by the sender
    notices history                  # just the Lab entries in real shell history
    notices action                    # invoke the latest complex action via qs IPC
    notices close simple            # real CloseNotification from the original sender
    notices stop                    # close this sender's remaining notices and exit

Use --shell-root /opt/ryoku/style-x on action/check for a packaged pilot.
Manual/UI state is retained while start is running; check cleans up only its
own submissions unless --keep is used. No synthetic server owns the standard
notification name. Requires the Lab's Python 3, PyGObject, qs and hyprctl; UI
helpers also use the sibling media fixture and grim.
"""

import argparse
import importlib.util
import json
import os
from pathlib import Path
import signal
import sys
import time


NOTIFICATIONS = "org.freedesktop.Notifications"
NOTIFICATION_PATH = "/org/freedesktop/Notifications"
DBUS = "org.freedesktop.DBus"
DBUS_PATH = "/org/freedesktop/DBus"
CONTROL = "org.codezero.StyleXNotifications"
CONTROL_PATH = "/org/codezero/StyleXNotifications"
APPS = Path("/home/preview/.local/share/applications")
STATE = Path("/home/preview/.local/state")
APP_DATA = {
    "mail": ("Lab Post", "mail-unread"),
    "chat": ("Lab Chat", "internet-chat"),
    "files": ("Lab Files", "system-file-manager"),
}
FIXTURES = ("simple", "complex", "public", "reply", "original", "burst", "critical", "transient")
CONTROL_XML = f"""<node><interface name="{CONTROL}">
  <method name="Status"><arg type="s" direction="out"/></method>
  <method name="Send"><arg type="s" direction="in"/><arg type="s" direction="out"/></method>
  <method name="Replace"><arg type="s" direction="out"/></method>
  <method name="Close"><arg type="u" direction="in"/></method>
  <method name="Stop"/>
</interface></node>"""


def load_media():
    # A fixed Lab-only sibling; importing it does not start MPRIS, audio or input.
    path = Path(__file__).with_name("style-x-media.py")
    require(path.is_file() and not path.is_symlink(), "copy style-x-media.py alongside this harness")
    spec = importlib.util.spec_from_file_location("style_x_media_fixture", path)
    module = importlib.util.module_from_spec(spec)
    sys.modules[spec.name] = module  # Required by the sibling's dataclasses.
    sys.dont_write_bytecode = True
    spec.loader.exec_module(module)
    return module


class ProbeError(Exception):
    pass


def require(condition, reason):
    if not condition:
        raise ProbeError(reason)


def call(bus, name, path, interface, method, sig="()", args=()):
    return bus.call_sync(name, path, interface, method, GLib.Variant(sig, args), None,
                         Gio.DBusCallFlags.NO_AUTO_START, 4000, None).unpack()


def daemon(bus, method, sig, *args):
    return call(bus, DBUS, DBUS_PATH, DBUS, method, sig, args)[0]


def control(bus, method, sig="()", *args):
    reply = call(bus, CONTROL, CONTROL_PATH, CONTROL, method, sig, args)
    return json.loads(reply[0]) if reply else None


def notification_owner(bus):
    owner = daemon(bus, "GetNameOwner", "(s)", NOTIFICATIONS)
    pid = daemon(bus, "GetConnectionUnixProcessID", "(s)", owner)
    exe = Path(os.readlink(f"/proc/{pid}/exe")).name
    require(exe in ("qs", "quickshell"), f"{NOTIFICATIONS} belongs to {exe}, not Quickshell")
    capabilities, = call(bus, owner, NOTIFICATION_PATH, NOTIFICATIONS, "GetCapabilities")
    require({"actions", "body-markup", "persistence"} <= set(capabilities),
            f"the notification owner does not advertise the required capabilities: {capabilities}")
    return {"name": owner, "pid": pid, "executable": exe, "capabilities": sorted(capabilities)}


def app_id(app):
    return f"{CONTROL}.{app}"


def install_entries(created):
    require(APPS.resolve() == APPS, "refusing a symlinked Lab applications directory")
    APPS.mkdir(parents=True, exist_ok=True)
    for app, (name, icon) in APP_DATA.items():
        path = APPS / f"{app_id(app)}.desktop"
        with path.open("x", encoding="utf-8") as entry:
            created.append(path)
            entry.write(f"[Desktop Entry]\nType=Application\nName={name}\nIcon={icon}\nExec=/usr/bin/true\n")


def image_data():
    # An opaque RGB landscape (sun over three ridges); no file, URL, or decoder dependency.
    width, height = 120, 64
    pixels = bytearray()
    for y in range(height):
        for x in range(width):
            if (x - 89) ** 2 + (y - 20) ** 2 < 100:
                rgb = (255, 208, 107)
            elif y > 50 - (x % 65) // 4:
                rgb = (34, 105, 112)
            elif y > 39 - abs(x - 42) // 4:
                rgb = (56, 81, 129)
            else:
                rgb = (49 + y, 39 + y, 98 + y)
            pixels.extend(rgb)
    return GLib.Variant("(iiibiiay)", (width, height, width * 3, False, 8, 3, bytes(pixels)))


class Sender:
    def __init__(self, bus, loop):
        self.bus = bus
        self.loop = loop
        self.owner = notification_owner(bus)
        self.serial = 0
        self.latest = {}
        self.notices = {}
        self.events = []
        self.live = set()

    def remote(self, method, sig="()", *args):
        # Pin the verified unique owner; never hit a different daemon after a shell restart.
        return call(self.bus, self.owner["name"], NOTIFICATION_PATH, NOTIFICATIONS, method, sig, args)

    def on_signal(self, _bus, _sender, _path, _interface, name, parameters, *_):
        ident, detail = parameters.unpack()
        if ident in self.notices:
            elapsed = (time.monotonic_ns() - self.notices[ident]["sentNs"]) // 1_000_000
            self.events.append({"id": ident, "signal": name, "detail": detail, "elapsedMs": elapsed})
            if name == "NotificationClosed":
                self.live.discard(ident)

    def send(self, kind, replace=0, burst_index=0):
        self.serial += 1
        marker = f"CZ-Lab {self.bus.get_unique_name()}.{self.serial}"
        app, summary, body, urgency, timeout = {
            "simple": ("mail", "Lab · A quiet arrival", "The plain notification has no actions or image.", 1, 1700),
            "complex": ("chat", "Lab · Field notes", "<b>North ridge</b><br>A longer note with an image and two actions.", 1, 45000),
            "public": ("files", "Lab · Public transfer", "This app is not selected in Streamer Mode.", 1, 10000),
            "reply": ("chat", "Lab · Reply requested", "Reply here without opening the sender.", 1, 45000),
            "original": ("files", "Lab · Transfer queued", "This is the original transfer notification.", 1, 10000),
            "replacement": ("files", "Lab · Transfer complete", "The same protocol ID now carries an updated summary.", 1, 10000),
            "burst": (("mail", "chat", "files")[burst_index % 3], f"Lab · Burst {burst_index + 1:02d}",
                      "A rapid arrival from one of three local apps.", 1, 6000),
            "critical": ("mail", "Lab · Critical alert", "A critical-priority alert for the bubble path.", 2, 12000),
            "transient": ("chat", "Lab · Brief alert", "A transient alert should expire without remaining in history.", 1, 2800),
        }[kind]
        hints = {"desktop-entry": GLib.Variant("s", app_id(app)), "urgency": GLib.Variant("y", urgency)}
        action = f"cz-lab-{self.bus.get_unique_name()[1:]}-{self.serial}"
        actions = []
        if kind == "complex":
            hints["image-data"] = image_data()
            actions = [action, "Acknowledge", action + "-later", "Later"]
        if kind == "public":
            actions = [action, "Acknowledge"]
        if kind == "reply":
            action = "inline-reply"
            actions = [action, "Reply"]
        if kind == "transient":
            hints["transient"] = GLib.Variant("b", True)
        sent_ns = time.monotonic_ns()
        ident, = self.remote("Notify", "(susssasa{sv}i)", APP_DATA[app][0], replace,
                             "", summary, f"{body}\n{marker}", actions, hints, timeout)
        require(ident > 0 and (ident == replace if replace else ident not in self.live),
                f"unexpected Notify ID {ident} (replacement requested: {replace})")
        row = {"id": ident, "kind": kind, "summary": summary, "marker": marker, "desktopEntry": app_id(app),
               "timeoutMs": timeout, "sentNs": sent_ns, "action": action if actions else None}
        self.notices[ident] = row
        self.latest[kind] = ident
        self.live.add(ident)
        return row

    def replace(self):
        ident = self.latest.get("original")
        require(ident in self.live, "send original before replace")
        return self.send("replacement", replace=ident)

    def close(self, ident):
        require(ident in self.live, f"notification {ident} is not live on this sender")
        self.remote("CloseNotification", "(u)", ident)

    def handle(self, _bus, _sender, _path, _interface, method, parameters, invocation):
        args = parameters.unpack()
        try:
            if method == "Status":
                result = {"owner": self.owner, "sender": self.bus.get_unique_name(), "latest": self.latest,
                          "notices": self.notices, "live": sorted(self.live), "events": self.events}
            elif method == "Send":
                kind, = args
                require(kind in (*FIXTURES, "all"), f"unknown fixture: {kind}")
                if kind == "burst":
                    result = [self.send("burst", burst_index=i) for i in range(8)]
                elif kind == "all":
                    result = [self.send("simple"), self.send("complex"), self.send("original"), self.replace(),
                              *[self.send("burst", burst_index=i) for i in range(8)], self.send("critical"),
                              self.send("transient")]
                else:
                    result = [self.send(kind)]
            elif method == "Replace":
                result = self.replace()
            elif method == "Close":
                self.close(*args)
                result = None
            else:  # Stop, scheduled after the reply.
                GLib.idle_add(self.loop.quit)
                result = None
            invocation.return_value(GLib.Variant("(s)", (json.dumps(result),)) if result is not None else None)
        except (GLib.Error, ProbeError) as error:
            invocation.return_dbus_error(CONTROL + ".Error", str(error))


def serve(bus):
    require(daemon(bus, "RequestName", "(su)", CONTROL, 4) == 1, "notification fixture already running")
    loop = GLib.MainLoop()
    sender = Sender(bus, loop)
    info = Gio.DBusNodeInfo.new_for_xml(CONTROL_XML)
    created = []
    sources = [GLib.unix_signal_add(GLib.PRIORITY_DEFAULT, signum, lambda: (loop.quit(), True)[1])
               for signum in (signal.SIGTERM, signal.SIGINT)]
    try:
        install_entries(created)
        for name in ("NotificationClosed", "ActionInvoked", "NotificationReplied"):
            bus.signal_subscribe(sender.owner["name"], NOTIFICATIONS, name, NOTIFICATION_PATH, None,
                                 Gio.DBusSignalFlags.NONE, sender.on_signal)
        bus.register_object(CONTROL_PATH, info.interfaces[0], sender.handle, None, None)
        print(f"Lab notification sender {bus.get_unique_name()} → {sender.owner['name']} (Quickshell)", flush=True)
        loop.run()
    finally:
        try:
            if daemon(bus, "NameHasOwner", "(s)", sender.owner["name"]):
                for ident in tuple(sender.live):
                    try:
                        sender.close(ident)
                    except GLib.Error as error:
                        print(f"could not close fixture notification {ident}: {error}", file=sys.stderr)
        finally:
            for path in created:
                path.unlink(missing_ok=True)
            for source in sources:
                GLib.source_remove(source)


def written_history():
    # Qt StateLocation includes application/organization names on some builds.
    require(STATE.resolve() == STATE, "refusing a symlinked Lab state directory")
    for pattern in ("user/notifications.json", "*/user/notifications.json", "*/*/user/notifications.json"):
        for path in sorted(STATE.glob(pattern)):
            if path.resolve() != path or not path.is_file():
                continue
            try:
                rows = json.loads(path.read_text(encoding="utf-8"))
            except (FileNotFoundError, json.JSONDecodeError):
                continue  # FileView may be writing; checks poll for the expected state.
            if isinstance(rows, list):
                yield path, [row for row in rows if isinstance(row, dict)
                             and str(row.get("desktopEntry", "")).startswith(CONTROL + ".")]


def matching(rows, fixture):
    return [row for row in rows if fixture["marker"] in str(row.get("body", ""))
            and row.get("summary") == fixture["summary"]]


def until(probe, reason, timeout=12):
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        if result := probe():
            return result
        time.sleep(0.06)
    raise ProbeError(reason)


def await_signal(bus, fixture, name, detail=None):
    return until(lambda: next((event for event in control(bus, "Status")["events"]
                              if event["id"] == fixture["id"] and event["signal"] == name
                              and (detail is None or event["detail"] == detail)), None),
                 f"no {name} ({detail}) on the original sender for {fixture['summary']}")


def invoke(media, bus, root, fixture):
    require(notification_owner(bus) == control(bus, "Status")["owner"], "notification owner changed; restart sender")
    output = media.command("qs", "-p", root, "ipc", "call", "notifications", "invokeAction", fixture["action"])
    require(output == fixture["summary"], f"unexpected notifications.invokeAction result: {output!r}")
    return await_signal(bus, fixture, "ActionInvoked", fixture["action"])


def check(media, bus, root, keep):
    owner = notification_owner(bus)
    initial = control(bus, "Status")
    require(owner == initial["owner"], "notification owner changed; restart sender")
    created = []

    def send(kind):
        fixture, = control(bus, "Send", "(s)", kind)
        created.append(fixture["id"])
        return fixture

    try:
        simple = send("simple")
        complex_notice = send("complex")
        original = send("original")
        replacement = control(bus, "Replace")
        burst = control(bus, "Send", "(s)", "burst")
        created.extend(fixture["id"] for fixture in burst)
        critical = send("critical")
        transient = send("transient")
        closing = send("simple")
        control(bus, "Close", "(u)", closing["id"])
        closed = await_signal(bus, closing, "NotificationClosed", 3)
        durable = (simple, complex_notice, replacement, critical, *burst)

        def snapshot():
            for path, rows in written_history():
                if (all(matching(rows, fixture) for fixture in durable)
                        and not matching(rows, closing)):
                    return path, rows

        path, rows = until(snapshot, "real notification history did not persist the burst and sender closure")
        require(replacement["id"] == original["id"] and len(matching(rows, replacement)) == 1
                and not matching(rows, original), "same-ID replacement left duplicate or outdated history")
        require(not matching(rows, transient), "transient notice written in history")
        require(all(str(matching(rows, fixture)[0].get("desktopEntry", "")).removesuffix(".desktop") == fixture["desktopEntry"]
                    for fixture in durable), "desktop entry hint lost from history")
        require(bool(matching(rows, complex_notice)[0].get("image")), "raw image-data did not reach the shell record")
        action = invoke(media, bus, root, complex_notice)
        expired = await_signal(bus, transient, "NotificationClosed")
        require(expired["elapsedMs"] >= transient["timeoutMs"] - 150, "transient closed before its requested expiry")

        def durable_after_expiry():
            return any(matching(current, simple) and not matching(current, complex_notice)
                       and not matching(current, closing) and not matching(current, transient)
                       for _, current in written_history())

        until(durable_after_expiry, "history did not retain normal expiry or remove the invoked/closed/transient notice")
        require(not any(event["id"] == simple["id"] and event["signal"] == "NotificationClosed"
                        for event in control(bus, "Status")["events"]), "normal popup expiry closed the durable server notice")
        require(notification_owner(bus) == owner, "Quickshell lost the real notification bus name")
        print(json.dumps({"owner": owner, "history": str(path), "replacementId": replacement["id"],
                          "burstIds": [fixture["id"] for fixture in burst],
                          "senderClose": closed, "action": action, "transientExpiry": expired}, indent=2))
    finally:
        if not keep and created:
            live = set(control(bus, "Status")["live"])
            for ident in created:
                if ident in live:
                    control(bus, "Close", "(u)", ident)


def check_private(media, bus, root):
    created = []
    try:
        for kind in ("complex", "public"):
            fixture, = control(bus, "Send", "(s)", kind)
            created.append(fixture)
        private, public = created
        until(lambda: any(all(matching(rows, fixture) for fixture in created) for _, rows in written_history()),
              "the private and public notices were not both received and saved")
        output = media.command("qs", "-p", root, "ipc", "call", "notifications", "invokeAction", private["action"])
        require(output == "No notification offers " + private["action"], f"private action exposed: {output!r}")
        action = invoke(media, bus, root, public)
        until(lambda: any(matching(rows, private) and not matching(rows, public) for _, rows in written_history()),
              "invoking the public action lost private history")
        print(json.dumps({"privateHistoryRetained": private["id"], "privateActionHidden": True, "publicAction": action}, indent=2))
    finally:
        live = set(control(bus, "Status")["live"])
        for fixture in created:
            if fixture["id"] in live:
                control(bus, "Close", "(u)", fixture["id"])


def latest(state, key):
    ident = state["latest"].get(key)
    require(ident is not None, f"no {key} has been sent")
    return state["notices"][str(ident)]


def parse_args():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    cli = parser.add_subparsers(dest="verb", required=True)
    cli.add_parser("start", help="run the original sender in the foreground")
    cli.add_parser("status", help="show owner, IDs, and real D-Bus signal receipts")
    cli.add_parser("owner", help="resolve the current standard notification name to its Quickshell PID")
    cli.add_parser("history", help="read just the Lab fixture rows from persisted notification history")
    cli.add_parser("stop", help="stop the sender and close only its remaining notices")
    cli.add_parser("replace", help="update the last original with the same D-Bus ID")
    cli.add_parser("send", help="send one scenario or the whole visual sequence").add_argument("kind", choices=(*FIXTURES, "all"))
    cli.add_parser("close", help="close a fixture from the original sender").add_argument("notice", metavar="KEY_OR_ID")
    roots = ("/preview/upstream", "/opt/ryoku/style-x")
    for verb, help_text in (("check", "verify ingress, replacement, history, close, action and transient expiry"),
                            ("check-private", "verify selective visibility, actions and retained history with Streamer Mode active"),
                            ("action", "invoke the last complex fixture action with pinned shell IPC")):
        probe = cli.add_parser(verb, help=help_text)
        probe.add_argument("--shell-root", choices=roots, default=roots[0])
        if verb == "check":
            probe.add_argument("--keep", action="store_true", help="retain remaining notices for manual UI review")
    outputs = ("WAYLAND-1", "STYLE-X-HEADLESS")
    shot = cli.add_parser("capture", help="capture one private Wayland output using the media helper")
    shot.add_argument("name")
    shot.add_argument("--output", choices=outputs, default=outputs[0])
    mapped = cli.add_parser("layers", help="list mapped private compositor layers")
    mapped.add_argument("namespace", nargs="?")
    mapped.add_argument("--output", choices=outputs)
    for verb in ("click", "scroll"):
        pointer = cli.add_parser(verb, help=f"{verb} in private global logical coordinates")
        pointer.add_argument("x", type=int)
        pointer.add_argument("y", type=int)
        if verb == "scroll":
            pointer.add_argument("amount", type=int)
    return parser.parse_args()


def main():
    args = parse_args()
    media = load_media()
    try:
        media.require_lab()
        monitors = {row["name"] for row in json.loads(media.command("hyprctl", "-j", "monitors"))}
        require(media.OUTPUTS[0] in monitors and monitors <= set(media.OUTPUTS), f"unexpected Lab outputs: {monitors}")
        if args.verb == "capture":
            require(args.output in monitors, f"Lab output {args.output} is absent")
            return media.capture(args.name, args.output)
        if args.verb == "layers":
            return media.layers(args.namespace, args.output)
        if args.verb in ("click", "scroll"):
            return media.pointer(args.x, args.y, getattr(args, "amount", 0))
    except media.ProbeError as error:
        raise ProbeError(str(error)) from error

    if args.verb == "history":
        print(json.dumps({str(path): rows for path, rows in written_history()}, indent=2))
        return
    global Gio, GLib
    import gi
    gi.require_version("Gio", "2.0")
    from gi.repository import Gio, GLib

    try:
        flags = Gio.DBusConnectionFlags.AUTHENTICATION_CLIENT | Gio.DBusConnectionFlags.MESSAGE_BUS_CONNECTION
        bus = Gio.DBusConnection.new_for_address_sync(media.BUS, flags, None, None)
        try:
            if args.verb == "start":
                return serve(bus)
            if args.verb == "check":
                return check(media, bus, args.shell_root, args.keep)
            if args.verb == "check-private":
                return check_private(media, bus, args.shell_root)
            if args.verb == "action":
                fixture = latest(control(bus, "Status"), "complex")
                print(json.dumps(invoke(media, bus, args.shell_root, fixture), indent=2))
                return
            if args.verb == "close":
                state = control(bus, "Status")
                fixture = (state["notices"].get(args.notice) if args.notice.isdecimal() else latest(state, args.notice))
                require(fixture, f"unknown fixture notification {args.notice}")
                control(bus, "Close", "(u)", fixture["id"])
                print(json.dumps(await_signal(bus, fixture, "NotificationClosed", 3), indent=2))
                return
            if args.verb == "send":
                data = control(bus, "Send", "(s)", args.kind)
            elif args.verb == "owner":
                data = notification_owner(bus)
            else:
                data = control(bus, args.verb.capitalize())
            if data is not None:
                print(json.dumps(data, indent=2))
        finally:
            bus.close_sync(None)
    except (GLib.Error, media.ProbeError) as error:
        raise ProbeError(str(error)) from error


if __name__ == "__main__":
    try:
        main()
    except (ProbeError, ImportError, OSError) as error:
        sys.exit(f"style-x-notifications: {error}")
