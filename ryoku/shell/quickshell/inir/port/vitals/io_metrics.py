"""Linux storage and network samples; subprocesses and mount stats are slow-path only.

SMART values are last-known UDisks2 data, when its daemon is already running.
We never start it, request a SMART refresh, or read hwmon attributes that can
wake a drive. No cached SMART data means no temperature, health or wear.
"""

import ipaddress
import json
import math
import os
from pathlib import Path
import re
import shutil
import socket
import stat
import subprocess


_SECTOR_BYTES = 512  # Kernel block counters use this even on 4K-native drives.
_MOUNT_ESCAPE = re.compile(r"\\(040|011|012|134)")
_REMOTE_FS = {"9p", "afs", "autofs", "ceph", "cifs", "coda", "ncpfs", "nfs", "nfs4",
              "smb3", "smbfs", "virtiofs"}
_LINK_STATES = {"unknown", "notpresent", "down", "lowerlayerdown", "testing", "dormant", "up"}
_LINK_DOWN = {"notpresent", "down", "lowerlayerdown"}
_UDISKS = "org.freedesktop.UDisks2"


def _text(path):
    try:
        return path.read_text(encoding="utf-8", errors="surrogateescape").strip()
    except OSError:
        return ""


def _entries(path):
    try:
        return list(path.iterdir())
    except OSError:
        return []


def _uint(value, base=10):
    try:
        value = int(value, base)
        return value if value >= 0 else None
    except ValueError:
        return None


def _json(text):
    try:
        return json.loads(text)
    except ValueError:
        return None


def _deltas(previous, now, identity, values, scales=None):
    if previous is None or previous[1] != identity:
        return (None,) * len(values)
    elapsed = now - previous[0]
    if not math.isfinite(elapsed) or elapsed <= 0:
        return (None,) * len(values)
    rates = []
    for index, (old, new) in enumerate(zip(previous[2], values)):
        scale = scales[index] if scales is not None else 1
        rate = (new - old) * scale / elapsed if new >= old else None
        rates.append(rate if rate is not None and math.isfinite(rate) else None)
    return rates


def _disk_kind(path, real):
    if re.fullmatch(r"nvme\d+n\d+", path.name):
        return "nvme"
    if re.fullmatch(r"mmcblk\d+", path.name):
        return "mmc"
    if _text(path / "device/type") == "5":
        return "optical"
    if any(re.fullmatch(r"usb\d+", part) for part in real.parts):
        return "usb"
    if any(re.fullmatch(r"virtio\d+", part) for part in real.parts):
        return "virtual"
    return {"0": "ssd", "1": "hdd"}.get(_text(path / "queue/rotational"), "unknown")


def _nvme_temperature(block):
    controller = block / "device"
    pci = controller / "device"
    # The hwmon read submits an NVMe command. Leave runtime-suspended drives alone.
    if _text(pci / "power/runtime_status") != "active" or _text(pci / "power_state") != "D0":
        return None
    for monitor in _entries(controller):
        if not monitor.name.startswith("hwmon") or _text(monitor / "name") != "nvme":
            continue
        try:
            return int(_text(monitor / "temp1_input")) / 1000
        except ValueError:
            continue
    return None


def _block_inventory(root):
    disks, identities, edges, by_dev = {}, {}, {}, {}
    for path in sorted(_entries(root)):
        dev = _text(path / "dev")
        if not dev:
            continue
        try:
            real = path.resolve(strict=True)
        except (OSError, RuntimeError):
            continue
        by_dev[dev] = path.name
        if (path / "partition").exists():
            edges[path.name] = [real.parent.name]
            continue
        slaves = _entries(path / "slaves")
        if slaves:
            edges[path.name] = [slave.name for slave in slaves]
            continue
        # Native NVMe multipath exposes its namespace under virtual/nvme-subsystem.
        nvme = re.fullmatch(r"nvme\d+n\d+", path.name)
        if not nvme and (not (path / "device").exists() or "virtual" in real.parts):
            continue
        if re.fullmatch(r"(?:mmcblk\d+(?:boot\d+|rpmb)|nvme\d+c\d+n\d+)", path.name):
            continue
        sectors = _uint(_text(path / "size"))
        identities[path.name] = _text(path / "diskseq") or dev
        disks[path.name] = {
            "id": path.name,
            "name": _text(path / "device/model") or _text(path / "device/name") or path.name,
            "kind": _disk_kind(path, real),
            "capacity": sectors * _SECTOR_BYTES if sectors is not None else None,
            "mounts": [], "temp": None, "health": None, "wear": None,
        }
    return disks, identities, edges, by_dev


def _physical_owners(device, disks, edges):
    seen, owners, pending = set(), set(), [device]
    while pending:
        device = pending.pop()
        if device in seen:
            continue
        seen.add(device)
        if device in disks:
            owners.add(device)
        else:
            pending.extend(edges.get(device, ()))
    return owners


def _unescape_mount(value):
    return _MOUNT_ESCAPE.sub(lambda match: chr(int(match[1], 8)), value)


def _mountinfo(text):
    for line in text.splitlines():
        record, separator, filesystem = line.partition(" - ")
        before, after = record.split(), filesystem.split()
        if separator and len(before) >= 6 and len(after) >= 3:
            yield before[0], before[2], _unescape_mount(before[4]), after[0], _unescape_mount(after[1])


def _source_block(source, by_dev):
    if not source.startswith("/dev/"):
        return None
    try:
        attrs = os.stat(source)
    except OSError:
        # A sandbox can expose /sys without the matching device nodes.
        name = source.removeprefix("/dev/")
        return name if name in by_dev.values() else None
    if stat.S_ISBLK(attrs.st_mode):
        return by_dev.get(f"{os.major(attrs.st_rdev)}:{os.minor(attrs.st_rdev)}")
    return None


def _mount_bytes(path, mount_id, proc):
    # Pin the mount and check its ID before asking for stats: a bind, overmount
    # or unmount race must not report another filesystem (possibly remote).
    try:
        fd = os.open(path, os.O_PATH | os.O_NOFOLLOW | os.O_CLOEXEC)
        try:
            info = _text(proc / "self/fdinfo" / str(fd))
            if not re.search(rf"^mnt_id:\s+{re.escape(mount_id)}$", info, re.MULTILINE):
                return None, None, None
            stats = os.fstatvfs(fd)
        finally:
            os.close(fd)
    except OSError:
        return None, None, None
    units = stats.f_frsize or stats.f_bsize
    return stats.f_blocks * units, (stats.f_blocks - stats.f_bfree) * units, stats.f_bavail * units


def _attach_mounts(disks, edges, by_dev, proc, sys):
    mounts = list(_mountinfo(_text(proc / "self/mountinfo")))
    remote_paths = {path.rstrip("/") for _, _, path, fs, _ in mounts
                    if fs in _REMOTE_FS or fs.startswith("fuse.")}
    btrfs_groups = {}
    if any(fs == "btrfs" for _, _, _, fs, _ in mounts):
        for fs in _entries(sys / "fs/btrfs"):
            group = {device.name for device in _entries(fs / "devices")}
            for device in group:
                btrfs_groups[device] = group
    for mount_id, dev, path, fs, source in sorted(mounts, key=lambda row: row[2]):
        if any(path == parent or path.startswith(parent + "/") for parent in remote_paths):
            continue
        device = by_dev.get(dev)
        if device is None and fs in {"btrfs", "fuseblk"}:
            device = _source_block(source, by_dev)
        if device is None:
            continue
        backing = btrfs_groups.get(device, (device,)) if fs == "btrfs" else (device,)
        owners = set().union(*(_physical_owners(member, disks, edges) for member in backing))
        if owners:
            total, used, available = _mount_bytes(path, mount_id, proc)
            row = {"id": mount_id, "path": path, "fs": fs, "total": total,
                   "used": used, "available": available}
            for disk in owners:
                disks[disk]["mounts"].append(row)


def _fields_uint(fields, indices):
    if len(fields) <= max(indices):
        return None
    values = tuple(_uint(fields[index]) for index in indices)
    return values if None not in values else None


def _net_counters(text):
    result = {}
    for line in text.splitlines():
        name, separator, values = line.rpartition(":")
        if separator and (counters := _fields_uint(values.split(), (0, 8))) is not None:
            result[name.strip()] = counters
    return result


def _primary_route(v4, v6, links):
    routes = []
    for line in v4.splitlines():
        fields = line.split()
        if len(fields) >= 8 and fields[1] == fields[7] == "00000000" and fields[0] in links:
            flags, metric = _uint(fields[3], 16), _uint(fields[6])
            if flags is not None and flags & 1 and not flags & 0x200 and metric is not None:
                routes.append((4, metric, fields[0]))
    for line in v6.splitlines():
        fields = line.split()
        if (len(fields) >= 10 and fields[0] == fields[2] == "0" * 32
                and fields[1] == fields[3] == "00" and fields[9] in links):
            flags, metric = _uint(fields[8], 16), _uint(fields[5], 16)
            if flags is not None and flags & 1 and not flags & 0x200 and metric is not None:
                routes.append((6, metric, fields[9]))
    return min(routes)[2] if routes else None


def _net_addresses(output):
    result = {}
    for link in output if isinstance(output, list) else ():
        name, index = link.get("ifname"), link.get("ifindex")
        if not name or not isinstance(index, int):
            continue
        addrs = [a for a in link.get("addr_info", ()) if a.get("local") and a.get("family") in {"inet", "inet6"}]
        addrs.sort(key=lambda addr: (addr.get("scope") != "global", addr["family"] != "inet"))
        result[name] = index, list(dict.fromkeys(addr["local"] for addr in addrs))
    return result


def _ip_address(value):
    try:
        return str(ipaddress.ip_address(value))
    except ValueError:
        return None


def _nm_devices(text):
    result, current = {}, None
    for line in text.splitlines():
        field, _, value = line.partition(":")
        value = value.strip()
        if field == "GENERAL.DEVICE":
            current = result.setdefault(value, {"type": "", "dns": []})
        elif current is not None and field == "GENERAL.TYPE":
            current["type"] = value
        elif current is not None and field.startswith(("IP4.DNS", "IP6.DNS")):
            if (address := _ip_address(value)) and address not in current["dns"]:
                current["dns"].append(address)
    return result


def _resolved_dns(text):
    links = {}
    for line in text.splitlines():
        if (match := re.fullmatch(r"Link (\d+) \(([^)]+)\):\s*(.+)", line)):
            addresses = [address for value in match[3].split() if (address := _ip_address(value))]
            links[match[2]] = int(match[1]), addresses
    return links


def _link_kind(path, nm_type):
    if nm_type in {"gsm", "cdma", "wwan"}:
        return "cellular"
    if nm_type == "wifi" or (path and ((path / "wireless").exists() or (path / "phy80211").exists())):
        return "wifi"
    if path:
        try:
            if "virtual" in path.resolve(strict=True).parts:
                return "virtual"
        except (OSError, RuntimeError):
            pass
        if (path / "device").exists() and _text(path / "type") == "1":
            return "ethernet"
    return "ethernet" if nm_type == "ethernet" else "unknown"


def _wireless_link(output):
    result = {}
    for line in output.splitlines():
        line = line.lstrip()
        if line.startswith("SSID: "):
            result["ssid"] = line[6:] or None
        elif (signal := re.fullmatch(r"signal: (-?\d+) dBm", line)):
            result["signal"] = int(signal[1])
        elif (rate := re.match(r"tx bitrate: (\d+(?:\.\d+)?) MBit/s(?:\s|$)", line)):
            speed = float(rate[1])
            if math.isfinite(speed) and speed > 0:
                result["speed"] = speed
    return result


def _wireless_signals(text):
    result = {}
    for line in text.splitlines():
        name, separator, rest = line.rpartition(":")
        fields = rest.split()
        if separator and len(fields) >= 3 and re.fullmatch(r"-\d+\.?", fields[2]):
            result[name.strip()] = int(fields[2].rstrip("."))
    return result


def _bus_dict(output):
    data = output.get("data") if isinstance(output, dict) else None
    return data[0] if isinstance(data, list) and len(data) == 1 and isinstance(data[0], dict) else {}


def _prop(properties, key):
    return properties.get(key, {}).get("data")


def _smart_summary(ata, nvme):
    if _prop(nvme, "SmartUpdated"):
        warnings = _prop(nvme, "SmartCriticalWarning")
        health = ("warning" if warnings else "ok") if isinstance(warnings, list) else None
        temperature = _prop(nvme, "SmartTemperature")
    elif _prop(ata, "SmartEnabled") and _prop(ata, "SmartUpdated"):
        failing = _prop(ata, "SmartFailing")
        health = ("failing" if failing else "ok") if isinstance(failing, bool) else None
        temperature = _prop(ata, "SmartTemperature")
    else:
        return {}
    return {"health": health, "temp": temperature - 273.15 if isinstance(temperature, (int, float))
            and math.isfinite(temperature) and temperature > 0 else None}


class IOMetrics:
    def __init__(self, proc=Path("/proc"), sys=Path("/sys")):
        self._proc = proc
        self._sys = sys
        self._block = sys / "class/block"
        self._net = sys / "class/net"
        self._env = {**os.environ, "LC_ALL": "C"}
        self._disks = None
        self._commands = {name: shutil.which(name) for name in ("ip", "nmcli", "iw", "busctl", "resolvectl")}
        self._disk_prev = {}
        self._link_prev = {}
        self._wear_cache = {}

    def _command(self, command, *args):
        executable = self._commands[command]
        if executable:
            try:
                return subprocess.run([executable, *args], stdin=subprocess.DEVNULL,
                                      stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                                      encoding="utf-8", errors="replace", check=True,
                                      timeout=1, env=self._env).stdout
            except (OSError, subprocess.SubprocessError):
                pass
        return ""

    def _bus_call(self, path, interface, method, *args):
        return _bus_dict(_json(self._command("busctl", "--system", "--json=short", "--auto-start=no",
                                            "--allow-interactive-authorization=no", "call", _UDISKS,
                                            path, interface, method, *args)))

    def _smart(self, disks, by_dev):
        wear_cache = {}
        objects = self._bus_call("/org/freedesktop/UDisks2", "org.freedesktop.DBus.ObjectManager",
                                 "GetManagedObjects") if disks else {}
        for interfaces in objects.values():
            block = interfaces.get(_UDISKS + ".Block", {})
            number = _prop(block, "DeviceNumber")
            if not isinstance(number, int):
                continue
            disk = disks.get(by_dev.get(f"{os.major(number)}:{os.minor(number)}"))
            drive_path = _prop(block, "Drive")
            if disk is None or not drive_path:
                continue
            drive = objects.get(drive_path, {})
            ata = drive.get(_UDISKS + ".Drive.Ata", {})
            nvme = drive.get(_UDISKS + ".NVMe.Controller", {})
            disk.update(_smart_summary(ata, nvme))
            updated = _prop(nvme, "SmartUpdated")
            if updated:
                key = drive_path, updated
                if key in self._wear_cache:
                    wear_cache[key] = self._wear_cache[key]
                if key not in wear_cache:
                    attrs = self._bus_call(drive_path, _UDISKS + ".NVMe.Controller",
                                           "SmartGetAttributes", "a{sv}", "0")
                    used = _prop(attrs, "percent_used")
                    wear_cache[key] = used / 100 if isinstance(used, int) and 0 <= used <= 255 else None
                disk["wear"] = wear_cache[key]
        self._wear_cache = wear_cache

    def _refresh_disk_details(self, edges, by_dev):
        _attach_mounts(self._disks, edges, by_dev, self._proc, self._sys)
        self._smart(self._disks, by_dev)
        for name, disk in self._disks.items():
            if disk["kind"] == "nvme":
                temperature = _nvme_temperature(self._block / name)
                if temperature is not None:
                    disk["temp"] = temperature

    def _sample_disks(self, now):
        previous, current, rows = self._disk_prev, {}, []
        for name in self._disks:
            path = self._block / name
            identity = _text(path / "diskseq") or _text(path / "dev")
            if identity != self._disk_ids[name]:
                continue
            counts = _fields_uint(_text(path / "stat").split(), (2, 6, 9))
            read = write = busy = None
            if counts is not None:
                current[name] = now, identity, counts
                read, write, busy = _deltas(previous.get(name), now, identity, counts,
                                           (_SECTOR_BYTES, _SECTOR_BYTES, 1))
            rows.append((name, {"read": read, "write": write,
                                "busy": min(1.0, busy / 1000) if busy is not None else None}))
        self._disk_prev = current
        return rows

    def _link_inventory(self, proc_counters):
        try:
            namespace = {name: index for index, name in socket.if_nameindex()}
        except OSError:
            namespace = {}
        sys_names = {path.name for path in _entries(self._net)}
        links = {}
        for name in sorted(sys_names | proc_counters.keys() | namespace.keys()):
            if name == "lo":
                continue
            path = self._net / name if name in sys_names else None
            sys_index = _uint(_text(path / "ifindex")) if path is not None else None
            local_index = namespace.get(name)
            if sys_index is None or (local_index is not None and sys_index != local_index):
                path = None
            if path is not None and _text(path / "type") == "772":  # ARPHRD_LOOPBACK
                continue
            if local_index is None and name not in proc_counters and path is None:
                continue
            identifier = str(local_index or sys_index or name)
            if local_index is None and name not in proc_counters:
                identifier = f"sys:{identifier}:{name}"
            links[name] = path, identifier, local_index, sys_index
        self._links = links

    def _refresh_link_details(self):
        if not self._links:
            self._link_details = {}
            return
        addresses = _net_addresses(_json(self._command("ip", "-j", "address", "show")))
        nm_devices = _nm_devices(self._command("nmcli", "--wait", "1", "--terse", "--mode", "multiline",
                                               "--escape", "no", "--fields",
                                               "GENERAL.DEVICE,GENERAL.TYPE,IP4.DNS,IP6.DNS", "device", "show"))
        resolved = _resolved_dns(self._command("resolvectl", "--no-pager", "dns")) if any(
            local_index is not None and not (path is not None and nm_devices.get(name, {}).get("dns"))
            for name, (path, _, local_index, _) in self._links.items()
        ) else {}
        wifi_signals = _wireless_signals(_text(self._proc / "net/wireless"))
        details = {}
        for name, (path, _, local_index, sys_index) in self._links.items():
            nm_link = nm_devices.get(name, {}) if path is not None and local_index is not None else {}
            kind = _link_kind(path, nm_link.get("type"))
            speed = _uint(_text(path / "speed")) if path is not None and kind == "ethernet" else None
            address_index, ip = addresses.get(name, (None, None))
            dns = nm_link.get("dns") or None
            resolved_index, resolved_servers = resolved.get(name, (None, None))
            if dns is None and local_index == resolved_index:
                dns = resolved_servers
            wifi = {}
            if kind == "wifi" and path is not None and _text(path / "operstate") not in _LINK_DOWN:
                wifi = _wireless_link(self._command("iw", "dev", name, "link"))
                if wifi.get("ssid") is None and nm_link:
                    aps = self._command("nmcli", "--wait", "1", "--terse", "--escape", "no",
                                        "--fields", "IN-USE,SSID", "device", "wifi", "list",
                                        "--rescan", "no", "ifname", name)
                    wifi["ssid"] = next((line[2:] for line in aps.splitlines() if line.startswith("*:") and line[2:]), None)
                if wifi.get("signal") is None:
                    wifi["signal"] = wifi_signals.get(name)
            details[name] = {
                "kind": kind, "speed": wifi.get("speed") or speed or None,
                "ip": ip if address_index == (local_index or sys_index) else None, "dns": dns,
                "ssid": wifi.get("ssid"), "signal": wifi.get("signal"),
            }
        self._link_details = details

    def _sample_links(self, now, proc_counters):
        previous, current, rows = self._link_prev, {}, []
        for name, (path, identifier, local_index, sys_index) in self._links.items():
            if path is not None and _uint(_text(path / "ifindex")) != sys_index:
                continue
            state = _text(path / "operstate") if path is not None else ""
            counts = proc_counters.get(name)
            source = "proc"
            if counts is None and path is not None:
                received = _uint(_text(path / "statistics/rx_bytes"))
                sent = _uint(_text(path / "statistics/tx_bytes"))
                if received is not None and sent is not None:
                    counts = received, sent
                    source = "sys"
            elif counts is None and local_index is not None:
                try:
                    if socket.if_nametoindex(name) != local_index:
                        continue
                except OSError:
                    continue
            elif counts is None:
                continue
            received, sent = counts if counts is not None else (None, None)
            rx = tx = None
            if counts is not None:
                identity = identifier, source
                current[name] = now, identity, counts
                rx, tx = _deltas(previous.get(name), now, identity, counts)
            row = {"id": identifier, "name": name, "state": state if state in _LINK_STATES else "unknown",
                   "rx": rx, "tx": tx, "received": received, "sent": sent}
            rows.append(row)
        self._link_prev = current
        eligible = {row["name"] for row in rows if row["state"] not in _LINK_DOWN}
        primary = _primary_route(_text(self._proc / "net/route"), _text(self._proc / "net/ipv6_route"), eligible)
        for row in rows:
            row["primary"] = row["name"] == primary
        return rows

    def sample(self, now, slow):
        counters = _net_counters(_text(self._proc / "net/dev"))
        refresh = slow or self._disks is None
        if refresh:
            self._disks, self._disk_ids, edges, by_dev = _block_inventory(self._block)
            self._link_inventory(counters)
        disks = self._sample_disks(now)
        interfaces = self._sample_links(now, counters)
        if refresh:
            self._refresh_disk_details(edges, by_dev)
            self._refresh_link_details()
        for row in interfaces:
            row.update(self._link_details[row["name"]])
            if row["state"] in _LINK_DOWN:
                row.update(speed=None, ssid=None, signal=None)
        return {"disks": [self._disks[name] | rates for name, rates in disks], "interfaces": interfaces}
