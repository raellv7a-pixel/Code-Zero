"""Linux telemetry not already sampled by the shell's ResourceUsage service."""

import csv
import heapq
import json
import math
import os
import re
import shutil
import stat
import subprocess
import time
from dataclasses import dataclass
from pathlib import Path


_PROC = Path("/proc")
_SYS = Path("/sys")
_PCI_IDS = tuple(map(Path, ("/usr/share/hwdata/pci.ids", "/usr/share/misc/pci.ids", "/usr/share/pci.ids")))
_AMD_IDS = Path("/usr/share/libdrm/amdgpu.ids")
_ENV = {**os.environ, "LC_ALL": "C"}
_GPU_FIELDS = ("usage", "temp", "hotspot", "clock", "memoryClock", "watt", "used", "total",
               "fanRpm", "fanPercent", "thermalLimit")
_NVIDIA_FIELDS = {
    "usage": ("utilization.gpu", 100), "temp": ("temperature.gpu", 1),
    "clock": ("clocks.gr", 1), "memoryClock": ("clocks.mem", 1),
    "watt": ("power.draw", 1), "used": ("memory.used", 1), "total": ("memory.total", 1),
    "fanPercent": ("fan.speed", 1),
}


def _text(path):
    try:
        return path.read_text(encoding="utf-8", errors="replace").strip()
    except OSError:
        return ""


def _glob(path, pattern):
    try:
        return sorted(path.glob(pattern))
    except OSError:
        return []


def _resolve(path):
    try:
        return path.resolve(strict=True)
    except (OSError, RuntimeError):
        return None


def _integer(value):
    try:
        number = int(value)
        return number if number >= 0 else None
    except (TypeError, ValueError):
        return None


def _number(value, divisor=1):
    try:
        number = float(value) / divisor
        return number if math.isfinite(number) else None
    except (TypeError, ValueError, OverflowError):
        return None


def _read_number(path, divisor=1, *, signed=False):
    value = _number(_text(path), divisor)
    return value if value is not None and (signed or value >= 0) else None


def _command(*args, timeout=0.8):
    try:
        return subprocess.run(args, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                              encoding="utf-8", errors="replace", env=_ENV,
                              timeout=timeout, check=True).stdout
    except (OSError, subprocess.SubprocessError):
        return ""


def _cpu_info():
    output = _command("lscpu", "--json")
    fields = {}
    if output:
        try:
            fields = {row["field"].rstrip(":"): row["data"] for row in json.loads(output)["lscpu"]}
        except (KeyError, TypeError, ValueError):
            pass

    cpu = _SYS / "devices/system/cpu"
    siblings = [_text(path / "topology/core_cpus_list") or _text(path / "topology/thread_siblings_list")
                for path in _glob(cpu, "cpu[0-9]*") if re.fullmatch(r"cpu[0-9]+", path.name)]
    threads = _integer(fields.get("CPU(s)")) or len(siblings) or os.cpu_count()
    sockets = _integer(fields.get("Socket(s)"))
    cores_per_socket = _integer(fields.get("Core(s) per socket"))
    physical = len(set(siblings)) if len(siblings) == threads and all(siblings) else None
    if physical is None and sockets and cores_per_socket and threads and sockets * cores_per_socket <= threads:
        physical = sockets * cores_per_socket

    name = fields.get("Model name")
    if not name:
        for line in _text(_PROC / "cpuinfo").splitlines():
            field, _, value = line.partition(":")
            if field.strip() in {"model name", "Processor", "uarch"} and value.strip():
                name = value.strip()
                break

    policies = _glob(cpu / "cpufreq", "policy[0-9]*")

    def peak(attr, fallback):
        values = (_read_number(policy / attr, 1000) for policy in policies)
        best = max((value for value in values if value is not None and value > 0), default=None)
        advertised = _number(fields.get(fallback))
        return best if best is not None else advertised if advertised is not None and advertised > 0 else None

    return {"name": name or None, "physical": physical, "threads": threads,
            "base": peak("base_frequency", "CPU base MHz"),
            "max": peak("cpuinfo_max_freq", "CPU max MHz")}


def _load():
    fields = _text(_PROC / "loadavg").split()
    if len(fields) >= 4:
        load = [_number(value) for value in fields[:3]]
        running = _integer(fields[3].split("/", 1)[0])
        return load, running
    try:
        return [_number(value) for value in os.getloadavg()], None
    except OSError:
        return [None, None, None], None


def _pids():
    with os.scandir(_PROC) as entries:
        for entry in entries:
            if entry.name.isascii() and entry.name.isdecimal():
                yield entry.name


def _process_count():
    try:
        return sum(1 for _ in _pids())
    except OSError:
        return None


def top_memory():
    """The three largest visible process resident sets, including shared pages."""
    def resident_sets():
        for pid in _pids():
            try:
                with (_PROC / pid / "status").open(encoding="utf-8", errors="replace") as status:
                    name = None
                    for line in status:
                        if line.startswith("Name:\t"):
                            name = line.partition("\t")[2].rstrip("\n")
                        elif line.startswith("VmRSS:"):
                            fields = line.split()
                            rss = _integer(fields[1]) if len(fields) == 3 and fields[2] == "kB" else None
                            if name and rss:
                                yield -rss, int(pid), name
                            break
            except OSError:
                continue

    try:
        return [{"name": name, "rss": -rss * 1024} for rss, _, name in heapq.nsmallest(3, resident_sets())]
    except OSError:
        return []


def _package_power_sources():
    powercap = _SYS / "class/powercap"
    packages = {}
    for driver in ("intel-rapl", "amd-rapl", "intel-rapl-mmio"):
        # Use the zone name, not the directory index, to exclude psys and subdomains.
        zones = _glob(powercap / driver, f"{driver}:*") or _glob(powercap, f"{driver}:*")
        for zone in zones:
            name = _text(zone / "name")
            if re.fullmatch(r"package-[0-9]+", name):
                packages.setdefault(name, []).append((zone, _integer(_text(zone / "max_energy_range_uj"))))
    direct = [item for item in _glob(_SYS / "class/hwmon", "hwmon*") if _text(item / "name") == "fam15h_power"]
    return packages, direct


def _zram_device(name):
    if re.fullmatch(r"/dev/zram[0-9]+", name):
        return True
    # Swap may be activated through a different block-device node or symlink.
    path = re.sub(r"\\([0-7]{3})", lambda match: chr(int(match[1], 8)), name)
    try:
        info = os.stat(path)
    except (OSError, ValueError):
        return False
    if not stat.S_ISBLK(info.st_mode):
        return False
    node = _resolve(_SYS / "dev/block" / f"{os.major(info.st_rdev)}:{os.minor(info.st_rdev)}")
    return node is not None and re.fullmatch(r"zram[0-9]+", node.name) is not None


def _zram():
    lines = _text(_PROC / "swaps").splitlines()
    used = total = 0
    if lines and lines[0].split() == ["Filename", "Type", "Size", "Used", "Priority"]:
        for line in lines[1:]:
            fields = line.rsplit(maxsplit=4)
            if len(fields) not in {4, 5}:
                return {"used": None, "total": None}
            if len(fields) == 4 or fields[1] != "partition" or not _zram_device(fields[0]):
                continue
            size, in_use = map(_integer, fields[2:4])
            if size is None or in_use is None or in_use > size:
                return {"used": None, "total": None}
            total += size
            used += in_use
        return {"used": used * 1024, "total": total * 1024}
    return {"used": None, "total": None}


def _uptime():
    fields = _text(_PROC / "uptime").split(maxsplit=1)
    uptime = _number(fields[0]) if fields else None
    if uptime is not None and uptime >= 0:
        return uptime
    try:
        return _number(time.clock_gettime(time.CLOCK_BOOTTIME))
    except (AttributeError, OSError):
        return None


def _pci_names(ids):
    if not ids:
        return {}
    for path in _PCI_IDS:
        try:
            names = {}
            vendor = vendor_name = ""
            with path.open(encoding="utf-8", errors="replace") as pci_ids:
                for line in pci_ids:
                    row = re.fullmatch(r"([0-9a-f]{4})\s+(.+)", line.rstrip("\n"))
                    if row:
                        vendor, vendor_name = row.groups()
                        continue
                    if line.startswith("C "):
                        break
                    row = re.fullmatch(r"\t([0-9a-f]{4})\s+(.+)", line.rstrip("\n"))
                    if row and (vendor, row[1]) in ids:
                        names[vendor, row[1]] = f"{vendor_name} {row[2]}"
                        if len(names) == len(ids):
                            break
            return names
        except OSError:
            continue
    return {}


def _amd_names(ids):
    if not ids:
        return {}
    names = {}
    for line in _text(_AMD_IDS).splitlines():
        match = re.fullmatch(r"([0-9a-f]{4}),\s*([0-9a-f]{2}),\s*(\S.*)", line, re.I)
        if match and (key := (match[1].lower(), match[2].lower())) in ids:
            names[key] = match[3]
    return names


@dataclass(frozen=True)
class _Gpu:
    path: Path
    pci: Path | None
    card: Path | None
    name: str
    driver: str | None

    @property
    def id(self):
        return str(self.pci or self.path)

    def active(self):
        paths = (self.path, self.pci) if self.pci and self.pci != self.path else (self.path,)
        for path in paths:
            status = _text(path / "power/runtime_status")
            if status not in {"", "active", "unsupported"}:
                return False
            if path == self.pci:
                state = _text(path / "power_state")
                if (state and state != "D0") or (status != "active" and state != "D0"):
                    return False
        return True


def _gpus(primary, pci_names, amd_names):
    pci_devices, amd_devices = {}, {}
    for device in _glob(_SYS / "bus/pci/devices", "*"):
        if not re.fullmatch(r"0x03[0-9a-f]{4}", _text(device / "class")):
            continue
        path = _resolve(device)
        if path:
            pci_devices[path] = tuple(_text(device / key).removeprefix("0x") for key in ("vendor", "device"))
            if pci_devices[path][0] == "1002":
                amd_devices[path] = pci_devices[path][1], _text(device / "revision").removeprefix("0x").lower()
    new_ids = set(pci_devices.values()) - pci_names.keys()
    if new_ids:
        names = _pci_names(new_ids)
        pci_names.update({key: names.get(key) for key in new_ids})
    new_amd_ids = set(amd_devices.values()) - amd_names.keys()
    if new_amd_ids:
        names = _amd_names(new_amd_ids)
        amd_names.update({key: names.get(key) for key in new_amd_ids})

    devices = {}
    for card in _glob(_SYS / "class/drm", "card[0-9]*"):
        if not re.fullmatch(r"card[0-9]+", card.name):
            continue
        path = _resolve(card / "device")
        if path:
            pci = next((item for item in (path, *path.parents) if item in pci_devices), None)
            key = pci or path
            if key not in devices or str(path) == primary:
                devices[key] = (path, pci, card)
    for pci in pci_devices:
        devices.setdefault(pci, (pci, pci, None))
    for path, pci, card in sorted(devices.values(), key=lambda row: row[1] or row[0]):
        driver_link = _resolve(path / "driver")
        if driver_link is None and pci is not None:
            driver_link = _resolve(pci / "driver")
        driver = driver_link.name if driver_link else None
        if driver in {"simple-framebuffer", "efi-framebuffer", "vesa-framebuffer", "vkms"}:
            continue
        if pci:
            ids = pci_devices[pci]
            name = amd_names.get(amd_devices.get(pci)) or pci_names.get(ids) or (
                f"PCI {ids[0]}:{ids[1]}" if all(ids) else f"PCI {pci.name}")
        else:
            name = f"{driver} ({card.name})" if driver else f"DRM {card.name}"
        yield _Gpu(path, pci, card, name, driver)


def _gpu_hwmon(gpu):
    sensors = {}
    for hwmon in _glob(gpu.path / "hwmon", "hwmon*"):
        core = hotspot = None
        for path in _glob(hwmon, "temp[0-9]*_input"):
            label = _text(path.with_name(path.name.removesuffix("_input") + "_label")).lower()
            if label in {"junction", "hotspot", "hot spot", "gpu hotspot", "gpu junction"}:
                hotspot = hotspot or path
            if label == "edge" or (core is None and label in {"", "gpu", "gpu core", "core"}):
                core = path
        limit = hotspot or core
        if limit:
            sensors.setdefault("thermalLimit", limit.with_name(limit.name.removesuffix("_input") + "_crit"))
        if core:
            sensors.setdefault("temp", core)
        if hotspot:
            sensors.setdefault("hotspot", hotspot)
        attrs = {"watt": ("power1_average", "power1_input"),
                 "fanRpm": ("fan1_input",), "fanPercent": ("pwm1",)}
        if gpu.driver == "amdgpu":
            attrs.update(clock=("freq1_input",), memoryClock=("freq2_input",))
        for key, files in attrs.items():
            for name in files:
                path = hwmon / name
                try:
                    if path.is_file():
                        sensors.setdefault(key, path)
                        break
                except OSError:
                    continue
    return sensors


def _dpm_clock(path):
    match = re.search(r"^\s*(?:[0-9]+|S):\s*([0-9.]+)\s*MHz\s*\*\s*$", _text(path), re.I | re.M)
    return _number(match[1]) if match else None


def _gpu_values(gpu, sensors, standard, *, details=False):
    result = {}
    for key, divisor in (("hotspot", 1000), ("thermalLimit", 1000), ("fanRpm", 1), ("fanPercent", 1)):
        if key in sensors:
            result[key] = _read_number(sensors[key], divisor, signed=key == "hotspot")
    if result.get("fanPercent") is not None:
        scale = _read_number(sensors["fanPercent"].with_name("pwm1_max")) or 255
        result["fanPercent"] = min(100, result["fanPercent"] * 100 / scale)
    if standard:
        for key, attr in (("used", "mem_info_vram_used"), ("total", "mem_info_vram_total")):
            result[key] = _integer(_text(gpu.path / attr))
        busy = _read_number(gpu.path / "gpu_busy_percent", 100)
        result["usage"] = min(busy, 1) if busy is not None else None
        if "temp" in sensors:
            result["temp"] = _read_number(sensors["temp"], 1000, signed=True)
    if not (standard or details):
        return result
    for key, divisor in (("watt", 1_000_000), ("clock", 1_000_000), ("memoryClock", 1_000_000)):
        if key in sensors:
            result[key] = _read_number(sensors[key], divisor)
    if gpu.driver == "amdgpu":
        for key, attr in (("clock", "pp_dpm_sclk"), ("memoryClock", "pp_dpm_mclk")):
            if result.get(key) is None:
                result[key] = _dpm_clock(gpu.path / attr)
    elif gpu.driver == "i915" and gpu.card:
        result["clock"] = _read_number(gpu.card / "gt/gt0/rps_act_freq_mhz")
        if result["clock"] is None:
            result["clock"] = _read_number(gpu.card / "gt_act_freq_mhz")
    elif gpu.driver == "xe":
        result["clock"] = _read_number(gpu.path / "tile0/gt0/freq0/act_freq")
    return result


def _nvidia_values(command, gpu, keys):
    if not keys or not command or not gpu.pci or gpu.driver != "nvidia" or not gpu.active():
        return {}
    fields = ",".join(_NVIDIA_FIELDS[key][0] for key in keys)
    output = _command(command, f"--id={gpu.pci.name}", f"--query-gpu={fields}", "--format=csv,noheader,nounits")
    try:
        row = next(csv.reader(output.splitlines()), [])
    except csv.Error:
        return {}
    if len(row) != len(keys):
        return {}
    result = {}
    for key, raw in zip(keys, row):
        if key in {"used", "total"}:
            mib = _integer(raw)
            if mib is not None:
                result[key] = mib * 1024 * 1024
        else:
            value = _number(raw, _NVIDIA_FIELDS[key][1])
            if value is not None and (value >= 0 or key == "temp"):
                result[key] = min(value, 1 if key == "usage" else 100) if key in {"usage", "fanPercent"} else value
    return result


class HardwareMetrics:
    def __init__(self, primary=""):
        self.primary = primary
        self._cpu = None
        self._processes = None
        self._packages = {}
        self._direct_power = []
        self._previous_energy = {}
        self._gpus = []
        self._pci_names = {}
        self._amd_names = {}
        self._last_primary = None
        self._hwmons = {}
        self._nvidia = shutil.which("nvidia-smi")
        self._primary_fan = {}

    def _cpu_watt(self, now):
        previous, self._previous_energy = self._previous_energy, {}
        watts = []
        for sources in self._packages.values():
            watt = None
            for zone, counter_range in sources:
                watt = _read_number(zone / "power_uw", 1_000_000)
                if watt is not None:
                    break
                energy = _integer(_text(zone / "energy_uj"))
                if energy is None:
                    continue
                self._previous_energy[zone] = (now, energy)
                if zone in previous:
                    last, last_energy = previous[zone]
                    elapsed = now - last
                    delta = energy - last_energy
                    if delta < 0 and counter_range and energy < counter_range and last_energy < counter_range:
                        delta += counter_range
                    if 0 < elapsed <= 10 and delta >= 0:
                        watt = delta / (elapsed * 1_000_000)
                break
            if watt is not None and math.isfinite(watt):
                watts.append(watt)
        if watts and len(watts) == len(self._packages):
            return sum(watts)
        direct = [_read_number(hwmon / "power1_input", 1_000_000) for hwmon in self._direct_power]
        if direct and None not in direct:
            return sum(direct)
        return None

    def _gpu_samples(self, refresh, monitor):
        previous, self._primary_fan = self._primary_fan, {}
        for gpu in self._gpus:
            values = dict.fromkeys(_GPU_FIELDS)
            if monitor and gpu.active():
                if gpu.id not in self._hwmons:
                    self._hwmons[gpu.id] = _gpu_hwmon(gpu)
                # With detection pending, a DRM card may still become ResourceUsage's primary.
                primary = str(gpu.path) == self.primary
                standard = not primary and (bool(self.primary) or gpu.card is None)
                values.update(_gpu_values(gpu, self._hwmons[gpu.id], standard, details=primary and gpu.driver != "nvidia"))
                if self._nvidia and gpu.driver == "nvidia":
                    if standard:
                        keys = [key for key in _NVIDIA_FIELDS if values[key] is None]
                        values.update(_nvidia_values(self._nvidia, gpu, keys))
                    elif primary and values["fanPercent"] is None:
                        if refresh:
                            values.update(_nvidia_values(self._nvidia, gpu, ["fanPercent"]))
                        else:
                            values["fanPercent"] = previous.get(gpu.id)
                        self._primary_fan[gpu.id] = values["fanPercent"]
            yield {"id": gpu.id, "path": str(gpu.path), "name": gpu.name, "driver": gpu.driver, **values}

    def sample(self, now, slow, monitor_gpu=True):
        if self._cpu is None:
            self._cpu = _cpu_info()
            slow = True
        if slow:
            self._processes = _process_count()
            self._packages, self._direct_power = _package_power_sources()
        primary_changed = self.primary != self._last_primary
        if slow or primary_changed:
            self._gpus = list(_gpus(self.primary, self._pci_names, self._amd_names))
            self._last_primary = self.primary
            self._hwmons.clear()
        gpu_refresh = slow or primary_changed
        load, running = _load()
        return {
            "cpu": {**self._cpu, "load": load, "running": running, "processes": self._processes,
                    "watt": self._cpu_watt(now)},
            "gpus": list(self._gpu_samples(gpu_refresh, monitor_gpu)),
            "zram": _zram(),
            "uptime": _uptime(),
        }
