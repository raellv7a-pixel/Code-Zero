import io_metrics
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest import TestCase, mock


class IOMetricsTest(TestCase):
    def setUp(self):
        temporary = TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.proc, self.sys = self.root / "proc", self.root / "sys"
        self.metrics = io_metrics.IOMetrics(self.proc, self.sys)
        self.command = mock.Mock(return_value="")
        self.metrics._command = self.command
        ifs = mock.patch.object(io_metrics.socket, "if_nameindex", return_value=[])
        self.addCleanup(ifs.stop)
        self.interfaces = ifs.start()

    def put(self, relative, contents):
        path = self.root / relative
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(contents, encoding="utf-8")

    def block(self, name, real, dev):
        self.put(f"sys/devices/{real}/dev", dev)
        block_class = self.sys / "class/block"
        block_class.mkdir(parents=True, exist_ok=True)
        (block_class / name).symlink_to(self.sys / "devices" / real)

    def disk(self, name, dev):
        real = f"controller/block/{name}"
        self.block(name, real, dev)
        self.put(f"sys/devices/{real}/device/model", "Example drive")
        self.put(f"sys/devices/{real}/queue/rotational", "0")
        self.put(f"sys/devices/{real}/size", "2000")
        return f"sys/devices/{real}"

    def test_uses_kernel_sectors_monotonic_deltas_and_disk_generation(self):
        disk = self.disk("sda", "8:0")
        self.put(f"{disk}/queue/logical_block_size", "4096")
        self.put(f"{disk}/diskseq", "11")
        self.put(f"{disk}/stat", "0 0 20 0 0 0 100 0 0 1000 0")
        first = self.metrics.sample(12, True)["disks"][0]
        self.assertEqual(first["capacity"], 2000 * 512)
        self.assertEqual((first["read"], first["write"], first["busy"]), (None, None, None))
        self.command.reset_mock()
        self.put(f"{disk}/stat", "0 0 30 0 0 0 150 0 0 2250 0")
        second = self.metrics.sample(14.5, False)["disks"][0]
        self.assertEqual((second["read"], second["write"], second["busy"]), (2048, 10240, 0.5))
        self.put(f"{disk}/stat", "0 0 6 0 0 0 155 0 0 6000 0")
        third = self.metrics.sample(15.5, False)["disks"][0]
        self.assertEqual((third["read"], third["write"], third["busy"]), (None, 2560, 1.0))
        self.put(f"{disk}/diskseq", "12")
        self.assertEqual(self.metrics.sample(16.5, False)["disks"], [])
        self.command.assert_not_called()

    def test_mount_ownership_walks_partitions_and_slaves_but_skips_remote_paths(self):
        first = self.disk("sda", "8:0")
        self.disk("sdb", "8:16")
        self.block("sda1", "controller/block/sda/sda1", "8:1")
        self.put(f"{first}/sda1/partition", "1")
        self.block("dm-0", "virtual/block/dm-0", "253:0")
        self.put("sys/devices/virtual/block/dm-0/slaves/sda1", "")
        self.put("sys/devices/virtual/block/dm-0/slaves/sdb", "")
        self.put("proc/self/mountinfo", "\n".join([
            r"20 1 253:0 / /Secure\040Drive rw shared:2 - ext4 /dev/mapper/vault rw",
            r"21 1 0:99 / /Net rw - nfs4 server:/ rw",
            r"22 21 8:0 / /Net/child rw - ext4 /dev/sda rw",
        ]))
        with mock.patch.object(io_metrics, "_mount_bytes", return_value=(4096, 2048, 1024)) as usage:
            disks = self.metrics.sample(1, True)["disks"]
        self.assertEqual([disk["id"] for disk in disks], ["sda", "sdb"])
        usage.assert_called_once_with("/Secure Drive", "20", self.proc)
        for disk in disks:
            self.assertEqual(disk["mounts"], [{"id": "20", "path": "/Secure Drive", "fs": "ext4",
                                              "total": 4096, "used": 2048, "available": 1024}])

    def test_mount_capacity_uses_fragments_and_rejects_different_mount(self):
        fake = mock.Mock(f_frsize=1024, f_bsize=4096, f_blocks=100, f_bfree=30, f_bavail=20)
        self.put("proc/self/fdinfo/19", "pos:\t0\nmnt_id:\t42\n")
        with mock.patch.object(io_metrics.os, "open", return_value=19), \
             mock.patch.object(io_metrics.os, "close"), \
             mock.patch.object(io_metrics.os, "fstatvfs", return_value=fake) as stats:
            self.assertEqual(io_metrics._mount_bytes("/disk", "41", self.proc), (None, None, None))
            stats.assert_not_called()
            self.assertEqual(io_metrics._mount_bytes("/disk", "42", self.proc), (102400, 71680, 20480))

    def test_network_proc_precedence_sysfs_fallback_and_namespace_match(self):
        self.interfaces.return_value = [(2, "lan0"), (4, "sameName")]
        for name, index in [("lan0", 2), ("fallback", 3), ("sameName", 5), ("lo", 1)]:
            self.put(f"sys/class/net/{name}/ifindex", str(index))
            self.put(f"sys/class/net/{name}/operstate", "up")
            self.put(f"sys/class/net/{name}/statistics/rx_bytes", "900")
            self.put(f"sys/class/net/{name}/statistics/tx_bytes", "500")
        self.put("sys/class/net/fallback/speed", "10000")
        self.put("proc/net/dev", "lan0: 100 0 0 0 0 0 0 0 900 0 0 0 0 0 0 0\n")
        self.put("proc/net/route", "lan0 00000000 0100007F 0003 0 0 100 00000000 0 0 0\n")
        with mock.patch.object(io_metrics.socket, "if_nametoindex", return_value=4):
            first = {link["name"]: link for link in self.metrics.sample(1, True)["interfaces"]}
            self.assertEqual(set(first), {"lan0", "fallback", "sameName"})
            self.assertEqual((first["lan0"]["received"], first["lan0"]["sent"]), (100, 900))
            self.assertTrue(first["lan0"]["primary"])
            self.assertEqual(first["fallback"]["received"], 900)
            self.assertIsNone(first["fallback"]["speed"])
            self.assertIsNone(first["sameName"]["received"])
            self.command.reset_mock()
            self.put("proc/net/dev", "lan0: 200 0 0 0 0 0 0 0 920 0 0 0 0 0 0 0\n")
            self.put("sys/class/net/fallback/statistics/rx_bytes", "916")
            second = {link["name"]: link for link in self.metrics.sample(3, False)["interfaces"]}
        self.assertEqual((second["lan0"]["rx"], second["lan0"]["tx"], second["fallback"]["rx"]), (50, 10, 8))
        self.command.assert_not_called()

    def test_cached_smart_matches_physical_device_and_maps_units(self):
        self.disk("nvme0n1", "259:0")
        number = io_metrics.os.makedev(259, 0)
        smart_properties = {"SmartUpdated": {"data": 10}, "SmartTemperature": {"data": 303},
                            "SmartCriticalWarning": {"data": ["spare"]}}
        mocked = io_metrics._UDISKS
        objects = {"/block": {f"{mocked}.Block": {"DeviceNumber": {"data": number}, "Drive": {"data": "/drive"}}},
                   "/drive": {f"{mocked}.NVMe.Controller": smart_properties}}
        self.metrics._bus_call = mock.Mock(side_effect=[objects, {"percent_used": {"data": 35}}, objects])
        disk = self.metrics.sample(2, True)["disks"][0]
        self.assertAlmostEqual(disk["temp"], 29.85)
        self.assertEqual((disk["health"], disk["wear"]), ("warning", 0.35))
        self.metrics.sample(12, True)
        self.assertEqual(self.metrics._bus_call.call_count, 3)

    def test_nvme_temperature_only_reads_active_controller(self):
        disk = self.disk("nvme0n1", "259:0")
        self.put(f"{disk}/device/device/power/runtime_status", "active")
        self.put(f"{disk}/device/device/power_state", "D0")
        self.put(f"{disk}/device/hwmon0/name", "nvme")
        self.put(f"{disk}/device/hwmon0/temp1_input", "44850")
        self.assertEqual(self.metrics.sample(1, True)["disks"][0]["temp"], 44.85)
        self.put(f"{disk}/device/device/power/runtime_status", "suspended")
        self.assertIsNone(self.metrics.sample(13, True)["disks"][0]["temp"])
