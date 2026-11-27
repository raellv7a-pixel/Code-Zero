#!/usr/bin/env python3
"""Sample once per request, retaining baselines only while the Island needs them."""

import json
import sys
import time

from hardware_metrics import HardwareMetrics, top_memory
from io_metrics import IOMetrics


def main():
    hardware = HardwareMetrics("")
    io = IOMetrics()
    last_slow = last_rss = float("-inf")
    for line in sys.stdin:
        request = json.loads(line)
        now = time.monotonic()
        slow = now - last_slow >= 12
        if slow:
            last_slow = now
        hardware.primary = request["primary"]
        packet = hardware.sample(now, slow, request["gpu"])
        packet.update(io.sample(now, slow))
        if request["memory"] and now - last_rss >= 10:
            packet["processMemory"] = top_memory()
            last_rss = now
        print(json.dumps(packet, separators=(",", ":"), allow_nan=False), flush=True)


if __name__ == "__main__":
    main()
