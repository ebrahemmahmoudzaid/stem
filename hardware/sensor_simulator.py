"""SmartGrade hardware simulator (works on Windows/macOS/Linux).

Pretends to be the Raspberry Pi accessory: runs the SAME WebSocket server
(port 8765), ControllerLogic and event contract. In the phone app open
Raspberry Pi settings and enter <this-PC-ip>:8765.

Interactive:
    python hardware/sensor_simulator.py
      p = place paper   r = remove paper   d = dark (low light)
      l = normal light  s = scripted demo  x = simulate Pi power-off
      q = quit
Scripted demo (non-interactive):
    python hardware/sensor_simulator.py --demo
Optional: also forward events to the FastAPI server:
    python hardware/sensor_simulator.py --backend 127.0.0.1:8000
"""
from __future__ import annotations

import argparse
import os
import sys
import threading
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import config as C  # noqa: E402
from smartgrade_events import ControllerLogic, EventServer, Transport, local_ips  # noqa: E402


class SimulatedSensors:
    def __init__(self):
        self.distance = 40.0   # cm, nothing in front
        self.light = 0.8       # bright
        self.led = False


class Simulator:
    def __init__(self, port: int = 8765, device_id: str = "SMARTGRADE_SIM_01", serve: bool = True,
                 backend: str = "", host: str = "0.0.0.0", log=print):
        self.sensors = SimulatedSensors()
        self.log = log
        self.logic = ControllerLogic(device_id, C.PAPER_DISTANCE_CM, C.PAPER_HYSTERESIS_CM,
                                     C.DEBOUNCE_SAMPLES, C.LOW_LIGHT_THRESHOLD, C.LIGHT_HYSTERESIS)
        self.sent = []
        self.server = None
        self.transport = None
        if serve:
            self.server = EventServer(host, port, self.on_command, snapshot=self.logic.snapshot, log=log).start()
        if backend:
            ws = f"ws://{backend}/ws/hardware?role=device&device_id={device_id}"
            self.transport = Transport(ws, f"http://{backend}/api/hardware/events", self.on_command, log=log)

    @property
    def port(self):
        return self.server.port if self.server else None

    def on_command(self, cmd):
        self.log(f"[app command] {cmd}")
        self._publish(self.logic.apply_command(cmd))
        self.sensors.led = self.logic.led_on

    def _publish(self, events):
        for ev in events:
            self.sent.append(ev)
            self.log(f"[event] {ev}")
            if self.server:
                self.server.broadcast(ev)
            if self.transport:
                self.transport.send(ev)

    def heartbeat(self):
        hb = self.logic.heartbeat()
        if self.server:
            self.server.broadcast(hb)
        return hb

    def power_off(self):
        """Simulate the Pi losing power: the server disappears."""
        if self.server:
            self.server.stop()
            self.server = None
            self.log("[sim] Raspberry Pi powered off (server stopped)")

    def close(self):
        self.power_off()
        if self.transport:
            self.transport.close()

    def tick(self, n: int = None):
        for _ in range(n or C.DEBOUNCE_SAMPLES):
            self._publish(self.logic.update_distance(self.sensors.distance))
            self._publish(self.logic.update_light(self.sensors.light))
            self.sensors.led = self.logic.led_on

    def place_paper(self):
        self.sensors.distance = 8.0
        self.tick()

    def remove_paper(self):
        self.sensors.distance = 40.0
        self.tick()

    def low_light(self):
        self.sensors.light = 0.1
        self.tick()
        self.log(f"  LED is now {'ON' if self.sensors.led else 'OFF'}")

    def normal_light(self):
        self.sensors.light = 0.8
        self.tick()
        self.log(f"  LED is now {'ON' if self.sensors.led else 'OFF'}")

    def demo(self, pause: float = 2.0):
        steps = [("normal light", self.normal_light), ("low light", self.low_light),
                 ("place paper", self.place_paper), ("remove paper", self.remove_paper),
                 ("normal light", self.normal_light)]
        for name, fn in steps:
            self.log(f"--- {name}")
            fn()
            time.sleep(pause)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--port", type=int, default=C.PI_WS_PORT)
    ap.add_argument("--backend", default="", help="optional FastAPI host:port to also forward events to")
    ap.add_argument("--demo", action="store_true")
    a = ap.parse_args()
    sim = Simulator(port=a.port, backend=a.backend)
    for ip in local_ips():
        print(f"    -> in the SmartGrade app (Raspberry Pi settings) enter:  {ip}:{sim.port}")
    stop = threading.Event()

    def heartbeats():
        while not stop.wait(C.HEARTBEAT_S):
            sim.heartbeat()
    threading.Thread(target=heartbeats, daemon=True).start()
    sim.tick(1)
    try:
        if a.demo:
            time.sleep(3)  # give the app a moment to connect
            sim.demo()
            return
        print(__doc__.split("Interactive:")[1].split("Scripted")[0])
        actions = {"p": sim.place_paper, "r": sim.remove_paper, "d": sim.low_light,
                   "l": sim.normal_light, "s": sim.demo, "x": sim.power_off}
        while True:
            try:
                k = input("sim> ").strip().lower()
            except (EOFError, KeyboardInterrupt):
                break
            if k == "q":
                break
            if k in actions:
                actions[k]()
            elif k:
                print("keys: p r d l s x q")
    finally:
        stop.set()
        sim.close()


if __name__ == "__main__":
    main()
