"""SmartGrade Raspberry Pi Zero W controller.

* HC-SR04 ultrasonic -> PAPER_DETECTED / PAPER_REMOVED
* LDR (MCP3008 ADC or digital LM393 module) -> LIGHT_STATUS
* LED on when light is insufficient (or forced by the app)
* Sends events to the backend over WebSocket (HTTP fallback)

GPIO libraries are imported ONLY inside the driver classes, so this file can
be imported (and its logic unit-tested) on Windows. Run on the Pi:

    SMARTGRADE_SERVER=192.168.1.10:8000 python3 raspberry_controller.py
    python3 raspberry_controller.py --dry-run   # print events, do not send
"""
from __future__ import annotations

import argparse
import signal
import sys
import time

import config as C
from smartgrade_events import ControllerLogic, Transport, make_event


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


def run(dry_run: bool = False):
    hw = GPIODrivers()
    logic = ControllerLogic(C.DEVICE_ID, C.PAPER_DISTANCE_CM, C.PAPER_HYSTERESIS_CM,
                            C.DEBOUNCE_SAMPLES, C.LOW_LIGHT_THRESHOLD, C.LIGHT_HYSTERESIS)
    pending = []
    transport = None

    def publish(events):
        for ev in events:
            print("[event]", ev)
            if transport:
                transport.send(ev)

    def on_command(cmd):
        print("[command]", cmd)
        pending.append(cmd)

    if not dry_run:
        transport = Transport(C.WS_URL, C.HTTP_EVENT_URL, on_command, C.RECONNECT_S)
    stop = {"flag": False}
    signal.signal(signal.SIGINT, lambda *_: stop.update(flag=True))
    signal.signal(signal.SIGTERM, lambda *_: stop.update(flag=True))
    last_hb = 0.0
    print(f"SmartGrade controller {C.DEVICE_ID} -> {C.SMARTGRADE_SERVER} (light mode: {C.LIGHT_SENSOR_MODE})")
    try:
        while not stop["flag"]:
            while pending:
                publish(logic.apply_command(pending.pop(0)))
            publish(logic.update_distance(hw.median_distance()))
            publish(logic.update_light(hw.light_level()))
            hw.set_led(logic.led_on)
            if time.monotonic() - last_hb > C.HEARTBEAT_S:
                publish([make_event("HEARTBEAT", C.DEVICE_ID, paper_present=logic.paper_present,
                                    led=logic.led_on)])
                last_hb = time.monotonic()
            time.sleep(C.LOOP_INTERVAL_S)
    finally:
        hw.cleanup()
        if transport:
            transport.close()
        print("controller stopped")


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--dry-run", action="store_true", help="print events only")
    args = ap.parse_args()
    try:
        run(args.dry_run)
    except RuntimeError as exc:
        print(exc)
        sys.exit(1)
