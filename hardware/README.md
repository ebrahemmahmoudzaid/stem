# SmartGrade hardware (Raspberry Pi Zero W)

> Status: the code is written and its logic is unit-tested on a PC with the simulator.
> **It has not been run on a physical Raspberry Pi or physical sensors yet.**

| File | Purpose |
|---|---|
| `raspberry_controller.py` | Main loop on the Pi: HC-SR04 → paper events, LDR → light events, LED control, backend link |
| `smartgrade_events.py` | Hardware-independent logic (debounce, hysteresis, LED decision) and the WebSocket/HTTP transport. It is shared with the simulator. |
| `sensor_simulator.py` | Runs on Windows. Simulates paper placed/removed and low/normal light. |
| `config.py` | Pins, thresholds, server address (each value can be overridden by an environment variable) |

GPIO imports (`RPi.GPIO`, `spidev`) happen only inside `GPIODrivers.__init__`, so importing these files on
Windows is safe. Constructing the drivers off a Pi raises a clear `RuntimeError`.

## Setup on the Pi

```bash
sudo apt update && sudo apt install -y python3-pip python3-rpi.gpio python3-spidev
pip3 install websocket-client
sudo raspi-config   # Interface Options -> SPI -> Enable (only for the MCP3008 light sensor)
export SMARTGRADE_SERVER=192.168.1.23:8000    # your Windows PC LAN IP
python3 raspberry_controller.py --dry-run     # print events only
python3 raspberry_controller.py               # send to backend
```

To start the controller at boot, use a systemd unit, for example:

```ini
[Unit]
Description=SmartGrade controller
After=network-online.target
[Service]
Environment=SMARTGRADE_SERVER=192.168.1.23:8000
WorkingDirectory=/home/pi/SmartGrade/hardware
ExecStart=/usr/bin/python3 raspberry_controller.py
Restart=always
[Install]
WantedBy=multi-user.target
```

## Simulator (Windows)

```bat
run_simulator.bat          :: interactive: p=paper, r=remove, d=dark, l=light, s=demo, q=quit
run_simulator.bat demo
```

Wiring and the event contract: `../docs/wiring_diagram.md` and `../docs/hardware_integration.md`.

## Checklist for the physical test

1. Measure the Echo divider output with a multimeter **before** connecting it to GPIO24. It must read about 3.2–3.3 V when high.
2. `--dry-run`: wave a board in front of the HC-SR04. You should see PAPER_DETECTED/PAPER_REMOVED.
3. Cover the LDR. You should see LIGHT_STATUS LOW_LIGHT and the LED turning on.
4. Tune `PAPER_DISTANCE_CM` and `LOW_LIGHT_THRESHOLD` in `config.py` (or with environment variables).
5. Run without `--dry-run` and check that the app's Settings screen shows *Raspberry Pi: 1 online*.
