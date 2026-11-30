"""Trusted device registry for JARVIS pairing and future lockdown agents."""

from __future__ import annotations

import hashlib
import hmac
import json
import os
import platform
import re
import secrets
import threading
import time
import uuid
from pathlib import Path
from typing import Any


_BASE = Path(__file__).resolve().parent
_REGISTRY_FILE = Path(os.getenv("JARVIS_DEVICE_REGISTRY", _BASE / "paired_devices.json"))
_LOCK = threading.RLock()
_CODE_ALPHABET = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
_DEFAULT_CAPABILITIES = ("lock", "shutdown", "status")
_CAPABILITY_RE = re.compile(r"^[a-z][a-z0-9_-]{0,31}$")


def _now() -> int:
    return int(time.time())


def _hash_secret(value: str) -> str:
    return hashlib.sha256(value.encode("utf-8")).hexdigest()


def _normalize_code(code: str) -> str:
    return re.sub(r"[^A-Z0-9]", "", str(code or "").upper())


def _clean_text(value: str, fallback: str, limit: int = 80) -> str:
    text = re.sub(r"\s+", " ", str(value or "").strip())
    return (text or fallback)[:limit]


def _clean_capabilities(values: Any) -> list[str]:
    if not values:
        values = _DEFAULT_CAPABILITIES
    if isinstance(values, str):
        values = [v.strip() for v in values.split(",")]
    cleaned: list[str] = []
    for value in values:
        cap = str(value or "").strip().lower()
        if cap and _CAPABILITY_RE.fullmatch(cap) and cap not in cleaned:
            cleaned.append(cap)
    return cleaned or list(_DEFAULT_CAPABILITIES)


def _empty_store() -> dict[str, Any]:
    return {"version": 1, "devices": {}, "pairing_codes": {}}


def _load_store() -> dict[str, Any]:
    if not _REGISTRY_FILE.exists():
        return _empty_store()
    try:
        data = json.loads(_REGISTRY_FILE.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError):
        return _empty_store()
    if not isinstance(data, dict):
        return _empty_store()
    data.setdefault("version", 1)
    data.setdefault("devices", {})
    data.setdefault("pairing_codes", {})
    return data


def _save_store(data: dict[str, Any]) -> None:
    _REGISTRY_FILE.parent.mkdir(parents=True, exist_ok=True)
    tmp = _REGISTRY_FILE.with_suffix(_REGISTRY_FILE.suffix + ".tmp")
    tmp.write_text(json.dumps(data, indent=2, sort_keys=True), encoding="utf-8")
    os.replace(tmp, _REGISTRY_FILE)
    if platform.system() != "Windows":
        os.chmod(_REGISTRY_FILE, 0o600)


def _public_device(device: dict[str, Any]) -> dict[str, Any]:
    return {k: v for k, v in device.items() if k != "token_hash"}


def _prune_pairing_codes(data: dict[str, Any]) -> None:
    now = _now()
    data["pairing_codes"] = {
        key: value
        for key, value in data.get("pairing_codes", {}).items()
        if int(value.get("expires_at", 0)) > now
    }


def create_pairing_code(
    *,
    name: str = "",
    device_type: str = "unknown",
    capabilities: Any = None,
    ttl_seconds: int = 300,
) -> dict[str, Any]:
    """Create a short-lived pairing code. The plaintext code is returned once."""
    ttl = max(60, min(1800, int(ttl_seconds or 300)))
    raw = "".join(secrets.choice(_CODE_ALPHABET) for _ in range(10))
    display_code = f"{raw[:5]}-{raw[5:]}"
    code_hash = _hash_secret(raw)
    expires_at = _now() + ttl

    pending = {
        "id": uuid.uuid4().hex,
        "name": _clean_text(name, "", 80),
        "device_type": _clean_text(device_type, "unknown", 32).lower(),
        "capabilities": _clean_capabilities(capabilities),
        "created_at": _now(),
        "expires_at": expires_at,
    }

    with _LOCK:
        data = _load_store()
        _prune_pairing_codes(data)
        data["pairing_codes"][code_hash] = pending
        _save_store(data)

    return {
        "pairing_id": pending["id"],
        "code": display_code,
        "expires_at": expires_at,
        "ttl_seconds": ttl,
    }


def register_device(
    *,
    name: str,
    device_type: str = "unknown",
    platform_name: str = "",
    address: str = "",
    capabilities: Any = None,
    metadata: dict[str, Any] | None = None,
) -> dict[str, Any]:
    """Manually trust a device and return its one-time device token."""
    device_id = uuid.uuid4().hex
    device_token = "jd_" + secrets.token_urlsafe(32)
    device = {
        "id": device_id,
        "name": _clean_text(name, "Unnamed device"),
        "device_type": _clean_text(device_type, "unknown", 32).lower(),
        "platform": _clean_text(platform_name, "unknown", 48),
        "address": _clean_text(address, "", 160),
        "capabilities": _clean_capabilities(capabilities),
        "metadata": metadata if isinstance(metadata, dict) else {},
        "paired_at": _now(),
        "last_seen": None,
        "status": "paired",
        "enabled": True,
        "token_hash": _hash_secret(device_token),
    }

    with _LOCK:
        data = _load_store()
        data["devices"][device_id] = device
        _save_store(data)

    return {"device": _public_device(device), "device_token": device_token}


def claim_pairing_code(
    *,
    code: str,
    name: str = "",
    platform_name: str = "",
    address: str = "",
    capabilities: Any = None,
    metadata: dict[str, Any] | None = None,
) -> dict[str, Any]:
    """Exchange a valid pairing code for a persisted trusted device."""
    normalized = _normalize_code(code)
    if len(normalized) < 8:
        raise ValueError("Invalid pairing code")
    code_hash = _hash_secret(normalized)

    with _LOCK:
        data = _load_store()
        _prune_pairing_codes(data)
        pending = data["pairing_codes"].pop(code_hash, None)
        if not pending:
            _save_store(data)
            raise ValueError("Pairing code is invalid or expired")

        device_id = uuid.uuid4().hex
        device_token = "jd_" + secrets.token_urlsafe(32)
        device = {
            "id": device_id,
            "name": _clean_text(name or pending.get("name"), "Paired device"),
            "device_type": _clean_text(pending.get("device_type"), "unknown", 32).lower(),
            "platform": _clean_text(platform_name, "unknown", 48),
            "address": _clean_text(address, "", 160),
            "capabilities": _clean_capabilities(capabilities or pending.get("capabilities")),
            "metadata": metadata if isinstance(metadata, dict) else {},
            "paired_at": _now(),
            "last_seen": None,
            "status": "paired",
            "enabled": True,
            "token_hash": _hash_secret(device_token),
        }
        data["devices"][device_id] = device
        _save_store(data)
        return {"device": _public_device(device), "device_token": device_token}


def list_devices() -> list[dict[str, Any]]:
    with _LOCK:
        data = _load_store()
        _prune_pairing_codes(data)
        _save_store(data)
        devices = [_public_device(d) for d in data.get("devices", {}).values()]
    return sorted(devices, key=lambda d: str(d.get("paired_at", "")), reverse=True)


def revoke_device(device_id: str) -> bool:
    device_id = str(device_id or "").strip()
    if not device_id:
        return False
    with _LOCK:
        data = _load_store()
        existed = data.get("devices", {}).pop(device_id, None) is not None
        if existed:
            _save_store(data)
        return existed


def heartbeat(
    *,
    device_id: str,
    device_token: str,
    status: str = "online",
    metadata: dict[str, Any] | None = None,
) -> dict[str, Any]:
    device_id = str(device_id or "").strip()
    device_token = str(device_token or "").strip()
    if not device_id or not device_token:
        raise PermissionError("Device id and token are required")

    with _LOCK:
        data = _load_store()
        device = data.get("devices", {}).get(device_id)
        if not device or not device.get("enabled", True):
            raise PermissionError("Device is not trusted")
        expected = str(device.get("token_hash") or "")
        if not hmac.compare_digest(expected, _hash_secret(device_token)):
            raise PermissionError("Invalid device token")
        device["last_seen"] = _now()
        device["status"] = _clean_text(status, "online", 32).lower()
        if isinstance(metadata, dict):
            device["metadata"] = {**device.get("metadata", {}), **metadata}
        _save_store(data)
        return _public_device(device)


def status_summary() -> dict[str, Any]:
    devices = list_devices()
    online = [d for d in devices if d.get("status") == "online"]
    return {
        "device_count": len(devices),
        "online_count": len(online),
        "devices": devices,
    }


def handle_api_request(data: dict[str, Any]) -> dict[str, Any]:
    """Handle incoming /api/devices actions from the grid server."""
    action = str(data.get("action", "list")).lower()
    try:
        if action == "list":
            return {"success": True, "ok": True, "devices": list_devices()}
        elif action == "register":
            res = register_device(
                name=str(data.get("name", "")),
                device_type=str(data.get("device_type", "unknown")),
                platform_name=str(data.get("platform", "")),
                address=str(data.get("address", "")),
                capabilities=data.get("capabilities"),
                metadata=data.get("metadata"),
            )
            res["success"] = True
            res["ok"] = True
            return res
        elif action == "create_pairing_code":
            res = create_pairing_code(
                name=str(data.get("name", "")),
                device_type=str(data.get("device_type", "unknown")),
                capabilities=data.get("capabilities"),
                ttl_seconds=int(data.get("ttl_seconds", 300)),
            )
            res["success"] = True
            res["ok"] = True
            return res
        elif action == "claim_pairing_code":
            res = claim_pairing_code(
                code=str(data.get("code", "")),
                name=str(data.get("name", "")),
                platform_name=str(data.get("platform", "")),
                address=str(data.get("address", "")),
                capabilities=data.get("capabilities"),
                metadata=data.get("metadata"),
            )
            res["success"] = True
            res["ok"] = True
            return res
        elif action == "revoke":
            device_id = str(data.get("device_id", ""))
            ok = revoke_device(device_id)
            return {"success": ok, "ok": ok, "device_id": device_id}
        elif action == "heartbeat":
            device = heartbeat(
                device_id=str(data.get("device_id", "")),
                device_token=str(data.get("device_token", "")),
                status=str(data.get("status", "online")),
                metadata=data.get("metadata"),
            )
            resp = {"success": True, "ok": True, "device": device}
            try:
                import emergency_protocol
                resp["emergency"] = emergency_protocol.status()
            except Exception:
                pass
            return resp
        elif action == "status":
            summary = status_summary()
            summary["success"] = True
            summary["ok"] = True
            return summary
        else:
            return {"error": f"Unknown action: {action}", "success": False, "ok": False}
    except Exception as e:
        return {"error": str(e), "success": False, "ok": False}


