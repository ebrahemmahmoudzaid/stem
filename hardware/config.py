"""SmartGrade Raspberry Pi configuration. Override any value with an
environment variable of the same name (e.g. PI_WS_PORT=8765).

Architecture (v2): the Raspberry Pi is an OPTIONAL accessory. It runs a small
WebSocket server; the SmartGrade Android app connects to it directly over the
local Wi-Fi. No backend is required. Forwarding events to the optional FastAPI
server is still possible with SMARTGRADE_SERVER / --backend.
"""
import os


def _env(name, default, cast=str):
    v = os.environ.get(name)
    return cast(v) if v is not None else default


DEVICE_ID = _env("DEVICE_ID", "SMARTGRADE_PI_01")
# WebSocket server the phone connects to (enter <pi-ip>:PI_WS_PORT in the app)
PI_WS_HOST = _env("PI_WS_HOST", "0.0.0.0")
PI_WS_PORT = _env("PI_WS_PORT", 8765, int)

# OPTIONAL: also forward events to the SmartGrade FastAPI server (future sync).
# Empty = disabled (default).
SMARTGRADE_SERVER = _env("SMARTGRADE_SERVER", "")
WS_URL = f"ws://{SMARTGRADE_SERVER}/ws/hardware?role=device&device_id={DEVICE_ID}"
HTTP_EVENT_URL = f"http://{SMARTGRADE_SERVER}/api/hardware/events"

# --- GPIO pins (BCM numbering) -------------------------------------------
PIN_TRIG = _env("PIN_TRIG", 23, int)        # HC-SR04 TRIG (3.3V output is fine)
PIN_ECHO = _env("PIN_ECHO", 24, int)        # HC-SR04 ECHO via 1k/2k voltage divider!
PIN_LED = _env("PIN_LED", 18, int)          # LED (through 330R, or NPN transistor for a strip)
PIN_LIGHT_DO = _env("PIN_LIGHT_DO", 17, int)  # digital LDR module DO (only in "digital" mode)

# "mcp3008": LDR + 10k divider into MCP3008 CH0 over SPI (recommended, gives a level)
# "digital": LDR comparator module (LM393) with a digital DO output (on/off only)
LIGHT_SENSOR_MODE = _env("LIGHT_SENSOR_MODE", "mcp3008")
MCP3008_CHANNEL = _env("MCP3008_CHANNEL", 0, int)
DIGITAL_DO_HIGH_MEANS_DARK = True  # most LM393 LDR modules output HIGH when dark

# --- Thresholds ----------------------------------------------------------
PAPER_DISTANCE_CM = _env("PAPER_DISTANCE_CM", 12.0, float)   # closer than this = sheet in place
PAPER_HYSTERESIS_CM = 3.0                                     # removed when > threshold + hysteresis
DEBOUNCE_SAMPLES = 3                                          # consecutive readings to change state
LOW_LIGHT_THRESHOLD = _env("LOW_LIGHT_THRESHOLD", 0.35, float)  # 0 = dark .. 1 = bright
LIGHT_HYSTERESIS = 0.08

LOOP_INTERVAL_S = 0.2
HEARTBEAT_S = 5.0   # the app treats ~3 missed heartbeats as a disconnect
RECONNECT_S = 3.0
