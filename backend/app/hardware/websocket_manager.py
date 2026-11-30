"""WebSocket hub between the Raspberry Pi (role=device) and mobile apps
(role=client).

Event contract (JSON):
  device -> server -> clients
    {"event": "PAPER_DETECTED", "device_id": "...", "timestamp": "...", "distance_cm": 9.1}
    {"event": "PAPER_REMOVED",  "device_id": "...", "timestamp": "..."}
    {"event": "LIGHT_STATUS",   "device_id": "...", "timestamp": "...", "status": "LOW_LIGHT"|"NORMAL_LIGHT", "led": true}
    {"event": "HEARTBEAT",      "device_id": "...", "timestamp": "..."}
  client -> server -> devices
    {"command": "LED_ON" | "LED_OFF" | "LED_AUTO" | "PING"}
  server -> clients
    {"event": "DEVICE_STATUS", "devices": [...], "timestamp": "..."}
    {"event": "SCAN_COMPLETED", "submission_id": 1, "percentage": 80.0, ...}
"""
from __future__ import annotations

import asyncio
import json
from datetime import datetime, timezone
from typing import Any, Dict, Set

from fastapi import WebSocket

KNOWN_EVENTS = {"PAPER_DETECTED", "PAPER_REMOVED", "LIGHT_STATUS", "HEARTBEAT", "DEVICE_ERROR"}
KNOWN_COMMANDS = {"LED_ON", "LED_OFF", "LED_AUTO", "PING"}


def now_iso() -> str:
    return datetime.now(timezone.utc).isoformat()


class HardwareManager:
    def __init__(self):
        self.devices: Dict[WebSocket, str] = {}
        self.clients: Set[WebSocket] = set()
        self.last_state: Dict[str, Dict[str, Any]] = {}
        self._lock = asyncio.Lock()

    async def connect(self, ws: WebSocket, role: str, device_id: str = "unknown"):
        await ws.accept()
        async with self._lock:
            if role == "device":
                self.devices[ws] = device_id
                self.last_state.setdefault(device_id, {})["connected"] = True
            else:
                self.clients.add(ws)
        await self.broadcast_status()

    async def disconnect(self, ws: WebSocket):
        async with self._lock:
            dev = self.devices.pop(ws, None)
            self.clients.discard(ws)
            if dev:
                self.last_state.setdefault(dev, {})["connected"] = False
        await self.broadcast_status()

    def status(self) -> dict:
        return {"event": "DEVICE_STATUS", "timestamp": now_iso(),
                "devices": [{"device_id": k, **v} for k, v in self.last_state.items()],
                "connected_devices": len(self.devices), "connected_clients": len(self.clients)}

    async def _send(self, targets, payload: dict):
        dead = []
        msg = json.dumps(payload, default=str)
        for ws in list(targets):
            try:
                await ws.send_text(msg)
            except Exception:  # noqa: BLE001
                dead.append(ws)
        for ws in dead:
            self.devices.pop(ws, None)
            self.clients.discard(ws)

    async def broadcast_status(self):
        await self._send(self.clients, self.status())

    async def broadcast_to_clients(self, payload: dict):
        await self._send(self.clients, payload)

    def validate_event(self, data: dict) -> dict:
        ev = data.get("event")
        if ev not in KNOWN_EVENTS:
            raise ValueError(f"Unknown event: {ev!r}")
        data.setdefault("timestamp", now_iso())
        data.setdefault("device_id", "unknown")
        if ev == "LIGHT_STATUS" and data.get("status") not in ("LOW_LIGHT", "NORMAL_LIGHT"):
            raise ValueError("LIGHT_STATUS requires status LOW_LIGHT|NORMAL_LIGHT")
        return data

    async def handle_device_event(self, data: dict) -> dict:
        data = self.validate_event(dict(data))
        st = self.last_state.setdefault(data["device_id"], {})
        st["last_seen"] = data["timestamp"]
        if data["event"] == "PAPER_DETECTED":
            st["paper_present"] = True
        elif data["event"] == "PAPER_REMOVED":
            st["paper_present"] = False
        elif data["event"] == "LIGHT_STATUS":
            st["light"] = data["status"]
            st["led"] = bool(data.get("led"))
        if data["event"] != "HEARTBEAT":
            await self.broadcast_to_clients(data)
        return data

    async def handle_client_command(self, data: dict):
        cmd = data.get("command")
        if cmd not in KNOWN_COMMANDS:
            raise ValueError(f"Unknown command: {cmd!r}")
        await self._send(self.devices.keys(), {"command": cmd, "timestamp": now_iso()})


manager = HardwareManager()
