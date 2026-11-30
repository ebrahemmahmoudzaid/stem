"""Hardware-independent controller logic shared by the real Raspberry Pi
controller and the Windows simulator. No GPIO imports here."""
from __future__ import annotations

import json
import threading
import time
import urllib.request
from datetime import datetime, timezone
from typing import Callable, List, Optional


def now_iso() -> str:
    return datetime.now(timezone.utc).isoformat()


def make_event(event: str, device_id: str, **extra) -> dict:
    return {"event": event, "device_id": device_id, "timestamp": now_iso(), **extra}


class ControllerLogic:
    """Feed it sensor readings; it returns the events to publish and decides
    the LED state. Debounced with hysteresis so noise does not spam events."""

    def __init__(self, device_id: str, paper_cm: float = 12.0, paper_hyst: float = 3.0,
                 debounce: int = 3, low_light: float = 0.35, light_hyst: float = 0.08):
        self.device_id = device_id
        self.paper_cm, self.paper_hyst, self.debounce = paper_cm, paper_hyst, debounce
        self.low_light, self.light_hyst = low_light, light_hyst
        self.paper_present = False
        self.low_light_state: Optional[bool] = None
        self.led_mode = "AUTO"  # AUTO | ON | OFF (remote override)
        self._paper_votes = 0
        self._light_votes = 0

    @property
    def led_on(self) -> bool:
        if self.led_mode == "ON":
            return True
        if self.led_mode == "OFF":
            return False
        return bool(self.low_light_state)

    def update_distance(self, cm: Optional[float]) -> List[dict]:
        if cm is None:  # timeout / out of range -> treat as nothing in front
            cm = 999.0
        want = (cm < self.paper_cm) if not self.paper_present else not (cm > self.paper_cm + self.paper_hyst)
        if want != self.paper_present:
            self._paper_votes += 1
            if self._paper_votes >= self.debounce:
                self._paper_votes = 0
                self.paper_present = want
                ev = "PAPER_DETECTED" if want else "PAPER_REMOVED"
                return [make_event(ev, self.device_id, distance_cm=round(cm, 1))]
        else:
            self._paper_votes = 0
        return []

    def update_light(self, level: float) -> List[dict]:
        """level: 0.0 (dark) .. 1.0 (bright)."""
        if self.low_light_state is None:
            self.low_light_state = level < self.low_light
            return [self._light_event(level)]
        if self.low_light_state:
            want = not (level > self.low_light + self.light_hyst)
        else:
            want = level < self.low_light
        if want != self.low_light_state:
            self._light_votes += 1
            if self._light_votes >= self.debounce:
                self._light_votes = 0
                self.low_light_state = want
                return [self._light_event(level)]
        else:
            self._light_votes = 0
        return []

    def _light_event(self, level: float) -> dict:
        return make_event("LIGHT_STATUS", self.device_id,
                          status="LOW_LIGHT" if self.low_light_state else "NORMAL_LIGHT",
                          led=self.led_on, light_level=round(level, 3))

    def apply_command(self, cmd: str) -> List[dict]:
        if cmd in ("LED_ON", "LED_OFF", "LED_AUTO"):
            self.led_mode = cmd.split("_")[1]
            return [make_event("LIGHT_STATUS", self.device_id,
                               status="LOW_LIGHT" if self.low_light_state else "NORMAL_LIGHT",
                               led=self.led_on, led_mode=self.led_mode)]
        if cmd == "PING":
            return [make_event("HEARTBEAT", self.device_id)]
        return []


class Transport:
    """WebSocket link to the backend (uses `websocket-client` if installed),
    with automatic HTTP POST fallback. Runs a background reader thread that
    passes server commands to `on_command`."""

    def __init__(self, ws_url: str, http_url: str, on_command: Callable[[str], None],
                 reconnect_s: float = 3.0, log=print):
        self.ws_url, self.http_url = ws_url, http_url
        self.on_command, self.reconnect_s, self.log = on_command, reconnect_s, log
        self.ws = None
        self._lock = threading.Lock()
        self._stop = threading.Event()
        try:
            import websocket  # websocket-client
            self._wslib = websocket
        except ImportError:
            self._wslib = None
            self.log("[transport] websocket-client not installed -> HTTP POST only")
        if self._wslib:
            threading.Thread(target=self._reader, daemon=True).start()

    @property
    def connected(self) -> bool:
        return self.ws is not None

    def _reader(self):
        while not self._stop.is_set():
            try:
                ws = self._wslib.create_connection(self.ws_url, timeout=10)
                ws.settimeout(None)
                with self._lock:
                    self.ws = ws
                self.log(f"[transport] connected {self.ws_url}")
                while not self._stop.is_set():
                    msg = ws.recv()
                    if not msg:
                        break
                    try:
                        data = json.loads(msg)
                    except ValueError:
                        continue
                    if "command" in data:
                        self.on_command(data["command"])
            except Exception as exc:  # noqa: BLE001
                self.log(f"[transport] websocket down ({exc.__class__.__name__}); retry in {self.reconnect_s}s")
            with self._lock:
                self.ws = None
            self._stop.wait(self.reconnect_s)

    def send(self, event: dict) -> bool:
        payload = json.dumps(event)
        with self._lock:
            ws = self.ws
        if ws is not None:
            try:
                ws.send(payload)
                return True
            except Exception:  # noqa: BLE001
                with self._lock:
                    self.ws = None
        try:  # HTTP fallback
            req = urllib.request.Request(self.http_url, data=payload.encode(),
                                         headers={"Content-Type": "application/json"})
            urllib.request.urlopen(req, timeout=5).read()
            return True
        except Exception as exc:  # noqa: BLE001
            self.log(f"[transport] send failed: {exc}")
            return False

    def close(self):
        self._stop.set()
        with self._lock:
            if self.ws:
                try:
                    self.ws.close()
                except Exception:  # noqa: BLE001
                    pass
