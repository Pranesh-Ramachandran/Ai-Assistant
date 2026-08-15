from __future__ import annotations

from pathlib import Path

import pytest


@pytest.fixture()
def registry(tmp_path, monkeypatch):
    import AI_Assistant.device_registry as dr

    monkeypatch.setattr(dr, "_REGISTRY_FILE", tmp_path / "paired_devices.json")
    return dr


def test_pairing_code_is_one_time(registry):
    pair = registry.create_pairing_code(
        name="Main laptop",
        device_type="windows",
        capabilities=["lock", "shutdown"],
    )

    claimed = registry.claim_pairing_code(
        code=pair["code"],
        name="Main laptop",
        platform_name="windows",
    )

    assert claimed["device"]["name"] == "Main laptop"
    assert claimed["device"]["device_type"] == "windows"
    assert "device_token" in claimed

    with pytest.raises(ValueError):
        registry.claim_pairing_code(code=pair["code"], name="Second device")


def test_heartbeat_requires_matching_device_token(registry):
    created = registry.register_device(name="Phone", device_type="android")
    device_id = created["device"]["id"]

    with pytest.raises(PermissionError):
        registry.heartbeat(
            device_id=device_id,
            device_token="wrong-token",
            status="online",
        )

    updated = registry.heartbeat(
        device_id=device_id,
        device_token=created["device_token"],
        status="online",
        metadata={"battery": 80},
    )

    assert updated["status"] == "online"
    assert updated["last_seen"] is not None
    assert updated["metadata"]["battery"] == 80


def test_revoke_removes_device(registry):
    created = registry.register_device(name="Tablet")
    device_id = created["device"]["id"]

    assert len(registry.list_devices()) == 1
    assert registry.revoke_device(device_id) is True
    assert registry.list_devices() == []
    assert registry.revoke_device(device_id) is False
