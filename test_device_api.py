from __future__ import annotations

import http.client
import json
import sys
import threading
from pathlib import Path

import pytest


ROOT = Path(__file__).resolve().parent
AI_ASSISTANT = ROOT / "AI_Assistant"
if str(AI_ASSISTANT) not in sys.path:
    sys.path.insert(0, str(AI_ASSISTANT))


@pytest.fixture()
def device_api_server(tmp_path, monkeypatch):
    import device_registry
    import emergency_protocol
    import jarvis_grid_server as server_mod

    monkeypatch.setattr(device_registry, "_REGISTRY_FILE", tmp_path / "paired_devices.json")
    monkeypatch.setattr(emergency_protocol, "_STATE_FILE", tmp_path / "emergency_state.json")
    monkeypatch.setenv("JARVIS_EMERGENCY_CODE", "01001011")
    monkeypatch.setenv("JARVIS_EMERGENCY_RECOVERY_CODE", "recover-01001011")

    httpd = server_mod.BoundedThreadingHTTPServer(
        ("127.0.0.1", 0),
        server_mod.JarvisHandler,
        max_workers=4,
        metrics=server_mod.METRICS,
    )
    thread = threading.Thread(target=httpd.serve_forever, daemon=True)
    thread.start()
    try:
        yield httpd
    finally:
        httpd.shutdown()
        httpd.server_close()
        thread.join(timeout=5)


def _post(server, payload: dict):
    return _post_path(server, "/api/devices", payload)


def _post_path(server, path: str, payload: dict):
    body = json.dumps(payload).encode("utf-8")
    conn = http.client.HTTPConnection("127.0.0.1", server.server_port, timeout=10)
    try:
        conn.request(
            "POST",
            path,
            body=body,
            headers={"Content-Type": "application/json", "Content-Length": str(len(body))},
        )
        response = conn.getresponse()
        raw = response.read().decode("utf-8")
        data = json.loads(raw) if raw else {}
        if response.status == 409 and data.get("needs_confirm"):
            token = data.get("confirmation_token")
            if token:
                payload_confirm = dict(payload)
                payload_confirm["confirmation_token"] = token
                return _post_path(server, path, payload_confirm)
        return response.status, data
    finally:
        conn.close()


def test_devices_api_pair_claim_heartbeat_revoke(device_api_server):
    status, pair = _post(
        device_api_server,
        {
            "action": "create_pairing_code",
            "name": "Laptop",
            "device_type": "windows",
            "capabilities": ["lock", "shutdown"],
        },
    )
    assert status == 200
    assert pair["ok"] is True
    assert "-" in pair["code"]

    status, claimed = _post(
        device_api_server,
        {
            "action": "claim_pairing_code",
            "code": pair["code"],
            "name": "Phone",
            "platform": "android",
        },
    )
    assert status == 200
    assert claimed["ok"] is True
    assert claimed["device"]["name"] == "Phone"
    assert claimed["device"]["id"]
    assert claimed["device_token"].startswith("jd_")

    status, reused = _post(
        device_api_server,
        {
            "action": "claim_pairing_code",
            "code": pair["code"],
            "name": "Second phone",
        },
    )
    assert status == 400
    assert reused["ok"] is False

    status, heartbeat = _post(
        device_api_server,
        {
            "action": "heartbeat",
            "device_id": claimed["device"]["id"],
            "device_token": claimed["device_token"],
            "status": "online",
            "metadata": {"battery": 72},
        },
    )
    assert status == 200
    assert heartbeat["device"]["status"] == "online"
    assert heartbeat["device"]["metadata"]["battery"] == 72

    status, listed = _post(device_api_server, {"action": "list"})
    assert status == 200
    assert [d["id"] for d in listed["devices"]] == [claimed["device"]["id"]]

    status, revoked = _post(
        device_api_server,
        {"action": "revoke", "device_id": claimed["device"]["id"]},
    )
    assert status == 200
    assert revoked["ok"] is True

    status, listed = _post(device_api_server, {"action": "list"})
    assert status == 200
    assert listed["devices"] == []


def test_emergency_api_reaches_device_heartbeat(device_api_server):
    status, registered = _post(
        device_api_server,
        {
            "action": "register",
            "name": "Laptop",
            "device_type": "windows",
            "capabilities": ["lock", "shutdown"],
        },
    )
    assert status == 200

    status, active = _post_path(
        device_api_server,
        "/api/emergency",
        {
            "action": "activate",
            "code": "01001011",
            "level": 3,
            "actions": ["lock", "shutdown"],
            "triggered_by": "phone",
        },
    )
    assert status == 200
    assert active["emergency"]["active"] is True

    status, heartbeat = _post(
        device_api_server,
        {
            "action": "heartbeat",
            "device_id": registered["device"]["id"],
            "device_token": registered["device_token"],
            "status": "online",
        },
    )
    assert status == 200
    assert heartbeat["emergency"]["active"] is True
    assert heartbeat["emergency"]["actions"] == ["lock", "shutdown"]

    status, inactive = _post_path(
        device_api_server,
        "/api/emergency",
        {
            "action": "deactivate",
            "recovery_code": "recover-01001011",
            "actor": "phone",
        },
    )
    assert status == 200
    assert inactive["emergency"]["active"] is False
