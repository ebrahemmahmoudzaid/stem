"""SmartGrade hardware simulator (works on Windows/macOS/Linux).

Simulates the Raspberry Pi: paper detected/removed, low/normal light, LED
state - using the SAME ControllerLogic and event contract as the real Pi.

Interactive:
    python hardware/sensor_simulator.py --server 127.0.0.1:8000
      p = place paper   r = remove paper   d = dark (low light)
      l = normal light  s = scripted demo  q = quit
Scripted demo (non-interactive):
    python hardware/sensor_simulator.py --server 127.0.0.1:8000 --demo
"""
from __future__ import annotations

import argparse
import os
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import config as C  # noqa: E402
from smartgrade_events import ControllerLogic, Transport  # noqa: E402


class SimulatedSensors:
    def __init__(self):
        self.distance = 40.0   # cm, nothing in front
        self.light = 0.8       # bright
        self.led = False


class Simulator:
    def __init__(self, server: str, device_id: str = "SMARTGRADE_SIM_01", send: bool = True):
        self.sensors = SimulatedSensors()
        self.logic = ControllerLogic(device_id, C.PAPER_DISTANCE_CM, C.PAPER_HYSTERESIS_CM,
                                     C.DEBOUNCE_SAMPLES, C.LOW_LIGHT_THRESHOLD, C.LIGHT_HYSTERESIS)
        self.sent = []
        self.transport = None
        if send:
            ws = f"ws://{server}/ws/hardware?role=device&device_id={device_id}"
            self.transport = Transport(ws, f"http://{server}/api/hardware/events", self.on_command)

    def on_command(self, cmd):
        print(f"\n[server command] {cmd}")
        self._publish(self.logic.apply_command(cmd))

    def _publish(self, events):
        for ev in events:
            self.sent.append(ev)
            print("[event]", ev)
            if self.transport:
                self.transport.send(ev)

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
        print(f"  LED is now {'ON' if self.sensors.led else 'OFF'}")

    def normal_light(self):
        self.sensors.light = 0.8
        self.tick()
        print(f"  LED is now {'ON' if self.sensors.led else 'OFF'}")

    def demo(self, pause: float = 2.0):
        steps = [("normal light", self.normal_light), ("low light", self.low_light),
                 ("place paper", self.place_paper), ("remove paper", self.remove_paper),
                 ("normal light", self.normal_light)]
        for name, fn in steps:
            print(f"--- {name}")
            fn()
            time.sleep(pause)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--server", default=os.environ.get("SMARTGRADE_SERVER", "127.0.0.1:8000"))
    ap.add_argument("--demo", action="store_true")
    ap.add_argument("--offline", action="store_true", help="do not send to backend")
    a = ap.parse_args()
    sim = Simulator(a.server, send=not a.offline)
    time.sleep(1.0)  # let the websocket connect
    sim.tick(1)
    if a.demo:
        sim.demo()
        return
    print(__doc__.split("Interactive:")[1].split("Scripted")[0])
    actions = {"p": sim.place_paper, "r": sim.remove_paper, "d": sim.low_light,
               "l": sim.normal_light, "s": sim.demo}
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
            print("keys: p r d l s q")
    if sim.transport:
        sim.transport.close()


if __name__ == "__main__":
    main()
