"""Hardware event logic, the Pi's WebSocket server, simulator and the
(optional) backend hub. Simulated only - no real GPIO."""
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
    sim = Simulator(serve=False, log=lambda *_: None)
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


# ---------------------------------------------------------------------------
# v2: the phone app connects DIRECTLY to the Pi's WebSocket server
# ---------------------------------------------------------------------------
def _app_client(port):
    from websockets.sync.client import connect
    return connect(f"ws://127.0.0.1:{port}/?role=app", open_timeout=5)


def _recv(ws, timeout=3):
    import json
    return json.loads(ws.recv(timeout=timeout))


def test_pi_server_app_receives_events_and_sends_commands():
    from sensor_simulator import Simulator
    sim = Simulator(port=0, host="127.0.0.1", log=lambda *_: None)
    try:
        with _app_client(sim.port) as app:
            hb = _recv(app)  # snapshot on connect
            assert hb["event"] == "HEARTBEAT" and hb["device_id"] == "SMARTGRADE_SIM_01"
            sim.tick(1)
            assert _recv(app)["event"] == "LIGHT_STATUS"
            sim.place_paper()
            ev = _recv(app)
            assert ev["event"] == "PAPER_DETECTED" and "timestamp" in ev
            sim.low_light()
            ev = _recv(app)
            assert ev["status"] == "LOW_LIGHT" and ev["led"] is True and sim.sensors.led
            # app -> Pi commands
            import json, time
            app.send(json.dumps({"command": "PING"}))
            ev = _recv(app)
            assert ev["event"] == "HEARTBEAT" and ev["paper_present"] is True and ev["light"] == "LOW_LIGHT"
            app.send(json.dumps({"command": "LED_OFF"}))
            ev = _recv(app)
            assert ev["led"] is False and ev["led_mode"] == "OFF"
            app.send(json.dumps({"command": "REBOOT"}))
            assert _recv(app)["event"] == "ERROR"
            app.send("not json")
            assert _recv(app)["event"] == "ERROR"
            assert sim.server.client_count == 1
    finally:
        sim.close()


def test_pi_power_off_closes_app_connection():
    from websockets.exceptions import ConnectionClosed
    from sensor_simulator import Simulator
    sim = Simulator(port=0, host="127.0.0.1", log=lambda *_: None)
    port = sim.port
    with _app_client(port) as app:
        _recv(app)
        sim.power_off()
        with pytest.raises((ConnectionClosed, TimeoutError)):
            for _ in range(5):
                _recv(app, timeout=2)
    # Pi is gone: new connections are refused
    with pytest.raises(Exception):
        _app_client(port)
    sim.close()


def test_two_apps_receive_same_event():
    from sensor_simulator import Simulator
    sim = Simulator(port=0, host="127.0.0.1", log=lambda *_: None)
    try:
        with _app_client(sim.port) as a, _app_client(sim.port) as b:
            _recv(a), _recv(b)            # connect snapshots
            sim.tick(1)                   # first reading always reports the light level
            _recv(a), _recv(b)
            sim.place_paper()
            assert _recv(a)["event"] == _recv(b)["event"] == "PAPER_DETECTED"
    finally:
        sim.close()


def test_controller_cleans_up_if_websocket_port_is_busy(monkeypatch):
    from unittest.mock import Mock
    import pytest
    import raspberry_controller as controller

    driver = Mock()
    monkeypatch.setattr(controller, "GPIODrivers", lambda: driver)
    monkeypatch.setattr(controller.EventServer, "start", Mock(side_effect=OSError("port busy")))
    with pytest.raises(OSError, match="port busy"):
        controller.run()
    driver.cleanup.assert_called_once_with()
