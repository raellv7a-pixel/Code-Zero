#!/usr/bin/env python3
"""Exercise the unprivileged boot probe against disposable ESP and EFI fixtures."""
import importlib.util
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch
from types import SimpleNamespace


PORT = Path(__file__).resolve().parents[2] / "ryoku/shell/quickshell/inir/port"
SPEC = importlib.util.spec_from_file_location("gaming_boot", PORT / "gaming-boot-status.py")
EAC = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(EAC)
PART = "edae1b0e-3c92-4960-adc5-2941af3f14d0"
FIRMWARE = f"Boot1234* CachyOS EAC\tHD(1,GPT,{PART},0x800,0xff)/\\EFI\\cachyos-eac\\systemd-bootx64.efi"


class GamingBoot(unittest.TestCase):
    def setUp(self):
        directory = self.enterContext(TemporaryDirectory())
        self.esp = Path(directory) / "esp"
        self.efi = Path(directory) / "efi"
        self.efi.mkdir()
        self.entry = self.esp / "loader/entries/cachyos-eac.conf"
        self.entry.parent.mkdir(parents=True)
        self.entry.touch()
        self.replies = {"pacman": "linux-cachyos-eac", "bootctl": str(self.esp),
                        "findmnt": "/dev/test", "lsblk": PART, "efibootmgr": FIRMWARE,
                        "CanRebootToBootLoaderEntry": 's "yes"',
                        "BootLoaderEntries": 'as 1 "cachyos-eac.conf"'}
        self.enterContext(patch.object(EAC, "EFI", self.efi))
        self.enterContext(patch.object(EAC, "query", side_effect=self.query))
        self.enterContext(patch.object(EAC.os, "access", return_value=True))
        self.uname = self.enterContext(patch.object(EAC.os, "uname", return_value=SimpleNamespace(release="7.3-cachyos")))

    def query(self, command, *args):
        return self.replies.get(args[-1] if command == "busctl" else command, "")

    def test_systemd_boot_requires_installed_package_and_entry(self):
        self.assertEqual(EAC.status()["availability"], "ready")
        self.entry.unlink()
        self.assertEqual(EAC.status()["availability"], "unavailable")
        self.replies["pacman"] = ""
        self.assertEqual(EAC.status()["availability"], "unsupported")

    def test_firmware_entry_must_target_this_esp(self):
        loader = self.esp / EAC.SEPARATE_LOADER
        loader.parent.mkdir(parents=True)
        loader.touch()
        self.replies["CanRebootToBootLoaderEntry"] = 's "na"'
        self.assertEqual(EAC.status()["availability"], "ready")
        self.replies["lsblk"] = "42ae1b0e-3c92-4960-adc5-2941af3f14d0"
        self.assertEqual(EAC.status()["availability"], "unavailable")

    def test_private_esp_uses_public_metadata(self):
        with patch.object(Path, "stat", side_effect=PermissionError):
            self.assertEqual(EAC.status()["availability"], "ready")
            self.replies["efibootmgr"] = ""
            self.assertEqual(EAC.status()["availability"], "ready")
            self.replies["BootLoaderEntries"] = 'as 1 "other-cachyos-eac.conf"'
            self.assertEqual(EAC.status()["availability"], "unavailable")

    def test_active_requires_eac_kernel_and_selected_entry(self):
        var = self.efi / EAC.LOADER_SELECTED
        var.write_bytes(bytes(4) + "cachyos-eac.conf\0".encode("utf-16-le"))
        self.assertFalse(EAC.status()["active"])
        self.uname.return_value.release = "7.3-cachyos-eac"
        self.assertTrue(EAC.status()["active"])
        var.write_bytes(bytes(4) + "cachyos-normal.conf\0".encode("utf-16-le"))
        self.assertFalse(EAC.status()["active"])

    def test_unmounted_esp_and_missing_authorizer_are_not_offered(self):
        self.replies["findmnt"] = ""
        self.assertEqual(EAC.status()["availability"], "unavailable")
        self.replies["findmnt"] = "/dev/test"
        with patch.object(EAC.os, "access", side_effect=lambda path, mode: path != "/usr/bin/pkexec"):
            self.assertEqual(EAC.status()["availability"], "unavailable")


if __name__ == "__main__":
    unittest.main()
