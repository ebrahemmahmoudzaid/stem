"""Hardware event logic, simulator and WebSocket hub (simulated - no real GPIO)."""
import importlib

import pytest


def test_controller_imports_without_gpio():
    mod = importlib.import_module("raspberry_controller")
    with pytest.raises(RuntimeError):
        mod.GPIODrivers()  # not on a Pi -> clean error, no crash at import


def test_paper_debounce_and_hysteresis():
    from smartgrade_events import ControllerLogic
    lg = ControllerLogic("T", paper_cm=12, paper_hyst=3, debounce=3)
    assert lg.update_distance(8) == [] and lg.update_distance(8) == []
    ev = lg.update_distance(8)
    assert ev[0]["event"] == "PAPER_DETECTED" and ev[0]["device_id"] == "T" and "timestamp" in ev[0]
    # 13 cm is inside the hysteresis band -> still present
    assert all(lg.update_distance(13) == [] for _ in range(5)) and lg.paper_present
    for _ in range(2):
        assert lg.update_distance(None) == []
    assert lg.update_distance(None)[0]["event"] == "PAPER_REMOVED"
    # noise spike does not trigger
    lg.update_distance(5); lg.update_distance(40)
    assert not lg.paper_present


def test_light_led_logic():
    from smartgrade_events import ControllerLogic
    lg = ControllerLogic("T", debounce=2, low_light=0.35)
    ev = lg.update_light(0.9)
    assert ev[0]["status"] == "NORMAL_LIGHT" and ev[0]["led"] is False
    lg.update_light(0.1)
    ev = lg.update_light(0.1)
    assert ev[0] == {**ev[0], "event": "LIGHT_STATUS", "status": "LOW_LIGHT", "led": True}
    assert lg.led_on
    lg.apply_command("LED_OFF")
    assert not lg.led_on
    lg.apply_command("LED_AUTO")
    assert lg.led_on


def test_simulator_offline_sequence():
    from sensor_simulator import Simulator
    sim = Simulator("unused", send=False)
    sim.tick(1)
    sim.low_light(); sim.place_paper(); sim.remove_paper(); sim.normal_light()
    names = [(e["event"], e.get("status")) for e in sim.sent]
    assert names == [("LIGHT_STATUS", "NORMAL_LIGHT"), ("LIGHT_STATUS", "LOW_LIGHT"),
                     ("PAPER_DETECTED", None), ("PAPER_REMOVED", None), ("LIGHT_STATUS", "NORMAL_LIGHT")]
    assert sim.sent[1]["led"] is True and sim.sent[-1]["led"] is False


def test_websocket_device_to_client_relay(client):
    with client.websocket_connect("/ws/hardware?role=client") as app_ws:
        assert app_ws.receive_json()["event"] == "DEVICE_STATUS"
        with client.websocket_connect("/ws/hardware?role=device&device_id=PI_TEST") as dev:
            assert app_ws.receive_json()["connected_devices"] == 1
            dev.send_json({"event": "PAPER_DETECTED", "device_id": "PI_TEST"})
            msg = app_ws.receive_json()
            assert msg["event"] == "PAPER_DETECTED" and msg["device_id"] == "PI_TEST"
            dev.send_json({"event": "LIGHT_STATUS", "device_id": "PI_TEST", "status": "LOW_LIGHT", "led": True})
            assert app_ws.receive_json()["status"] == "LOW_LIGHT"
            # app -> device command
            app_ws.send_json({"command": "LED_ON"})
            assert dev.receive_json()["command"] == "LED_ON"
            # invalid event is rejected, not relayed
            dev.send_json({"event": "BOGUS"})
            assert dev.receive_json()["event"] == "ERROR"
        st = client.get("/api/hardware/status").json()
        dev_state = next(d for d in st["devices"] if d["device_id"] == "PI_TEST")
        assert dev_state["paper_present"] is True and dev_state["light"] == "LOW_LIGHT" and dev_state["connected"] is False


def test_http_event_fallback(client):
    r = client.post("/api/hardware/events", json={"event": "PAPER_REMOVED", "device_id": "PI_HTTP"})
    assert r.status_code == 200 and r.json()["event"] == "PAPER_REMOVED"
    assert client.post("/api/hardware/events", json={"event": "LIGHT_STATUS", "status": "x"}).status_code == 422
