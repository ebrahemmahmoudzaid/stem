# Hardware integration

> Everything below was verified **in simulation only** (unit tests + a live run of `sensor_simulator.py`
> against the backend with a WebSocket client). It has not been tested on a physical Pi or sensors.

## Flow

```
Pi (raspberry_controller.py) --WebSocket--> backend /ws/hardware --WebSocket--> Flutter app
```
The phone camera is controlled **only by the app**. The backend never "triggers" the camera. When the app
receives `PAPER_DETECTED`:
* No exam selected → snackbar "select an exam first".
* Camera not ready, or a photo/upload is already in progress → notify or ignore.
* Auto-capture on (Settings) → wait 0.7 s for the sheet to settle, capture, then upload (at most once every 3 s).
* Auto-capture off → snackbar "tap the capture button".

`LIGHT_STATUS` with `LOW_LIGHT` → the app shows a low-light warning. The Pi itself turns the LED on.

If the WebSocket is down, the app keeps reconnecting every 5 s. **Manual capture and gallery upload always work.**
The Pi likewise reconnects every 3 s, and falls back to `POST /api/hardware/events` per event.

## Event contract (JSON)

Device → server → apps:
```json
{"event":"PAPER_DETECTED","device_id":"SMARTGRADE_PI_01","timestamp":"2026-11-30T12:00:00+00:00","distance_cm":8.2}
{"event":"PAPER_REMOVED","device_id":"SMARTGRADE_PI_01","timestamp":"...","distance_cm":41.0}
{"event":"LIGHT_STATUS","device_id":"SMARTGRADE_PI_01","timestamp":"...","status":"LOW_LIGHT","led":true,"light_level":0.12}
{"event":"HEARTBEAT","device_id":"SMARTGRADE_PI_01","timestamp":"...","paper_present":false,"led":false}
```
App → server → devices: `{"command":"LED_ON" | "LED_OFF" | "LED_AUTO" | "PING"}`
Server → apps: `{"event":"DEVICE_STATUS","devices":[...],"connected_devices":1,...}`, `{"event":"SCAN_COMPLETED","submission_id":7,...}`
Invalid events are rejected with `{"event":"ERROR","detail":...}` and are not relayed.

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
