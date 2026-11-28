#!/usr/bin/env python3
"""Exercise real MPRIS, local lyrics, and app audio in the Style-X Desktop Lab.

From the checkout, with an already-running --desktop-lab:

    preview=release/repo/qa/style-x-preview.py
    scratch=$(python3 "$preview" report | jq -r .scratch)
    cp tests/ui/style-x-media.py "$scratch/"
    media() { python3 "$preview" exec /usr/bin/python3 /preview/style-x-media.py "$@"; }
    media start                         # foreground; leave running in a terminal

Define media() in another terminal to drive the fixture:

    media check --shell-root /preview/upstream
    media audio on                      # both named apps, only on the Lab null sink
    media check --audio
    media state atlas paused
    python3 "$preview" exec playerctl -p cz_atlas position 12
    python3 "$preview" exec playerctl -p cz_atlas play
    media capture lyrics.png
    media status                         # positions and last received transport methods
    media audio status                   # real stream IDs, volumes, and mute
    media stop                           # stops only this fixture

Try both player chips; pause, seek, and advance from the UI and confirm via
status/playerctl. Atlas's first track has timed lyrics; its second has an
empty .lrc. Try state beacon live/restricted/no-art/no-metadata in turn, and
state atlas offline + state beacon offline for the no-session UI. 'ready'
restores that player's initial track/capabilities. A player can be hidden
without removing its audio stream; audio is controlled independently.
For UI evidence use 'layers [namespace]', 'click X Y' (global logical coords),
and 'capture NAME.png [--output STYLE-X-HEADLESS]'. Captures and media assets
remain under the run's scratch/style-x-media. Checks verify transport and
optional IPC selection, not screenshot contents or rendered lyric highlighting.

Requires the Lab's Python 3 + PyGObject (Gio 2.0); check uses playerctl and
optionally qs, audio uses pactl/pacat, and UI helpers use hyprctl/grim.
"""

import argparse
from array import array
from dataclasses import dataclass
import json
import math
import os
from pathlib import Path
import re
import signal
import socket
import struct
import subprocess
import sys
import threading
import time
import wave


RUNTIME = Path("/run/p")
WAYLAND = "style-x-display"
BUS = "unix:path=/run/p/bus"
PULSE = "unix:/run/p/pulse/native"
SINK = "code-zero-lab-output"
ASSETS = Path("/preview/style-x-media")
OUTPUTS = ("WAYLAND-1", "STYLE-X-HEADLESS")
SHELL_ROOTS = ("/preview/upstream", "/opt/ryoku/style-x")
CONTROL = "org.codezero.StyleXMedia"
CONTROL_PATH = "/org/codezero/StyleXMedia"
MPRIS = "org.mpris.MediaPlayer2"
PLAYER = MPRIS + ".Player"
MPRIS_PATH = "/org/mpris/MediaPlayer2"
PROPERTIES = "org.freedesktop.DBus.Properties"
MODES = ("ready", "paused", "playing", "offline", "restricted", "live", "no-art", "no-metadata")
MICRO = 1_000_000


@dataclass(frozen=True)
class Track:
    stem: str
    title: str
    length: int
    dark: str
    light: str
    lyrics: tuple[str, ...]

    def file(self, ext):
        return ASSETS / f"{self.stem}.{ext}"


@dataclass(frozen=True)
class Session:
    key: str
    name: str
    artist: str
    album: str
    icon: str
    frequency: int
    tracks: tuple[Track, ...]

    @property
    def player(self):
        return f"cz_{self.key}"

    @property
    def bus_name(self):
        return f"{MPRIS}.{self.player}"

    @property
    def app_id(self):
        return f"{CONTROL}.{self.key.capitalize()}"


SESSIONS = {
    "atlas": Session("atlas", "Atlas Radio", "Sofia Vale", "Coastline Signals", "audio-x-generic", 220, (
        Track("tidal-map", "Tidal Map", 156, "#163b5c", "#6ae6d3", (
            "The harbor lights are turning",
            "Under a paper moon",
            "Trace the coast in silver",
            "A signal coming through",
            "The current carries echoes",
            "We find the quiet shore",
            "And leave the map unfolded",
            "Until the tide returns",
            "Beyond the breakwater, the lantern keeps a small circle of gold above the widening sea",
            "The radio hums in the cabin",
            "Every island drifts behind",
            "A bell rolls over the harbor",
            "With the salt and the morning air",
            "The line between water and sky",
            "Moves like a quiet promise",
            "Leave the lantern in the window",
            "Let it lead us home again",
            "Until the waves are quiet",
        )),
        Track("night-ferry", "Night Ferry", 179, "#342454", "#ffb485", ()),
    )),
    "beacon": Session("beacon", "Beacon FM", "Linha Norte", "Cidade em Trânsito", "multimedia-player", 330, (
        Track("ultimo-bonde", "Último Bonde", 192, "#50311b", "#ffe082", (
            "O último bonde passa",
            "Luzes sobre o asfalto",
            "A cidade não se cala",
            "Voltamos pelo mesmo lado",
        )),
        Track("luz-da-manha", "Luz da Manhã", 167, "#293d31", "#e8ec95", (
            "O sol risca a janela",
            "Mais um caminho aberto",
        )),
    )),
}

ROOT_PROPS = {"CanQuit": "b", "CanRaise": "b", "HasTrackList": "b", "Identity": "s", "DesktopEntry": "s",
              "SupportedUriSchemes": "as", "SupportedMimeTypes": "as"}
PLAYER_PROPS = {"PlaybackStatus": "s", "Rate": "d", "Metadata": "a{sv}",
                "Volume": "d", "Position": "x", "MinimumRate": "d", "MaximumRate": "d", "CanGoNext": "b",
                "CanGoPrevious": "b", "CanPlay": "b", "CanPause": "b", "CanSeek": "b", "CanControl": "b"}
WRITABLE = {"Rate", "Volume"}
DYNAMIC = ("PlaybackStatus", "Metadata", "CanGoNext", "CanGoPrevious", "CanPlay", "CanPause", "CanSeek")


def member(kind, name, inputs="", outputs=""):
    args = "".join(f'<arg type="{sig}" direction="{direction}"/>'
                   for sigs, direction in ((inputs, "in"), (outputs, "out")) for sig in sigs.split())
    return f'<{kind} name="{name}">{args}</{kind}>'


def properties(spec, writable=()):
    return "".join(f'<property name="{name}" type="{sig}" access="{"readwrite" if name in writable else "read"}">'
                   + ('<annotation name="org.freedesktop.DBus.Property.EmitsChangedSignal" value="false"/>'
                      if name in ("Position", "CanControl") else "") + '</property>' for name, sig in spec.items())


MPRIS_XML = (
    f'<node><interface name="{MPRIS}">' + member("method", "Raise") + member("method", "Quit")
    + properties(ROOT_PROPS) + f'</interface><interface name="{PLAYER}">'
    + "".join(member("method", verb) for verb in ("Play", "Pause", "PlayPause", "Stop", "Next", "Previous"))
    + member("method", "Seek", "x") + member("method", "SetPosition", "o x") + member("method", "OpenUri", "s")
    + '<signal name="Seeked"><arg type="x"/></signal>' + properties(PLAYER_PROPS, WRITABLE) + '</interface></node>'
)
CONTROL_XML = (
    f'<node><interface name="{CONTROL}">' + member("method", "State", "s s") + member("method", "Audio", "s s")
    + member("method", "Status", outputs="s") + member("method", "Stop") + '</interface></node>'
)


class ProbeError(Exception):
    pass


def require(condition, reason):
    if not condition:
        raise ProbeError(reason)


def require_lab():
    markers = {"HOME": "/home/preview", "XDG_RUNTIME_DIR": str(RUNTIME), "WAYLAND_DISPLAY": WAYLAND,
               "DBUS_SESSION_BUS_ADDRESS": BUS, "DBUS_SYSTEM_BUS_ADDRESS": BUS.replace("/bus", "/no-system-bus"),
               "PULSE_SERVER": PULSE}
    hint = "run via style-x-preview.py exec inside a --desktop-lab"
    require(all(os.environ.get(key) == value for key, value in markers.items()), hint)
    mounts = {line.split()[4] for line in Path("/proc/self/mountinfo").read_text().splitlines()}
    require({"/preview", "/home/preview", str(RUNTIME)} <= mounts and not os.environ.get("WAYLAND_SOCKET"), hint)
    signature = os.environ.get("HYPRLAND_INSTANCE_SIGNATURE", "")
    require(re.fullmatch(r"[A-Za-z0-9_-]+", signature), hint)
    sockets = ("bus", WAYLAND, "pipewire-0", "pulse/native", f"hypr/{signature}/.socket.sock")
    require(all((RUNTIME / path).is_socket() for path in sockets), hint)
    require(ASSETS.resolve() == ASSETS, f"refusing a symlinked fixture directory: {ASSETS}")


def command(*argv):
    job = subprocess.run(argv, text=True, capture_output=True, timeout=6)
    require(job.returncode == 0, f"{' '.join(argv)}: {job.stderr.strip() or job.stdout.strip()}")
    return job.stdout.strip()


def samples(frequency, rate):
    # A low-level tone with a second harmonic keeps the private spectrum alive.
    phase = math.tau * frequency / rate
    pcm = array("h", (round(3800 * math.sin(phase * frame) + 1300 * math.sin(2 * phase * frame))
                      for frame in range(rate // 10)))
    if sys.byteorder != "little":
        pcm.byteswap()
    return pcm.tobytes()


def write_assets():
    ASSETS.mkdir(mode=0o700, exist_ok=True)
    apps = Path(os.environ["XDG_DATA_HOME"]) / "applications"
    apps.mkdir(parents=True, exist_ok=True)
    for session in SESSIONS.values():
        icon = ASSETS / (session.key + "-icon.svg")
        palette = session.tracks[0]
        artwork = ('<path d="m7 18 5-12 5 12-5-2z"/>' if session.key == "atlas"
                   else '<path d="M11 7h2v11h-2zM7 11h2v4H7zm8 0h2v4h-2z"/><circle cx="12" cy="5" r="1"/>')
        icon.write_text(f'<svg xmlns="http://www.w3.org/2000/svg" width="48" height="48" viewBox="0 0 24 24">'
                        f'<rect width="24" height="24" rx="5" fill="{palette.dark}"/>'
                        f'<g fill="{palette.light}">{artwork}</g></svg>', encoding="utf-8")
        (apps / (session.app_id + ".desktop")).write_text(
            f"[Desktop Entry]\nType=Application\nName={session.name}\nIcon={icon}\n"
            f"Exec=/usr/bin/playerctl -p {session.player} play\nNoDisplay=true\n", encoding="utf-8")
        pcm = samples(session.frequency, 8000)
        for track in session.tracks:
            with wave.open(str(track.file("wav")), "wb") as sound:
                sound.setparams((1, 2, 8000, 0, "NONE", "not compressed"))
                sound.writeframes(pcm * (10 * track.length))
            verses = []
            for index, line in enumerate(track.lyrics):
                minute, second = divmod(4 * index, 60)
                verses.append(f"[{minute:02d}:{second:02d}.00]{line}\n")
            track.file("lrc").write_text("".join(verses), encoding="utf-8")
            track.file("svg").write_text(f'''<svg xmlns="http://www.w3.org/2000/svg" width="512" height="512" viewBox="0 0 512 512">
<defs><linearGradient id="sea" x2="0" y2="1"><stop stop-color="{track.dark}"/><stop offset="1" stop-color="{track.light}"/></linearGradient></defs>
<path fill="{track.dark}" d="M0 0h512v512H0z"/>
<circle cx="323" cy="171" r="89" fill="{track.light}"/>
<path fill="url(#sea)" d="M0 222 97 195 181 264 255 233 348 301 512 216V512H0Z"/>
<path fill="none" stroke="{track.light}" stroke-width="2" opacity=".7" d="M22 336h201m39 2h208M110 361h294M52 387h238m26 0h106"/>
<path fill="none" stroke="{track.light}" opacity=".7" d="M24 24h464v464H24z"/>
</svg>''', encoding="utf-8")


def connect_bus():
    flags = Gio.DBusConnectionFlags.AUTHENTICATION_CLIENT | Gio.DBusConnectionFlags.MESSAGE_BUS_CONNECTION
    return Gio.DBusConnection.new_for_address_sync(BUS, flags, None, None)


def call(bus, name, path, interface, method, sig="()", args=()):
    return bus.call_sync(name, path, interface, method, GLib.Variant(sig, args), None,
                         Gio.DBusCallFlags.NO_AUTO_START, 6000, None).unpack()


def control(bus, verb, sig="()", args=()):
    return call(bus, CONTROL, CONTROL_PATH, CONTROL, verb, sig, args)


def name_request(bus, name, acquire):
    verb, sig, args = ("RequestName", "(su)", (name, 4)) if acquire else ("ReleaseName", "(s)", (name,))
    result, = call(bus, "org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", verb, sig, args)
    require(result == 1, f"could not {verb} {name} (reply {result}); is the fixture already running?")


class Player:
    def __init__(self, session, interfaces):
        self.session = session
        self.bus = connect_bus()
        self.online = False
        self.last_method = None
        self.events = 0
        self.index = 0
        self.mode = "ready"
        self.playback = "Playing" if self.session.key == "atlas" else "Paused"
        self.anchor = 0
        self.since = time.monotonic()
        self.extra = {"Volume": 0.8, "Rate": 1.0}
        for interface in interfaces:
            self.bus.register_object(MPRIS_PATH, interface, self.method, self.get, self.set)

    @property
    def track(self):
        return self.session.tracks[self.index]

    @property
    def track_id(self):
        return f"/org/codezero/StyleXMedia/{self.session.key}/Track{self.index}"

    @property
    def length(self):
        return 0 if self.mode in ("live", "no-metadata") else self.track.length * MICRO

    @property
    def position(self):
        elapsed = int((time.monotonic() - self.since) * MICRO) if self.playback == "Playing" else 0
        return min(self.anchor + elapsed, self.length) if self.length else self.anchor + elapsed

    @property
    def playable(self):
        return self.mode != "restricted"

    @property
    def seekable(self):
        return self.playable and self.length > 0

    def metadata(self):
        values = {"mpris:trackid": GLib.Variant("o", self.track_id)}
        if self.mode != "no-metadata":
            values.update({"xesam:title": GLib.Variant("s", self.track.title if self.mode != "live" else f"{self.session.name} Live"),
                           "xesam:artist": GLib.Variant("as", [self.session.artist]),
                           "xesam:album": GLib.Variant("s", self.session.album)})
            if self.mode != "no-art":
                values["mpris:artUrl"] = GLib.Variant("s", self.track.file("svg").as_uri())
            if self.length:
                values.update({"mpris:length": GLib.Variant("x", self.length),
                               "xesam:url": GLib.Variant("s", self.track.file("wav").as_uri())})
        return values

    def player_value(self, prop):
        if prop == "Metadata":
            return self.metadata()
        if prop == "Position":
            return self.position
        if prop in self.extra:
            return self.extra[prop]
        if prop in ("CanGoNext", "CanGoPrevious", "CanPlay", "CanPause"):
            return self.playable
        return {"PlaybackStatus": self.playback, "MinimumRate": 1.0, "MaximumRate": 1.0,
                "CanSeek": self.seekable, "CanControl": True}[prop]

    def get(self, _bus, _sender, _path, interface, prop):
        if interface == PLAYER:
            return GLib.Variant(PLAYER_PROPS[prop], self.player_value(prop))
        values = {"CanQuit": False, "CanRaise": False, "HasTrackList": False, "Identity": self.session.name,
                  "DesktopEntry": self.session.app_id, "SupportedUriSchemes": [], "SupportedMimeTypes": []}
        return GLib.Variant(ROOT_PROPS[prop], values[prop])

    def set(self, _bus, _sender, _path, _interface, prop, wrapped):
        value = wrapped.unpack()
        if not self.playable or (prop == "Volume" and (not math.isfinite(value) or value < 0)):
            return False
        if prop == "Rate" and value != 1.0:
            return False
        self.extra[prop] = value
        self.changed(prop)
        return True

    def changed(self, *props):
        values = {prop: GLib.Variant(PLAYER_PROPS[prop], self.player_value(prop)) for prop in props}
        self.bus.emit_signal(None, MPRIS_PATH, PROPERTIES, "PropertiesChanged",
                             GLib.Variant("(sa{sv}as)", (PLAYER, values, [])))

    def jump(self, position):
        self.anchor = min(max(0, position), self.length)
        self.since = time.monotonic()
        self.bus.emit_signal(None, MPRIS_PATH, PLAYER, "Seeked", GLib.Variant("(x)", (self.anchor,)))

    def method(self, _bus, _sender, _path, interface, verb, parameters, invocation):
        if interface != PLAYER or verb == "OpenUri":
            invocation.return_dbus_error("org.freedesktop.DBus.Error.NotSupported", "not a fixture capability")
            return
        self.last_method = verb
        self.events += 1
        args = parameters.unpack()
        if self.playable and verb in ("Play", "Pause", "PlayPause", "Stop"):
            self.anchor = 0 if verb == "Stop" else self.position
            self.since = time.monotonic()
            if verb == "PlayPause":
                self.playback = "Paused" if self.playback == "Playing" else "Playing"
            else:
                self.playback = {"Play": "Playing", "Pause": "Paused", "Stop": "Stopped"}[verb]
            self.changed("PlaybackStatus")
        elif self.playable and verb in ("Next", "Previous"):
            self.index = (self.index + (1 if verb == "Next" else -1)) % len(self.session.tracks)
            self.anchor, self.since = 0, time.monotonic()
            self.changed("Metadata")
        elif self.seekable and verb == "Seek":
            self.jump(self.position + args[0])
        elif self.seekable and verb == "SetPosition" and args[0] == self.track_id and 0 <= args[1] <= self.length:
            self.jump(args[1])
        invocation.return_value(None)

    def state(self, mode):
        if mode == "offline":
            if self.online:
                name_request(self.bus, self.session.bus_name, acquire=False)
                self.online = False
            return
        if mode == "ready":
            self.index = 0
            self.extra["Volume"] = 0.8
        if mode in ("playing", "paused"):
            self.anchor = self.position
            if self.mode == "restricted":
                self.mode = "ready"
        else:
            self.mode = mode
            self.anchor = 0
        playing = mode in ("playing", "live", "no-metadata") or (mode == "ready" and self.session.key == "atlas")
        self.playback = "Playing" if playing else "Paused"
        self.since = time.monotonic()
        if self.online:
            self.changed(*DYNAMIC, *self.extra)
            if mode not in ("playing", "paused") and self.seekable:
                self.jump(0)
        else:
            name_request(self.bus, self.session.bus_name, acquire=True)
            self.online = True

    def snapshot(self):
        return {"online": self.online, "mode": self.mode, "playback": self.playback, "track": self.track.stem,
                "position": round(self.position / MICRO, 3), "can_seek": self.seekable,
                "volume": self.extra["Volume"], "last_method": self.last_method, "events": self.events}


def pulse_json(kind):
    return json.loads(command("pactl", f"--server={PULSE}", "--format=json", "list", kind))


def lab_sink():
    sink = next((row for row in pulse_json("sinks") if row["name"] == SINK), None)
    require(sink is not None, f"private PipeWire sink {SINK} is missing")
    return sink["index"]


def stream_rows():
    apps = {session.app_id: key for key, session in SESSIONS.items()}
    return {apps[app]: row for row in pulse_json("sink-inputs")
            if (app := row["properties"].get("application.id")) in apps}


class AudioStream:
    def __init__(self, session):
        pcm = samples(session.frequency, 48000)
        self.proc = subprocess.Popen([
            "pacat", f"--server={PULSE}", f"--device={SINK}", "--playback", "--raw", "--format=s16le",
            "--rate=48000", "--channels=1", f"--client-name={session.name}", f"--stream-name={session.album}",
            f"--property=application.id={session.app_id}", f"--property=application.icon_name={session.icon}",
            "--property=media.role=music",
        ], stdin=subprocess.PIPE)

        def feed():
            try:
                while self.proc.poll() is None:
                    self.proc.stdin.write(pcm)
            except BrokenPipeError:
                pass

        self.thread = threading.Thread(target=feed, daemon=True)
        self.thread.start()

    def close(self):
        self.proc.terminate()
        try:
            self.proc.wait(timeout=2)
        except subprocess.TimeoutExpired:
            self.proc.kill()
            self.proc.wait()
        self.thread.join()
        try:
            self.proc.stdin.close()
        except BrokenPipeError:
            pass


def serve():
    loop = GLib.MainLoop()
    bus = connect_bus()
    bus.connect("closed", lambda *_: loop.quit())
    name_request(bus, CONTROL, acquire=True)
    write_assets()
    node = Gio.DBusNodeInfo.new_for_xml(MPRIS_XML)
    players = {key: Player(session, node.interfaces) for key, session in SESSIONS.items()}
    audio = {}

    def end(*_args):
        loop.quit()
        return GLib.SOURCE_REMOVE

    def handle(_bus, _sender, _path, _interface, verb, params, invocation):
        try:
            if verb == "Status":
                status = {key: player.snapshot() | {"audio": key in audio and audio[key].proc.poll() is None}
                          for key, player in players.items()}
                invocation.return_value(GLib.Variant("(s)", (json.dumps(status),)))
                return
            if verb == "Stop":
                GLib.idle_add(end)
            elif verb == "State":
                key, mode = params.unpack()
                require(key in players and mode in MODES, "invalid player or fixture state")
                players[key].state(mode)
            elif verb == "Audio":
                key, action = params.unpack()
                require(key in (*players, "both") and action in ("on", "off"), "invalid app or audio action")
                if action == "on":
                    lab_sink()
                for target in players if key == "both" else (key,):
                    if target in audio and (action == "off" or audio[target].proc.poll() is not None):
                        audio.pop(target).close()
                    if action == "on" and target not in audio:
                        audio[target] = AudioStream(SESSIONS[target])
            invocation.return_value(None)
        except (ProbeError, GLib.Error, OSError, ValueError, subprocess.SubprocessError) as error:
            invocation.return_dbus_error(CONTROL + ".Error", str(error))

    control_node = Gio.DBusNodeInfo.new_for_xml(CONTROL_XML)
    bus.register_object(CONTROL_PATH, control_node.interfaces[0], handle)
    try:
        for player in players.values():
            player.state("ready")
        for sig in (signal.SIGINT, signal.SIGTERM):
            GLib.unix_signal_add(GLib.PRIORITY_DEFAULT, sig, end)
        print("Style-X media fixture ready: cz_atlas (playing), cz_beacon (paused).", flush=True)
        loop.run()
    finally:
        for stream in audio.values():
            stream.close()
        for player in players.values():
            if not player.bus.is_closed():
                player.bus.close_sync(None)
        if not bus.is_closed():
            bus.close_sync(None)


def playerctl(key, *args):
    return command("playerctl", "--player", SESSIONS[key].player, *args)


def check(bus, audio, shell_root):
    def state(key, mode):
        control(bus, "State", "(ss)", (key, mode))

    def prop(key, name):
        return call(bus, SESSIONS[key].bus_name, MPRIS_PATH, PROPERTIES, "Get", "(ss)", (PLAYER, name))[0]

    try:
        for key in SESSIONS:
            state(key, "ready")
        listed = command("playerctl", "--list-all").splitlines()
        require(all(session.player in listed for session in SESSIONS.values()), f"missing players: {listed}")
        for key, session in SESSIONS.items():
            track = session.tracks[0]
            wanted = "|".join((track.title, session.artist, session.album))
            require(playerctl(key, "metadata", "--format", "{{title}}|{{artist}}|{{album}}") == wanted,
                    f"{key}: title/artist/album not on MPRIS")
            for field, ext in (("mpris:artUrl", "svg"), ("xesam:url", "wav")):
                require(track.file(ext).is_file() and playerctl(key, "metadata", field) == track.file(ext).as_uri(),
                        f"{key}: missing local {field}")
            require(track.file("lrc").read_text(encoding="utf-8").startswith("[00:00.00]"), f"{key}: missing timed lyrics")

        require(playerctl("atlas", "status") == "Playing" and playerctl("beacon", "status") == "Paused",
                "wrong independent initial playback states")
        playerctl("atlas", "pause")
        playerctl("beacon", "play-pause")
        require(playerctl("atlas", "status") == "Paused" and playerctl("beacon", "status") == "Playing",
                "transport was not independent")
        seeks = []
        sub = bus.signal_subscribe(SESSIONS["atlas"].bus_name, PLAYER, "Seeked", MPRIS_PATH, None,
                                   Gio.DBusSignalFlags.NONE, lambda *_args: seeks.append(_args[5].unpack()[0]))
        try:
            playerctl("atlas", "position", "12")
            call(bus, SESSIONS["atlas"].bus_name, MPRIS_PATH, PLAYER, "Seek", "(x)", (4 * MICRO,))
            context = GLib.MainContext.default()
            deadline = time.monotonic() + 2
            while len(seeks) < 2 and time.monotonic() < deadline:
                while context.iteration(False):
                    pass
                if len(seeks) < 2:
                    time.sleep(0.02)
            require(seeks == [12 * MICRO, 16 * MICRO] and abs(float(playerctl("atlas", "position")) - 16) < 0.1,
                    f"wrong seek position/events: {seeks}")
        finally:
            bus.signal_unsubscribe(sub)
        playerctl("atlas", "next")
        require(playerctl("atlas", "metadata", "title") == SESSIONS["atlas"].tracks[1].title
                and float(playerctl("atlas", "position")) < 0.1, "atlas Next did not change track/reset time")
        playerctl("atlas", "previous")
        require(playerctl("atlas", "metadata", "title") == SESSIONS["atlas"].tracks[0].title,
                "atlas Previous did not restore initial track")
        require(SESSIONS["atlas"].tracks[1].file("lrc").read_bytes() == b"", "expected an explicit empty lyric fixture")

        state("beacon", "no-metadata")
        require(set(prop("beacon", "Metadata")) == {"mpris:trackid"}, "no-metadata still sends track details")
        state("beacon", "no-art")
        require("mpris:artUrl" not in prop("beacon", "Metadata"), "no-art still sends a cover")
        state("beacon", "restricted")
        require(not any(prop("beacon", name) for name in ("CanSeek", "CanGoNext", "CanGoPrevious", "CanPlay", "CanPause")),
                "restricted player still advertises transport")
        state("beacon", "live")
        require(not prop("beacon", "CanSeek") and "mpris:length" not in prop("beacon", "Metadata"),
                "live player advertises a seekable timeline")
        state("beacon", "offline")
        require(SESSIONS["beacon"].player not in command("playerctl", "--list-all").splitlines(), "offline player still listed")
        state("beacon", "ready")

        if audio:
            index = lab_sink()
            deadline = time.monotonic() + 3
            while True:
                streams = stream_rows()
                if all(key in streams and streams[key]["sink"] == index and not streams[key]["corked"] for key in SESSIONS):
                    break
                require(time.monotonic() < deadline, "expected two running app streams on the private Lab sink; use audio on")
                time.sleep(0.08)
        if shell_root:
            for key in ("beacon", "atlas"):
                expected = SESSIONS[key].bus_name
                deadline = time.monotonic() + 3
                while command("qs", "-p", shell_root, "ipc", "call", "mpris", "select", SESSIONS[key].player) != expected:
                    require(time.monotonic() < deadline, f"the live shell did not select {expected}")
                    time.sleep(0.08)
    finally:
        for key in SESSIONS:
            state(key, "ready")
    print("PASS: independent MPRIS sessions, metadata/local assets, transport and Seeked, missing media/capabilities and removal"
          + (", private audio streams" if audio else "") + (", shell IPC selection" if shell_root else ""))


def pointer(x, y, wheel=0):
    require(command("hyprctl", "dispatch", f"hl.dsp.cursor.move({{x={x}, y={y}}})") == "ok", "cursor move failed")
    # v1 virtual pointer button + frame, scoped to the Lab's Wayland socket.
    interface = b"zwlr_virtual_pointer_manager_v1\0"
    wire_name = struct.pack("=I", len(interface)) + interface + b"\0" * (-len(interface) % 4)
    with socket.socket(socket.AF_UNIX) as peer:
        peer.settimeout(2)
        peer.connect(str(RUNTIME / WAYLAND))
        with peer.makefile("rb") as incoming:
            def send(obj, opcode, payload=b""):
                peer.sendall(struct.pack("=II", obj, ((8 + len(payload)) << 16) | opcode) + payload)

            def ints(obj, opcode, *args):
                send(obj, opcode, struct.pack(f"={len(args)}I", *args))

            def sync(callback):
                ints(1, 0, callback)
                found = False
                while True:
                    header = incoming.read(8)
                    require(len(header) == 8, "Lab Wayland connection closed")
                    obj, word = struct.unpack("=II", header)
                    opcode = word & 0xffff
                    payload = incoming.read((word >> 16) - 8)
                    require((obj, opcode) != (1, 0), f"Lab Wayland protocol error: {payload!r}")
                    if (obj, opcode) == (callback, 0):
                        return found
                    if (obj, opcode) == (2, 0) and payload[8:].startswith(interface):
                        send(2, 0, payload[:4] + wire_name + struct.pack("=II", 1, 4))
                        ints(4, 0, 0, 5)  # null seat, new pointer object
                        found = True

            ints(1, 1, 2)  # display.get_registry
            require(sync(3), "Lab compositor does not expose a virtual pointer")
            tick = int(time.monotonic() * 1000) & 0xffffffff
            if wheel:
                send(5, 3, struct.pack("=IIi", tick, 0, wheel * 256))  # vertical axis, wl_fixed
                ints(5, 4)
            else:
                for pressed in (1, 0):
                    ints(5, 2, tick, 272, pressed)  # BTN_LEFT
                    ints(5, 4)
            sync(6)


def capture(name, output):
    require(re.fullmatch(r"[A-Za-z0-9_-][A-Za-z0-9._-]*\.png", name), "capture requires a plain PNG filename")
    ASSETS.mkdir(mode=0o700, exist_ok=True)
    image = subprocess.run(["grim", "-o", output, "-"], capture_output=True, check=True, timeout=6).stdout
    path = ASSETS / name
    with path.open("xb") as dest:
        dest.write(image)
    print(path)


def layers(namespace, output):
    tree = json.loads(command("hyprctl", "-j", "layers"))
    found = {monitor: [row for group in tree[monitor]["levels"].values() for row in group
                       if namespace is None or row["namespace"] == namespace]
             for monitor in OUTPUTS if monitor in tree and (output is None or monitor == output)}
    require(output is None or output in found, f"nested output {output} not found")
    require(namespace is None or any(found.values()), f"no mapped layer with namespace {namespace}")
    print(json.dumps(found, indent=2))


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    cli = parser.add_subparsers(dest="verb", required=True)
    cli.add_parser("start", help="run the fixture in the foreground")
    cli.add_parser("stop", help="stop just the fixture and its app audio")
    cli.add_parser("status", help="show exposed sessions, position, last method, and event count")
    state = cli.add_parser("state", help="set one session's fixture profile")
    state.add_argument("player", choices=SESSIONS)
    state.add_argument("mode", choices=MODES)
    audio = cli.add_parser("audio", help="toggle individual app audio or show private mixer stream data")
    audio.add_argument("action", choices=("on", "off", "status"))
    audio.add_argument("player", nargs="?", choices=(*SESSIONS, "both"), default="both")
    sanity = cli.add_parser("check", help="exercise transport; reset both players to ready afterward")
    sanity.add_argument("--audio", action="store_true", help="require both app audio streams to be running")
    sanity.add_argument("--shell-root", choices=SHELL_ROOTS, help="also require the live shell to select both MPRIS players")
    shot = cli.add_parser("capture", help="save a nested-output PNG without overwriting an existing capture")
    shot.add_argument("name")
    shot.add_argument("--output", choices=OUTPUTS, default=OUTPUTS[0])
    press = cli.add_parser("click", help="send a real left-click in nested global logical coordinates")
    press.add_argument("x", type=int)
    press.add_argument("y", type=int)
    scroll = cli.add_parser("scroll", help="scroll in nested global logical coordinates")
    scroll.add_argument("x", type=int)
    scroll.add_argument("y", type=int)
    scroll.add_argument("amount", type=int)
    mapped = cli.add_parser("layers", help="list nested layers, optionally requiring a namespace to be mapped")
    mapped.add_argument("namespace", nargs="?")
    mapped.add_argument("--output", choices=OUTPUTS)
    args = parser.parse_args()
    require_lab()

    if args.verb == "capture":
        capture(args.name, args.output)
        return
    if args.verb in ("click", "scroll"):
        pointer(args.x, args.y, getattr(args, "amount", 0))
        return
    if args.verb == "layers":
        layers(args.namespace, args.output)
        return
    if args.verb == "audio" and args.action == "status":
        rows = stream_rows()
        print(json.dumps({key: {k: row[k] for k in ("index", "sink", "corked", "mute", "volume")}
                          for key, row in rows.items() if args.player in (key, "both")}, indent=2))
        return

    global Gio, GLib
    try:
        import gi
        gi.require_version("Gio", "2.0")
        from gi.repository import Gio, GLib
    except ImportError as error:
        raise ProbeError("the Lab's /usr/bin/python3 needs PyGObject and Gio 2.0") from error

    try:
        if args.verb == "start":
            serve()
            return
        bus = connect_bus()
        if args.verb == "check":
            check(bus, args.audio, args.shell_root)
        elif args.verb == "state":
            control(bus, "State", "(ss)", (args.player, args.mode))
        elif args.verb == "audio":
            control(bus, "Audio", "(ss)", (args.player, args.action))
        elif args.verb == "status":
            data, = control(bus, "Status")
            print(json.dumps(json.loads(data), indent=2))
        else:
            control(bus, "Stop")
    except GLib.Error as error:
        raise ProbeError(str(error)) from error


if __name__ == "__main__":
    try:
        main()
    except (ProbeError, OSError, ValueError, subprocess.SubprocessError) as error:
        sys.exit(f"style-x-media: {error}")
