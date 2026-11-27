import json
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import hardware_metrics as hardware


class HardwareMetricsTest(unittest.TestCase):
    def setUp(self):
        root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.sys = root / "sys"
        self.proc = root / "proc"
        self.ids = root / "pci.ids"
        self.amd_ids = root / "amdgpu.ids"
        self.enterContext(patch.multiple(hardware, _SYS=self.sys, _PROC=self.proc, _PCI_IDS=(self.ids,), _AMD_IDS=self.amd_ids))
        self.enterContext(patch.object(hardware.shutil, "which", return_value="nvidia-smi"))
        self.enterContext(patch.object(hardware, "_command", side_effect=self.command))
        self.queries = []
        self.file(self.proc / "loadavg", "0.12 0.34 0.56 2/829 77\n")
        self.file(self.proc / "uptime", "120.50 616.07\n")
        self.file(self.proc / "swaps", "Filename Type Size Used Priority\n/dev/zram0 partition 1024 256 100\n"
                  "/dev/zram2 partition 2048 64 100\n/swapfile file 4096 512 -2\n")
        self.file(self.ids, "1002  AMD\n\t744c  Navi 31\n10de  NVIDIA\n\t2484  GA104\n")

    @staticmethod
    def file(path, contents):
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(contents, encoding="utf-8")

    def command(self, name, *args):
        if name == "lscpu":
            return json.dumps({"lscpu": [{"field": "Model name:", "data": "Fixture CPU"},
                                         {"field": "CPU(s):", "data": "4"},
                                         {"field": "CPU max MHz:", "data": "4200"}]})
        self.assertEqual(name, "nvidia-smi")
        self.queries.append((args[0], args[1]))
        fields = args[1].removeprefix("--query-gpu=").split(",")
        values = {"utilization.gpu": 37, "temperature.gpu": 44, "clocks.gr": 1980, "clocks.mem": 9501,
                  "power.draw": 21.7, "memory.used": 532, "memory.total": 8192, "fan.speed": 16}
        return ", ".join(str(values[field]) for field in fields)

    def gpu(self, card, slot, vendor, model, driver):
        device = self.sys / "devices/pci0000:00" / slot
        for attr, value in {"class": "0x030000", "vendor": vendor, "device": model,
                            "power/runtime_status": "active", "power_state": "D0"}.items():
            self.file(device / attr, value)
        pci_devices = self.sys / "bus/pci/devices"
        pci_devices.mkdir(parents=True, exist_ok=True)
        (pci_devices / slot).symlink_to(device)
        card = self.sys / "class/drm" / card
        card.mkdir(parents=True, exist_ok=True)
        (card / "device").symlink_to(device)
        driver_path = self.sys / "bus/pci/drivers" / driver
        driver_path.mkdir(parents=True, exist_ok=True)
        (device / "driver").symlink_to(driver_path)
        return device

    def test_primary_ownership_and_gpu_monitoring_gate(self):
        amd = self.gpu("card0", "0000:01:00.0", "0x1002", "0x744c", "amdgpu")
        nv = self.gpu("card1", "0000:02:00.0", "0x10de", "0x2484", "nvidia")
        self.file(amd / "gpu_busy_percent", "91")
        hwmon = amd / "hwmon/hwmon4"
        for attr, value in {"temp1_input": "55000", "temp1_label": "edge", "temp2_input": "65000",
                            "temp2_label": "junction", "temp2_crit": "110000", "pwm1": "125",
                            "pwm1_max": "250", "fan1_input": "900"}.items():
            self.file(hwmon / attr, value)
        metrics = hardware.HardwareMetrics(str(amd))
        primary, secondary = metrics.sample(1, True)["gpus"]
        self.assertEqual(primary["path"], str(amd))
        self.assertEqual(primary["name"], "AMD Navi 31")
        self.assertIsNone(primary["usage"])
        self.assertIsNone(primary["temp"])
        self.assertEqual(primary["hotspot"], 65)
        self.assertEqual(primary["thermalLimit"], 110)
        self.assertEqual(primary["fanRpm"], 900)
        self.assertEqual(primary["fanPercent"], 50)
        self.assertEqual(secondary["usage"], 0.37)
        self.assertEqual(secondary["used"], 532 * 1024**2)
        self.assertEqual(secondary["fanPercent"], 16)
        self.assertEqual([query[0] for query in self.queries], ["--id=0000:02:00.0"])

        self.file(nv / "power/runtime_status", "suspended")
        asleep = metrics.sample(3, False)["gpus"][1]
        self.assertEqual(asleep["id"], secondary["id"])
        self.assertIsNone(asleep["usage"])
        self.assertEqual(len(self.queries), 1)
        self.file(nv / "power/runtime_status", "active")
        disabled = metrics.sample(5, True, monitor_gpu=False)["gpus"]
        self.assertEqual([entry["name"] for entry in disabled], [primary["name"], secondary["name"]])
        self.assertTrue(all(entry[key] is None for entry in disabled for key in hardware._GPU_FIELDS))
        self.assertEqual(len(self.queries), 1)

    def test_nvidia_primary_queries_only_missing_extras_on_slow_tick(self):
        nv = self.gpu("card0", "0000:01:00.0", "0x10de", "0x2484", "nvidia")
        metrics = hardware.HardwareMetrics()
        self.assertIsNone(metrics.sample(1, False)["gpus"][0]["usage"])
        metrics.primary = str(nv)
        self.assertEqual(metrics.sample(3, False)["gpus"][0]["fanPercent"], 16)
        self.assertEqual(metrics.sample(4, False)["gpus"][0]["fanPercent"], 16)
        self.assertEqual(self.queries, [("--id=0000:01:00.0", "--query-gpu=fan.speed")])
        self.file(nv / "power_state", "D3cold")
        self.assertIsNone(metrics.sample(5, True)["gpus"][0]["fanPercent"])
        self.assertEqual(len(self.queries), 1)

    def test_amd_name_distinguishes_revisions_sharing_a_pci_id(self):
        gpu = self.gpu("card0", "0000:01:00.0", "0x1002", "0x744c", "amdgpu")
        self.file(gpu / "revision", "0xc8\n")
        self.file(self.amd_ids, "744C, C0, AMD Radeon RX 7900 XTX\n744C,\tC8,\tAMD Radeon RX 7900 XT\n")
        sample = hardware.HardwareMetrics().sample(1, True, False)
        self.assertEqual(sample["gpus"][0]["name"], "AMD Radeon RX 7900 XT")

    def test_secondary_amdgpu_sysfs_reports_only_named_sensors(self):
        primary = self.gpu("card0", "0000:01:00.0", "0x1002", "0x744c", "amdgpu")
        secondary = self.gpu("card1", "0000:03:00.0", "0x1002", "0x744c", "amdgpu")
        attrs = {"gpu_busy_percent": "44", "mem_info_vram_used": "131072",
                 "mem_info_vram_total": "1048576", "pp_dpm_sclk": "0: 300Mhz\n1: 2182Mhz *\n",
                 "hwmon/hwmon2/freq2_input": "1200000000", "hwmon/hwmon2/power1_average": "68500000",
                 "hwmon/hwmon2/temp1_label": "mem", "hwmon/hwmon2/temp1_input": "62000"}
        for attr, value in attrs.items():
            self.file(secondary / attr, value)
        metrics = hardware.HardwareMetrics(str(primary))
        gpu = metrics.sample(1, True)["gpus"][1]
        self.assertEqual((gpu["usage"], gpu["used"], gpu["total"]), (0.44, 131072, 1048576))
        self.assertEqual((gpu["clock"], gpu["memoryClock"], gpu["watt"]), (2182, 1200, 68.5))
        self.assertIsNone(gpu["temp"])
        self.assertIsNone(gpu["hotspot"])
        self.assertIsNone(gpu["fanRpm"])
        self.assertFalse(self.queries)

    def test_cpu_package_delta_wrap_and_proc_units(self):
        cpu = self.sys / "devices/system/cpu"
        for index in range(4):
            siblings = "0-1" if index < 2 else "2-3"
            self.file(cpu / f"cpu{index}/topology/core_cpus_list", siblings)
        self.file(cpu / "cpufreq/policy0/base_frequency", "2900000")
        zone = self.sys / "class/powercap/intel-rapl/intel-rapl:0"
        self.file(zone / "name", "package-0")
        self.file(zone / "energy_uj", "96000000")
        self.file(zone / "max_energy_range_uj", "100000000")
        psys = zone.with_name("intel-rapl:1")
        self.file(psys / "name", "psys")
        self.file(psys / "power_uw", "170000000")
        duplicate = self.sys / "class/powercap/intel-rapl-mmio/intel-rapl-mmio:0"
        self.file(duplicate / "name", "package-0")
        self.file(duplicate / "power_uw", "42000000")
        self.file(self.proc / "27/status", "Name:\tapp\nVmRSS:\t1024 kB\n")
        self.file(self.proc / "40/status", "Name:\tapp\nVmRSS:\t4096 kB\n")
        self.file(self.proc / "50/status", "Name:\tlarger\nVmRSS:\t8192 kB\n")
        self.file(self.proc / "60/status", "Name:\tsmaller\nVmRSS:\t2048 kB\n")
        self.file(self.proc / "100/status", "Name:\tno rss\n")
        metrics = hardware.HardwareMetrics()
        initial = metrics.sample(1, True)
        self.assertIsNone(initial["cpu"]["watt"])
        self.file(zone / "energy_uj", "10000000")
        sample = metrics.sample(3, False)
        self.assertEqual(sample["cpu"], {"name": "Fixture CPU", "physical": 2, "threads": 4,
                                         "base": 2900, "max": 4200, "load": [0.12, 0.34, 0.56],
                                         "running": 2, "processes": 5, "watt": 7})
        self.assertEqual(sample["zram"], {"used": 320 * 1024, "total": 3072 * 1024})
        self.assertEqual(sample["uptime"], 120.5)
        self.assertEqual(hardware.top_memory(), [{"name": "larger", "rss": 8192 * 1024},
                                                {"name": "app", "rss": 4096 * 1024},
                                                {"name": "smaller", "rss": 2048 * 1024}])


if __name__ == "__main__":
    unittest.main()
