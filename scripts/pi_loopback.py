"""Run the production Pi controller on loopback with synthetic GPIO readings."""
from pathlib import Path
import sys
import threading

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "hardware"))
import raspberry_controller as pi


class TestDrivers:
    paper = False
    dark = False
    led = None

    def median_distance(self):
        return 6 if self.paper else 30

    def light_level(self):
        return 0.1 if self.dark else 0.9

    def set_led(self, on):
        if on != self.led:
            self.led = on
            print("output", int(on))

    def cleanup(self):
        print("cleaned")


def commands(driver):
    for line in sys.stdin:
        if line.strip() == "insert":
            driver.paper = True
        elif line.strip() == "remove":
            driver.paper = False
        elif line.strip() == "dark":
            driver.dark = True
        elif line.strip() == "stop":
            break
    import _thread
    _thread.interrupt_main()


if __name__ == "__main__":
    driver = TestDrivers()
    pi.GPIODrivers = lambda: driver
    pi.local_ips = lambda: ["127.0.0.1"]
    pi.C.DEVICE_ID = "test-station"
    pi.C.PI_WS_HOST = "127.0.0.1"
    pi.C.PI_WS_PORT = 0
    pi.C.LOOP_INTERVAL_S = 0.03
    threading.Thread(target=commands, args=(driver,), daemon=True).start()
    pi.run()
