"""Read the CachyOS EAC boot state, without authorization or writes to EFI."""

import json
import os
from pathlib import Path
import re
import stat
import subprocess

ENTRY = "cachyos-eac.conf"
EFI = Path("/sys/firmware/efi/efivars")
LOADER_SELECTED = "LoaderEntrySelected-4a67b082-0a4c-41cf-b6c7-440b29bb8c4f"
SEPARATE_LOADER = "EFI/cachyos-eac/systemd-bootx64.efi"
LOGIN1 = ("busctl", "--system", "--timeout=2s")
MANAGER = ("org.freedesktop.login1", "/org/freedesktop/login1", "org.freedesktop.login1.Manager")


def query(command, *args):
    try:
        result = subprocess.run((f"/usr/bin/{command}", *args), stdout=subprocess.PIPE,
                                stderr=subprocess.DEVNULL, text=True, errors="replace",
                                timeout=3, env={**os.environ, "LC_ALL": "C"})
    except (OSError, subprocess.TimeoutExpired):
        return ""
    return result.stdout.strip() if result.returncode == 0 else ""


def path_type(path, predicate):
    try:
        return predicate(path.stat().st_mode)
    except PermissionError:
        return None
    except OSError:
        return False


def selected_eac_entry():
    try:
        data = (EFI / LOADER_SELECTED).read_bytes()
        # efivarfs prefixes each variable with four bytes of attributes.
        return data[4:].decode("utf-16-le").rstrip("\0") == ENTRY
    except (OSError, UnicodeError):
        return False


def has_eac_firmware_entry(device):
    part = query("lsblk", "-no", "PARTUUID", device)
    if not re.fullmatch(r"[\da-f]{8}-(?:[\da-f]{4}-){3}[\da-f]{12}", part, re.I):
        return False
    # Match the official label, loader path and partition, not just the label.
    loader = "\\" + SEPARATE_LOADER.replace("/", "\\")
    return any(re.match(r"^Boot[0-9a-f]{4}\*? CachyOS EAC\t", line, re.I)
               and f",GPT,{part},".lower() in line.lower() and loader.lower() in line.lower()
               for line in query("efibootmgr").splitlines())


def boot_entry_available():
    esp_path = query("bootctl", "--print-esp-path")
    if not esp_path.startswith("/"):
        return False
    device = query("findmnt", "-nro", "SOURCE", "--mountpoint", esp_path)
    if not device:
        return False
    esp = Path(esp_path)
    entry = path_type(esp / "loader/entries" / ENTRY, stat.S_ISREG)
    if entry is False:
        return False
    separate = path_type(esp / "EFI/cachyos-eac", stat.S_ISDIR)
    # Limine, rEFInd and GRUB use a dedicated firmware entry. On a root-only
    # ESP the firmware entry is observable, but eac-setup must check its files.
    if separate is not False:
        loader = path_type(esp / SEPARATE_LOADER, stat.S_ISREG)
        if loader is not False and has_eac_firmware_entry(device):
            return True
        if separate is True:
            return False
    # With systemd-boot, logind can expose the entry even if /boot is private.
    if entry is None:
        entries = query(*LOGIN1, "get-property", *MANAGER, "BootLoaderEntries")
        if f'"{ENTRY}"' not in entries:
            return False
    return query(*LOGIN1, "call", *MANAGER, "CanRebootToBootLoaderEntry") in ('s "yes"', 's "challenge"')


def status():
    kernel = os.uname().release
    active = kernel.endswith("-cachyos-eac") and selected_eac_entry()
    availability = "unsupported"
    if query("pacman", "-Qq", "--", "linux-cachyos-eac") == "linux-cachyos-eac":
        available = (os.access("/usr/bin/eac-setup", os.X_OK) and os.access("/usr/bin/pkexec", os.X_OK)
                     and boot_entry_available())
        availability = "ready" if available else "unavailable"
    return {"kernel": kernel, "active": active, "availability": availability}


if __name__ == "__main__":
    print(json.dumps(status()))
