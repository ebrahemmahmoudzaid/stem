# Hardware integration

> Verified **in simulation only**. Python tests connect a WebSocket client to the Pi server
> (`sensor_simulator.py`). Flutter tests run the app's connection manager against a fake Pi: connect,
> timeout, power-off, silent heartbeat and reconnect. Nothing has been tested on a physical Pi or sensors.

## Role (v2)
The Raspberry Pi is an **optional accessory**. It only:
1. detects paper presence (HC-SR04);
2. measures ambient light (LDR);
3. turns the LED on when it's too dark;
4. sends these events to the phone.

It does **no** OMR, grading, database work, ML or app control. The app works fully without it.

## Flow
```
Raspberry Pi (raspberry_controller.py) = WebSocket SERVER  ws://<pi-ip>:8765/
            ▲
            │ local Wi-Fi (the phone is the client)
Flutter app PiConnectionManager
```
* **The phone connects to the Pi.** In the app, enter the address the controller prints at start-up
  (`<pi-ip>:8765`) on the **Raspberry Pi** settings screen.
* **Connection timeout** (default 5 s, configurable from 2 to 20 s). If the Pi doesn't answer in time, the
  app shows **Raspberry Pi Disconnected** and runs in **Mobile-Only Mode**.
* **Heartbeat.** The app sends `PING` every 5 s and the Pi answers `HEARTBEAT`. The Pi also sends a
  heartbeat every 5 s on its own. If nothing arrives for 3× the timeout (minimum 10 s), the link is
  treated as dead.
* **Auto-retry** every 10 s. When the Pi comes back the app reconnects by itself.
* **The camera is always controlled by the app.** On `PAPER_DETECTED`:
  * no exam selected → a notification;
  * camera busy → ignored;
  * auto-capture on → capture after 0.7 s, then process on the phone;
  * auto-capture off → a "tap capture" notification.
* `LIGHT_STATUS` with `LOW_LIGHT` → a low-light notification. The Pi switches the LED on by itself.
* **Manual capture and gallery are always available**, whether the Pi is connected or not. A disconnect
  during processing has no effect: the photo is already stored and OMR runs on the phone.
* Optional: `--backend host:port` also forwards events to the FastAPI server (legacy and future sync).

## Event contract (JSON over WebSocket)

Pi → app:
```json
{"event":"PAPER_DETECTED","device_id":"SMARTGRADE_PI_01","timestamp":"2026-11-30T12:00:00+00:00","distance_cm":8.2}
{"event":"PAPER_REMOVED","device_id":"SMARTGRADE_PI_01","timestamp":"...","distance_cm":41.0}
{"event":"LIGHT_STATUS","device_id":"SMARTGRADE_PI_01","timestamp":"...","status":"LOW_LIGHT","led":true,"light_level":0.12}
{"event":"HEARTBEAT","device_id":"SMARTGRADE_PI_01","timestamp":"...","paper_present":false,"led":false,"led_mode":"AUTO","light":"NORMAL_LIGHT"}
{"event":"ERROR","detail":"unknown command 'X'"}
```
App → Pi: `{"command":"PING" | "LED_ON" | "LED_OFF" | "LED_AUTO"}`.
The Pi sends a `HEARTBEAT` snapshot immediately when an app connects. Several phones can connect at once.

## Detection logic (`smartgrade_events.ControllerLogic`)
* **Paper:** median of 5 HC-SR04 pings. Paper is "present" when the distance is below `PAPER_DISTANCE_CM` (12 cm)
  and "removed" when it rises above 12 + 3 cm (hysteresis). A state change needs 3 consecutive readings (debounce).
  A timeout counts as "nothing in front".
* **Light:** level 0..1. LOW_LIGHT below 0.35, NORMAL above 0.43 (hysteresis), with a 3-reading debounce. In AUTO
  mode the LED follows LOW_LIGHT. LED_ON and LED_OFF commands override it until LED_AUTO is sent.

## Physical setup notes
An ultrasonic sensor measures distance to an object. It cannot tell whether a thin sheet is lying on a
table. Recommended arrangement: a phone stand with a slot or clipboard rest. The HC-SR04 points
horizontally across the slot at its back wall (more than 15 cm away). Inserting the clipboard with the sheet
brings the measured distance below 12 cm. Alternatively, mount the sensor under the stand's top plate,
facing down at an empty tray (~25 cm), and place the sheet on a 1–2 cm thick board. Tune `PAPER_DISTANCE_CM`
on site.

## Light sensor choice
The Raspberry Pi Zero W has **no analog input**. Two supported options (`LIGHT_SENSOR_MODE` in `config.py`):
1. **`mcp3008` (default):** LDR + 10 kΩ divider into an MCP3008 ADC on SPI. This gives a real 0–1 light level.
2. **`digital`:** an LM393 LDR module with a DO pin, threshold set by its potentiometer. It only gives
   on/off, but needs no ADC.
