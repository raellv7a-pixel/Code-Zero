#!/usr/bin/env python3
"""Probe an assembled Style-X Weather singleton without using the live session or internet."""

import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile


CONFIG = '''
import QtQuick
QtObject {
    property bool ready: true
    property QtObject options: QtObject {
        property QtObject weather: QtObject {
            property bool enable: true
            property bool enableGPS: false
            property bool hideLocation: false
            property bool useUSCS: false
            property int fetchInterval: 10
            property string city: "Berlin"
            property real manualLat: 52.52
            property real manualLon: 13.41
        }
    }
}
'''

SHELL = '''
import QtQuick
import Quickshell
import qs.modules.common
import qs.services

ShellRoot {
    id: root
    property int phase: 0
    property double initialUpdate: 0

    function require(ok, message) {
        if (ok) return
        console.error("WEATHER_PROBE_FAILED:", message)
        Qt.exit(1)
    }

    Component.onCompleted: {
        root.require(Network.effectiveConnectivity === "limited" && !Network.online, "network fixture")
        root.require(!Weather.refineOpenMeteoData({ current: { temperature_2m: null } })
                     && !Weather.hasData && Weather.data.temp === "--°C", "missing temperature became weather")
    }

    Timer {
        interval: 50; running: true; repeat: true
        onTriggered: {
            if (!Weather.hasData) return
            if (root.phase === 0) {
                root.require(Weather.data.temp === "0°C" && Weather.data.uv === "" && Weather.data.humidity === "", "real zero and missing metrics")
                root.require(Weather.data.hourly.length === 2 && Weather.data.hourly[0].label === "03:00"
                             && Weather.data.hourly[0].temp === "0°" && Weather.data.hourly[0].isNight,
                             "only upcoming real hourly slots in the forecast location")
                root.require(Weather.data.forecast.length === 2 && Weather.data.forecast[0].lo === "-1°C"
                             && !Weather.stale, "forecast should not be stale on limited connectivity")
                root.initialUpdate = Weather.lastUpdated
                root.phase = 1
                Weather.forceRefresh()
            } else if (root.phase === 1 && Weather.lastUpdated > root.initialUpdate) {
                root.phase = 2
                Config.options.weather.useUSCS = true
            } else if (root.phase === 2 && Weather.data.temp === "32°F") {
                root.phase = 3
                Config.options.weather.city = "Warsaw"
                Config.options.weather.manualLat = 52.23
                Config.options.weather.manualLon = 21.01
            } else if (root.phase === 3 && Weather.data.temp === "44°F") {
                root.require(Weather.visibleCity === "Warsaw" && !Weather.stale, "configured location not refreshed")
                console.info("WEATHER_PROBE_OK")
                Qt.quit()
            }
        }
    }
}
'''

# Drive the actual Process/StdioCollector route: wttr returns a JSON error,
# and the Open-Meteo endpoint returns local-clock forecasts with one null slot.
CURL = '''
import json
import sys
from urllib.parse import parse_qs, urlparse

url = urlparse(sys.argv[-1])
if url.hostname == "api.open-meteo.com":
    query = parse_qs(url.query)
    lat, lon = float(query["latitude"][0]), float(query["longitude"][0])
    assert (lat, lon) in ((52.52, 13.41), (52.23, 21.01))
    imperial = query["temperature_unit"] == ["fahrenheit"]
    value = (44 if lat == 52.23 else 32) if imperial else 0
    print(json.dumps({
        "current_units": {"temperature_2m": "°F" if imperial else "°C"},
        "current": {"temperature_2m": value, "weather_code": 0, "is_day": 0, "time": "2026-01-01T03:15"},
        "hourly": {"time": ["2026-01-01T02:00", "2026-01-01T03:00", "2026-01-01T04:00", "2026-01-01T05:00"],
                   "temperature_2m": [value, value, None, value + 1], "weather_code": [0, 0, 0, 2], "is_day": [0, 0, 0, 0]},
        "daily": {"time": ["2026-01-01", "2026-01-02", "2026-01-03"], "weather_code": [0, 1, 0],
                  "temperature_2m_max": [value + 2, None, value + 3], "temperature_2m_min": [value - 1, None, value - 1]},
    }))
else:
    assert url.hostname in ("wttr.in", "air-quality-api.open-meteo.com")
    print('{"error": true}')
'''


def singleton(module_dir, name, body):
    with (module_dir / "qmldir").open("a", encoding="utf-8") as descriptor:
        descriptor.write(f"singleton {name} 1.0 {name}.qml\n")
    (module_dir / f"{name}.qml").write_text("pragma Singleton\n" + body, encoding="utf-8")


def main(payload):
    qs = shutil.which("qs")
    if not qs:
        raise SystemExit("Quickshell (qs) is required")
    with tempfile.TemporaryDirectory(prefix="style-x-weather-") as tmp:
        directory = Path(tmp)
        common = directory / "modules/common"
        services = directory / "services"
        common.mkdir(parents=True)
        services.mkdir()
        (directory / "qmldir").write_text("module qs\n")
        (common / "qmldir").write_text("module qs.modules.common\n")
        (services / "qmldir").write_text("module qs.services\nsingleton Weather 1.0 Weather.qml\n")
        shutil.copyfile(payload / "services/Weather.qml", services / "Weather.qml")
        singleton(common, "Config", CONFIG)
        singleton(common, "Directories", '''import QtQuick
import Quickshell
QtObject { property string weatherCachePath: Quickshell.env("HOME") + "/weather.json" }
''')
        singleton(services, "Network", '''import QtQuick
QtObject {
    readonly property string effectiveConnectivity: "limited"
    readonly property bool online: effectiveConnectivity === "full" || effectiveConnectivity === "unknown"
}
''')
        singleton(services, "Translation", '''import QtQuick
QtObject {
    readonly property string languageCode: "en"
    readonly property var locale: Qt.locale("en_US")
    function tr(source) { return source }
}
''')
        curl = directory / "curl"
        curl.write_text(f"#!{sys.executable}\n" + CURL, encoding="utf-8")
        curl.chmod(0o700)
        (directory / "shell.qml").write_text(SHELL, encoding="utf-8")
        result = subprocess.run([qs, "--no-color", "-p", tmp], cwd=tmp, env={
            "HOME": tmp, "XDG_CACHE_HOME": tmp, "XDG_CONFIG_HOME": tmp, "XDG_DATA_HOME": tmp,
            "XDG_STATE_HOME": tmp, "XDG_RUNTIME_DIR": tmp, "QT_QPA_PLATFORM": "offscreen",
            "PATH": tmp, "LANG": "C.UTF-8",
        }, text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=10)
        if result.returncode or "WEATHER_PROBE_OK" not in result.stdout or "WEATHER_PROBE_FAILED" in result.stdout:
            raise SystemExit(result.stdout or f"qs exited {result.returncode}")
        print("Weather probe: limited connectivity, hourly/daily forecasts, retry, unit and location passed")


if __name__ == "__main__":
    if len(sys.argv) != 2:
        raise SystemExit(f"usage: {sys.argv[0]} ASSEMBLED_STYLE_X_PAYLOAD")
    try:
        main(Path(sys.argv[1]))
    except subprocess.TimeoutExpired as error:
        raise SystemExit(f"Weather probe timed out:\n{error.stdout or ''}") from None
