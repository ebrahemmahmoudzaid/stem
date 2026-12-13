"""SmartGrade Raspberry Pi Zero W controller.

* HC-SR04 ultrasonic -> PAPER_DETECTED / PAPER_REMOVED
* LDR (MCP3008 ADC or digital LM393 module) -> LIGHT_STATUS
* LED on when light is insufficient (or forced by the app)
* Runs a WebSocket server; the SmartGrade phone app connects to it directly
  (the Pi is an OPTIONAL accessory - the app works fully without it)
* Optional: also forwards events to the FastAPI server (--backend host:port)

GPIO libraries are imported ONLY inside the driver classes, so this file can
be imported (and its logic unit-tested) on Windows. Run on the Pi:

    python3 raspberry_controller.py              # then enter <pi-ip>:8765 in the app
    python3 raspberry_controller.py --dry-run   # print events, do not send
"""
from __future__ import annotations

import argparse
import signal
import sys
import time
from collections import deque

import config as C
from smartgrade_events import ControllerLogic, EventServer, Transport, local_ips


class GPIODrivers:
    """Real hardware access. Raises RuntimeError if not on a Pi."""

    def __init__(self):
        try:
            import RPi.GPIO as GPIO  # noqa: N811
        except (ImportError, RuntimeError) as exc:
            raise RuntimeError("RPi.GPIO not available - run on a Raspberry Pi or use sensor_simulator.py") from exc
        self.GPIO = GPIO
        GPIO.setwarnings(False)
        GPIO.setmode(GPIO.BCM)
        GPIO.setup(C.PIN_TRIG, GPIO.OUT, initial=GPIO.LOW)
        GPIO.setup(C.PIN_ECHO, GPIO.IN)
        GPIO.setup(C.PIN_LED, GPIO.OUT, initial=GPIO.LOW)
        self.spi = None
        if C.LIGHT_SENSOR_MODE == "mcp3008":
            import spidev
            self.spi = spidev.SpiDev()
            self.spi.open(0, 0)            # SPI0, CE0
            self.spi.max_speed_hz = 1_000_000
        else:
            GPIO.setup(C.PIN_LIGHT_DO, GPIO.IN)
        time.sleep(0.1)

    def distance_cm(self):
        G = self.GPIO
        G.output(C.PIN_TRIG, True)
        time.sleep(10e-6)
        G.output(C.PIN_TRIG, False)
        t0 = time.monotonic()
        while G.input(C.PIN_ECHO) == 0:
            if time.monotonic() - t0 > 0.03:
                return None
        start = time.monotonic()
        while G.input(C.PIN_ECHO) == 1:
            if time.monotonic() - start > 0.03:
                return None
        return (time.monotonic() - start) * 34300 / 2  # speed of sound cm/s, round trip

    def median_distance(self, n=5):
        vals = [d for d in (self.distance_cm() for _ in range(n)) if d is not None]
        time.sleep(0.01)
        return sorted(vals)[len(vals) // 2] if vals else None

    def light_level(self) -> float:
        """0.0 dark .. 1.0 bright."""
        if self.spi is not None:
            ch = C.MCP3008_CHANNEL
            r = self.spi.xfer2([1, (8 + ch) << 4, 0])
            raw = ((r[1] & 3) << 8) + r[2]   # 0..1023
            # Wiring: 3.3V - LDR - CH0 - 10k - GND  -> brighter = higher voltage
            return raw / 1023.0
        high = self.GPIO.input(C.PIN_LIGHT_DO) == 1
        dark = high if C.DIGITAL_DO_HIGH_MEANS_DARK else not high
        return 0.0 if dark else 1.0

    def set_led(self, on: bool):
        self.GPIO.output(C.PIN_LED, bool(on))

    def cleanup(self):
        try:
            self.GPIO.output(C.PIN_LED, False)
            self.GPIO.cleanup()
            if self.spi:
                self.spi.close()
        except Exception:  # noqa: BLE001
            pass


def run(dry_run: bool = False, backend: str = ""):
    hw = GPIODrivers()
    logic = ControllerLogic(C.DEVICE_ID, C.PAPER_DISTANCE_CM, C.PAPER_HYSTERESIS_CM,
                            C.DEBOUNCE_SAMPLES, C.LOW_LIGHT_THRESHOLD, C.LIGHT_HYSTERESIS)
    pending = deque()          # commands from the app (filled by the server thread)
    server = None
    transport = None

    def publish(events):
        for ev in events:
            print("[event]", ev)
            if server:
                server.broadcast(ev)
            if transport:
                transport.send(ev)

    def on_command(cmd):
        print("[command]", cmd)
        pending.append(cmd)

    try:
        if not dry_run:
            # Primary link: the phone app connects to this server.
            server = EventServer(C.PI_WS_HOST, C.PI_WS_PORT, on_command, snapshot=logic.snapshot).start()
            for ip in local_ips():
                print(f"    -> in the SmartGrade app enter:  {ip}:{server.port}")
            # Optional: forward to the FastAPI server as well (future sync).
            if backend:
                transport = Transport(f"ws://{backend}/ws/hardware?role=device&device_id={C.DEVICE_ID}",
                                      f"http://{backend}/api/hardware/events", on_command, C.RECONNECT_S)
        stop = {"flag": False}
        signal.signal(signal.SIGINT, lambda *_: stop.update(flag=True))
        signal.signal(signal.SIGTERM, lambda *_: stop.update(flag=True))
        last_hb = 0.0
        print(f"SmartGrade controller {C.DEVICE_ID} (light mode: {C.LIGHT_SENSOR_MODE})")
        while not stop["flag"]:
            while pending:
                publish(logic.apply_command(pending.popleft()))
            publish(logic.update_distance(hw.median_distance()))
            publish(logic.update_light(hw.light_level()))
            hw.set_led(logic.led_on)
            if time.monotonic() - last_hb > C.HEARTBEAT_S:
                hb = logic.heartbeat()
                if server:
                    server.broadcast(hb)   # heartbeats are not printed (noise)
                if transport:
                    transport.send(hb)
                last_hb = time.monotonic()
            time.sleep(C.LOOP_INTERVAL_S)
    finally:
        hw.cleanup()
        if server:
            server.stop()
        if transport:
            transport.close()
        print("controller stopped")


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--dry-run", action="store_true", help="print events only (no server)")
    ap.add_argument("--backend", default=C.SMARTGRADE_SERVER,
                    help="OPTIONAL host:port of the FastAPI server to also forward events to")
    args = ap.parse_args()
    try:
        run(args.dry_run, args.backend)
    except RuntimeError as exc:
        print(exc)
        sys.exit(1)
