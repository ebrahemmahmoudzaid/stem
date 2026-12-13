# SmartGrade hardware (Raspberry Pi Zero W)

> Status: the code is written and its logic is unit-tested on a PC with the simulator.
> **It has not been run on a physical Raspberry Pi or physical sensors yet.**

| File | Purpose |
|---|---|
| `raspberry_controller.py` | Main loop on the Pi: HC-SR04 → paper events, LDR → light events, LED control, **WebSocket server for the phone app** (port 8765) |
| `smartgrade_events.py` | Hardware-independent logic (debounce, hysteresis, LED decision), `EventServer` (the app connects to it), and the optional backend `Transport`. Shared with the simulator. |
| `sensor_simulator.py` | Runs on Windows. Behaves exactly like the Pi (same server on port 8765). Simulates paper placed/removed, low/normal light and power-off. |
| `config.py` | Pins, thresholds, server address (each value can be overridden by an environment variable) |

GPIO imports (`RPi.GPIO`, `spidev`) happen only inside `GPIODrivers.__init__`, so importing these files on
Windows is safe. Constructing the drivers off a Pi raises a clear `RuntimeError`.

> **The Pi is optional.** The SmartGrade app grades sheets on its own. The Pi only adds paper detection
> (auto-capture), a light-level warning and automatic LED lighting.

## Setup on the Pi

```bash
sudo apt update && sudo apt install -y python3-pip python3-rpi.gpio python3-spidev
pip3 install websockets            # server the phone connects to
sudo raspi-config   # Interface Options -> SPI -> Enable (only for the MCP3008 light sensor)
python3 raspberry_controller.py --dry-run     # sensors only, print events
python3 raspberry_controller.py               # start the server for the app
```
At start-up it prints `-> in the SmartGrade app enter: 192.168.x.y:8765`. In the app open
**Raspberry Pi** settings, switch on *Use Raspberry Pi accessory*, enter that address, then tap
*Save & connect*. The phone and the Pi must be on the same Wi-Fi.

Optional: `--backend 192.168.1.10:8000` (or `SMARTGRADE_SERVER=...`) also forwards events to the FastAPI
server. This needs `pip3 install websocket-client`.

To start the controller at boot, use a systemd unit, for example:

```ini
[Unit]
Description=SmartGrade controller
After=network-online.target
[Service]
WorkingDirectory=/home/pi/SmartGrade/hardware
ExecStart=/usr/bin/python3 raspberry_controller.py
Restart=always
[Install]
WantedBy=multi-user.target
```

## Simulator (Windows)

```bat
run_simulator.bat          :: interactive: p=paper, r=remove, d=dark, l=light, s=demo, x=power off, q=quit
run_simulator.bat demo
```
In the app, enter `<PC-IP>:8765`. `x` simulates the Pi losing power, so you can watch the app switch to
*Raspberry Pi Disconnected* and *Mobile-Only Mode* and keep scanning.

Wiring and the event contract: `../docs/wiring_diagram.md` and `../docs/hardware_integration.md`.

## Checklist for the physical test

1. Measure the Echo divider output with a multimeter **before** connecting it to GPIO24. It must read about 3.2–3.3 V when high.
2. `--dry-run`: wave a board in front of the HC-SR04. You should see PAPER_DETECTED/PAPER_REMOVED.
3. Cover the LDR. You should see LIGHT_STATUS LOW_LIGHT and the LED turning on.
4. Tune `PAPER_DISTANCE_CM` and `LOW_LIGHT_THRESHOLD` in `config.py` (or with environment variables).
5. Run without `--dry-run`, enter `<pi-ip>:8765` in the app, and check that the indicator shows *Raspberry Pi Connected*.
6. Unplug the Pi while the app is open. The indicator should change to *Raspberry Pi Disconnected* and scanning should keep working.

## Integrated QR exams

Open **Dashboard → Integrated exams → Scan page**. Enable the Pi connection and auto-capture in settings. Wait until the camera is ready, then insert a page. Keep all four corners visible and the page still during the 700 ms settling delay. Remove each page before inserting the next. If the page is already in place when the phone reconnects, capture manually or remove and reinsert it. A heartbeat restores sensor status without triggering a capture.

The Pi sends paper and light events and accepts LED commands. Android reads each QR code and grades bubbles. Written responses use the phone's separate remote AI connection. The optional Pi backend relay is unnecessary for this workflow.

## Controller integration test without GPIO

Install the Python websockets dependency from requirements-sim.txt. From the mobile directory set SMARTGRADE_PI_PYTHON to the absolute path of that Python executable. Run `flutter test test/pi_controller_test.dart`. The test starts the production controller on loopback with an ephemeral port and simulated GPIO readings, checks the Flutter WebSocket client and LED output, and shuts down the controller. Physical sensor behavior and camera focus still require an on-device check.
