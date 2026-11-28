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
    property double cachedUpdate: 0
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
                if (!Weather.airQuality.available) return
                root.require(Weather.airQuality.aqi === "14" && Weather.airQuality.scale === "EAQI", "air quality source was not normalized")
                root.require(Weather.data.temp === "0°C" && Weather.data.uv === "" && Weather.data.humidity === "", "real zero and missing metrics")
                root.require(Weather.data.hourly.length === 8 && Weather.data.hourly[0].label === "03:00"
                             && Weather.data.hourly[0].temp === "0°" && Weather.data.hourly[0].isNight,
                             "legacy consumers lost the upcoming readings")
                root.require(Weather.data.forecast.length === 7 && Weather.data.forecast[0].lo === "-1°C"
                             && !Weather.stale, "past day entered the legacy forecast")
                const forecast = Weather.data.island
                root.require(forecast.hours.length === 24 && forecast.hours[0].key === "2026-01-01T03:00"
                             && forecast.hours[0].temp === 0 && forecast.hours[0].chance === 0
                             && forecast.hours[1].temp === null && forecast.hours[1].chance === null
                             && forecast.hours[21].key === "2026-01-02T00:00",
                             "forecast lost a genuine zero, invented a missing sample, or wrapped in the system timezone")
                root.require(forecast.days.length === 7 && forecast.days[0].key === "2026-01-02"
                             && forecast.today.lowAt === 120 && forecast.today.highAt === 300
                             && forecast.today.precip === "0 mm" && forecast.time.offset === 3600
                             && forecast.time.sunrise === 430 && forecast.daylight === false
                             && forecast.pressureTrend === "rising", "daily range, precipitation, solar clock, or pressure")
                root.initialUpdate = Weather.lastUpdated
                root.phase = 1
                Weather.forceRefresh()
            } else if (root.phase === 1 && Weather.lastUpdated > root.initialUpdate) {
                root.phase = 2
                Config.options.weather.useUSCS = true
            } else if (root.phase === 2 && Weather.data.temp === "32°F") {
                root.require(Weather.data.island.hours[0].feels === 30
                             && Math.abs(Weather.data.island.windKmh - 32.18688) < 0.001, "enhanced imperial readings")
                root.phase = 3
                Config.options.weather.city = "Warsaw"
                Config.options.weather.manualLat = 52.23
                Config.options.weather.manualLon = 21.01
            } else if (root.phase === 3 && Weather.data.temp === "44°F") {
                root.require(Weather.visibleCity === "Warsaw" && !Weather.stale, "configured location not refreshed")
                root.cachedUpdate = Weather.lastUpdated
                root.phase = 4
                Config.options.weather.city = "Unavailable"
                Config.options.weather.manualLat = 40.71
                Config.options.weather.manualLon = -74
            } else if (root.phase === 4 && Weather.refreshFailed && !Weather.loading) {
                root.require(Weather.lastUpdated === root.cachedUpdate && Weather.visibleCity === "Warsaw",
                             "failed refresh discarded the stored location or its forecast")
                root.phase = 5
                Config.options.weather.city = "Fallback"
                Config.options.weather.manualLat = 48.85
                Config.options.weather.manualLon = 2.35
            } else if (root.phase === 5 && Weather.visibleCity === "Fallback") {
                const forecast = Weather.data.island
                root.require(!Weather.refreshFailed && forecast.provider === "wttr.in"
                             && forecast.hours.length === 8 && forecast.hours[0].minuteOfDay === 360
                             && forecast.hours[0].temp === 37 && forecast.time.offset === null
                             && forecast.today.chance === 0, "fallback lost real three-hour readings or invented a clock")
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
from datetime import datetime, timedelta
import json
import sys
from urllib.parse import parse_qs, urlparse

url = urlparse(sys.argv[-1])
if url.hostname == "api.open-meteo.com":
    query = parse_qs(url.query)
    lat, lon = float(query["latitude"][0]), float(query["longitude"][0])
    if lat in (40.71, 48.85):
        sys.exit(22)
    assert (lat, lon) in ((52.52, 13.41), (52.23, 21.01))
    assert query["forecast_days"] == ["8"] and query["past_days"] == ["1"]
    assert "apparent_temperature" in query["hourly"][0] and "precipitation_sum" in query["daily"][0]
    imperial = query["temperature_unit"] == ["fahrenheit"]
    value = (44 if lat == 52.23 else 32) if imperial else 0
    epoch = datetime(2026, 1, 1)
    times = [(epoch + timedelta(hours=i)).isoformat(timespec="minutes") for i in range(48)]
    dates = [(epoch + timedelta(days=i)).date().isoformat() for i in range(-1, 8)]
    temps = [value, value, value - 1, value, None, value + 2] + [value + 1] * 42
    print(json.dumps({
        "utc_offset_seconds": 3600,
        "current_units": {"temperature_2m": "°F" if imperial else "°C"},
        "current": {"temperature_2m": value, "wind_speed_10m": 20 if imperial else 32,
                    "weather_code": 0, "is_day": 0, "time": "2026-01-01T03:15"},
        "hourly": {"time": times, "temperature_2m": temps, "weather_code": [0] * 48,
                   "is_day": [0] * 48, "apparent_temperature": [value - 2] * 48,
                   "precipitation_probability": [0, 0, 0, 0, None, 80] + [10] * 42,
                   "pressure_msl": [1000, 1000, 1000, 1002] + [1002] * 44},
        "daily": {"time": dates, "weather_code": [0] * 9, "temperature_2m_max": [value + 2] * 9,
                  "temperature_2m_min": [value - 1] * 9, "precipitation_sum": [0] * 9,
                  "sunrise": [date + "T07:10" for date in dates], "sunset": [date + "T16:30" for date in dates]},
    }))
elif url.hostname == "wttr.in" and url.path == "/48.85,2.35":
    hours = [{"time": str(hour * 100), "tempF": "37", "weatherCode": "113", "chanceofrain": "0"}
             for hour in range(0, 24, 3)]
    print(json.dumps({"current_condition": [{"temp_F": "37", "weatherCode": "113",
                                            "localObsDateTime": "2026-01-01 03:15 AM"}],
                      "weather": [{"date": "2026-01-01", "maxtempF": "38", "mintempF": "35", "hourly": hours,
                                   "astronomy": [{"sunrise": "07:10 AM", "sunset": "04:30 PM"}]}]}))
elif url.hostname == "air-quality-api.open-meteo.com":
    print(json.dumps({"current": {"european_aqi": 14, "us_aqi": 34}}))
else:
    assert url.hostname == "wttr.in"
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
        shutil.copyfile(payload / "services/IslandForecast.js", services / "IslandForecast.js")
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
        }, text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=12)
        if result.returncode or "WEATHER_PROBE_OK" not in result.stdout or "WEATHER_PROBE_FAILED" in result.stdout:
            raise SystemExit(result.stdout or f"qs exited {result.returncode}")
        print("Weather probe: 24 civil slots, seven days, solar clock, air quality, units, failed refresh cache, and wttr.in fallback passed")


if __name__ == "__main__":
    if len(sys.argv) != 2:
        raise SystemExit(f"usage: {sys.argv[0]} ASSEMBLED_STYLE_X_PAYLOAD")
    try:
        main(Path(sys.argv[1]))
    except subprocess.TimeoutExpired as error:
        raise SystemExit(f"Weather probe timed out:\n{error.stdout or ''}") from None
