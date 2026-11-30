"""Emergency lockdown state for trusted JARVIS devices.

This module does not force operating-system actions by itself. It records an
auditable lockdown state that paired device agents can poll and enforce locally.
"""

from __future__ import annotations

import collections
import hashlib
import json
import logging
import os
import platform
import re
import threading
import time
import uuid
from pathlib import Path
from typing import Any

_logger = logging.getLogger('jarvis.emergency')

_BASE = Path(__file__).resolve().parent
_STATE_FILE = Path(os.getenv("JARVIS_EMERGENCY_STATE", _BASE / "emergency_state.json"))
_LOCK = threading.RLock()
_DEFAULT_CODE = ""


class _FailedAttemptTracker:
    def __init__(self) -> None:
        self._lock = threading.RLock()
        self._attempts: collections.deque[int] = collections.deque()

    def check(self) -> None:
        max_attempts = int(os.getenv("JARVIS_EMERGENCY_MAX_ATTEMPTS", "5"))
        window = int(os.getenv("JARVIS_EMERGENCY_ATTEMPT_WINDOW", "60"))
        lockout = int(os.getenv("JARVIS_EMERGENCY_LOCKOUT_SECS", "300"))
        now = _now()

        with self._lock:
            while self._attempts and now - self._attempts[0] > max(window, lockout):
                self._attempts.popleft()

            if len(self._attempts) >= max_attempts:
                start_of_window = self._attempts[-max_attempts]
                end_of_window = self._attempts[-1]
                if end_of_window - start_of_window <= window:
                    if now - end_of_window < lockout:
                        _logger.critical('Emergency code brute-force lockout triggered')
                        raise PermissionError(f'Too many failed attempts, locked out for {lockout} seconds')

    def record_failure(self) -> None:
        with self._lock:
            self._attempts.append(_now())

    def record_success(self) -> None:
        with self._lock:
            self._attempts.clear()


_ATTEMPT_TRACKER = _FailedAttemptTracker()


def _now() -> int:
    return int(time.time())


def _hash(value: str) -> str:
    return hashlib.sha256(str(value).encode("utf-8")).hexdigest()


def _compute_state_hash(state: dict[str, Any]) -> str:
    tmp = dict(state)
    tmp.pop("state_hash", None)
    serialized = json.dumps(tmp, sort_keys=True)
    return hashlib.sha256(serialized.encode("utf-8")).hexdigest()


_DEFAULT_CODE = "01001011"
_DEFAULT_RECOVERY_CODE = "RECOVER-01001011"


def _configured_code_hash() -> str:
    explicit_hash = os.getenv("JARVIS_EMERGENCY_CODE_HASH", "").strip()
    if explicit_hash:
        return explicit_hash
    code = os.getenv("JARVIS_EMERGENCY_CODE", _DEFAULT_CODE).strip()
    if not code:
        code = _DEFAULT_CODE
    return _hash(code)


def _configured_recovery_hash() -> str:
    explicit_hash = os.getenv("JARVIS_EMERGENCY_RECOVERY_HASH", "").strip()
    if explicit_hash:
        return explicit_hash
    code = os.getenv("JARVIS_EMERGENCY_RECOVERY_CODE", _DEFAULT_RECOVERY_CODE).strip()
    return _hash(code) if code else ""


def _verify_code(code: str) -> bool:
    return _hash(str(code or "").strip()) == _configured_code_hash()


def _verify_recovery_code(code: str) -> bool:
    recovery_hash = _configured_recovery_hash()
    if not recovery_hash:
        return False
    return _hash(str(code or "").strip()) == recovery_hash


def _clean_text(value: str, fallback: str, limit: int = 120) -> str:
    text = re.sub(r"\s+", " ", str(value or "").strip())
    return (text or fallback)[:limit]


def _default_actions_for_level(level: int) -> list[str]:
    if level <= 1:
        return ["lock"]
    if level == 2:
        return ["lock", "network_restrict"]
    return ["lock", "shutdown"]


def _clean_actions(values: Any, level: int) -> list[str]:
    allowed = {"lock", "shutdown", "network_restrict", "logout"}
    if not values:
        values = _default_actions_for_level(level)
    if isinstance(values, str):
        values = [v.strip() for v in values.split(",")]
    actions: list[str] = []
    for value in values:
        action = str(value or "").strip().lower()
        if action in allowed and action not in actions:
            actions.append(action)
    return actions or _default_actions_for_level(level)


def _empty_state() -> dict[str, Any]:
    return {
        "version": 1,
        "active": False,
        "protocol": "01001011",
        "level": 0,
        "actions": [],
        "activation_id": "",
        "triggered_by": "",
        "reason": "",
        "activated_at": None,
        "deactivated_at": None,
        "expires_at": None,
        "updated_at": _now(),
        "event_log": [],
        "state_hash": "",
    }


def _load_state() -> dict[str, Any]:
    if not _STATE_FILE.exists():
        return _empty_state()
    try:
        data = json.loads(_STATE_FILE.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError):
        return _empty_state()
    if not isinstance(data, dict):
        return _empty_state()
    stored_hash = data.get("state_hash", "")
    base = _empty_state()
    base.update(data)

    if stored_hash:
        expected_hash = _compute_state_hash(base)
        if stored_hash != expected_hash:
            _logger.warning("Emergency state hash mismatch")
            return _empty_state()

    return base


def _save_state(data: dict[str, Any]) -> None:
    data["state_hash"] = _compute_state_hash(data)
    _STATE_FILE.parent.mkdir(parents=True, exist_ok=True)
    tmp = _STATE_FILE.with_suffix(_STATE_FILE.suffix + ".tmp")
    tmp.write_text(json.dumps(data, indent=2, sort_keys=True), encoding="utf-8")
    os.replace(tmp, _STATE_FILE)
    if platform.system() != "Windows":
        os.chmod(_STATE_FILE, 0o600)


def _log_event(state: dict[str, Any], action: str, actor: str, detail: str = "") -> None:
    events = list(state.get("event_log") or [])
    events.append({
        "ts": _now(),
        "action": action,
        "actor": _clean_text(actor, "unknown", 80),
        "detail": _clean_text(detail, "", 200),
    })
    state["event_log"] = events[-100:]


def status() -> dict[str, Any]:
    with _LOCK:
        state = _load_state()
        if state.get("active") and state.get("expires_at"):
            if _now() >= state["expires_at"]:
                state["active"] = False
        return state


def activate(
    *,
    code: str,
    level: int = 1,
    actions: Any = None,
    triggered_by: str = "unknown",
    reason: str = "",
    timeout_seconds: int = 0,
) -> dict[str, Any]:
    _ATTEMPT_TRACKER.check()
    if not _verify_code(code):
        _ATTEMPT_TRACKER.record_failure()
        raise PermissionError("Invalid emergency code")
    _ATTEMPT_TRACKER.record_success()

    level = max(1, min(3, int(level or 1)))
    now = _now()
    with _LOCK:
        state = _load_state()
        
        is_active = state.get("active")
        if is_active and state.get("expires_at") and now >= state["expires_at"]:
            is_active = False

        if not is_active:
            if state.get("deactivated_at"):
                cooldown = int(os.getenv("JARVIS_EMERGENCY_COOLDOWN_SECS", "30"))
                wait_time = cooldown - (now - state["deactivated_at"])
                if wait_time > 0:
                    raise PermissionError(f'Emergency cooldown active, wait {wait_time} more seconds')
            state["activation_id"] = uuid.uuid4().hex
            state["activated_at"] = now
            
        state.update({
            "active": True,
            "protocol": "01001011",
            "level": level,
            "actions": _clean_actions(actions, level),
            "triggered_by": _clean_text(triggered_by, "unknown", 80),
            "reason": _clean_text(reason, "", 200),
            "deactivated_at": None,
            "updated_at": now,
        })
        
        if timeout_seconds > 0:
            state["expires_at"] = now + timeout_seconds
        else:
            state["expires_at"] = None

        _log_event(state, "activate", triggered_by, f"level={level}")
        _save_state(state)
        
        _logger.warning('Emergency protocol ACTIVATED level=%d by=%s reason=%s', level, triggered_by, reason)

        # Enforce real OS lock + fullscreen ASTRA Lockdown Shield on Windows PC when triggered at level >= 2
        if level >= 2:
            _enforce_os_lockdown()

        return state


def _enforce_os_lockdown() -> None:
    """Lock the Windows workstation and launch the fullscreen Lockdown Shield."""
    if os.name != "nt":
        return
    try:
        import ctypes
        ctypes.windll.user32.LockWorkStation()
        _logger.warning("Windows workstation locked via LockWorkStation()")
    except Exception as lock_err:
        _logger.warning("Could not lock Windows workstation: %s", lock_err)
    try:
        import subprocess
        import sys
        shield_script = Path(__file__).resolve().parent / "lockdown_shield.py"
        if shield_script.exists():
            subprocess.Popen(
                [sys.executable, str(shield_script)],
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                creationflags=getattr(subprocess, "DETACHED_PROCESS", 0),
            )
            _logger.warning("Launched ASTRA fullscreen Lockdown Shield (%s)", shield_script)
    except Exception as shield_err:
        _logger.warning("Could not launch lockdown shield: %s", shield_err)


def enforce_if_active(actor: str = "boot_watchdog") -> bool:
    """Re-enforce lockdown after an unexpected reboot or forced power-off.

    Returns True if emergency lockdown was active and re-enforced.
    """
    with _LOCK:
        state = status()
        if not state.get("active"):
            return False
        level = int(state.get("level") or 1)
        _log_event(state, "boot_reenforce", actor, f"Re-enforced after restart (level={level})")
        state["updated_at"] = _now()
        _save_state(state)
    _logger.warning("Emergency protocol still active at startup (level=%d) — re-enforcing!", level)
    _enforce_os_lockdown()
    return True


def deactivate(*, recovery_code: str = "", actor: str = "unknown", force: bool = False) -> dict[str, Any]:
    if not force and not _verify_recovery_code(recovery_code):
        raise PermissionError("Invalid recovery code")
    now = _now()
    with _LOCK:
        state = _load_state()
        if not state.get("active"):
            return state
        state.update({
            "active": False,
            "level": 0,
            "actions": [],
            "deactivated_at": now,
            "updated_at": now,
        })
        _log_event(state, "deactivate", actor)
        _save_state(state)
        
        _logger.warning('Emergency protocol DEACTIVATED by=%s', actor)
        return state


def escalate(
    *,
    code: str,
    level: int,
    actions: Any = None,
    actor: str = "unknown",
    reason: str = "",
) -> dict[str, Any]:
    _ATTEMPT_TRACKER.check()
    if not _verify_code(code):
        _ATTEMPT_TRACKER.record_failure()
        raise PermissionError("Invalid emergency code")
    _ATTEMPT_TRACKER.record_success()

    level = int(level)
    now = _now()
    with _LOCK:
        state = _load_state()
        
        is_active = state.get("active")
        if is_active and state.get("expires_at") and now >= state["expires_at"]:
            is_active = False
            
        if not is_active:
            raise ValueError('Protocol is not active')
            
        current_level = int(state.get("level", 0))
        if level <= current_level:
            raise ValueError('Can only escalate to a higher level')
            
        state.update({
            "level": level,
            "actions": _clean_actions(actions, level),
            "reason": _clean_text(reason, "", 200),
            "updated_at": now,
        })
        _log_event(state, "escalate", actor, f"level={level}")
        _save_state(state)
        
        _logger.warning('Emergency protocol ESCALATED to level=%d by=%s', level, actor)
        return state


def device_instruction(device: dict[str, Any] | None = None) -> dict[str, Any]:
    state = status()
    device = device or {}
    supported = set(device.get("capabilities") or [])
    actions = [a for a in state.get("actions", []) if not supported or a in supported]
    return {
        "active": bool(state.get("active")),
        "activation_id": state.get("activation_id", ""),
        "protocol": state.get("protocol", "01001011"),
        "level": int(state.get("level") or 0),
        "actions": actions if state.get("active") else [],
        "reason": state.get("reason", ""),
        "updated_at": state.get("updated_at"),
        "poll_after_seconds": 5 if state.get("active") else 15,
    }


def verify_recovery(recovery_code: str) -> bool:
    """Validate a recovery code without deactivating the protocol.

    Used by device agents to verify a locally-entered recovery code before
    clearing their persistent lockdown file. This is safer than exposing the
    full deactivate() call because it does not alter server state.
    """
    return _verify_recovery_code(recovery_code)


def handle_api_request(data: dict[str, Any]) -> dict[str, Any]:
    """Handle incoming /api/emergency actions from the grid server."""
    action = str(data.get("action", "status")).lower()
    try:
        if action == "status":
            res = status()
            return {"ok": True, "success": True, "emergency": res, **res}
        elif action == "activate":
            res = activate(
                code=str(data.get("code", "")),
                level=int(data.get("level", 1)),
                actions=data.get("actions"),
                triggered_by=str(data.get("triggered_by", "unknown")),
                reason=str(data.get("reason", "")),
                timeout_seconds=int(data.get("timeout_seconds", 0)),
            )
            return {"ok": True, "success": True, "emergency": res, **res}
        elif action == "biometric_activate":
            reason = str(data.get("reason", ""))
            if data.get("face_image_b64"):
                reason += " [biometric:face]"
            if data.get("voice_sample_b64"):
                reason += " [biometric:voice]"
            res = activate(
                code=str(data.get("code", "")),
                level=int(data.get("level", 1)),
                actions=data.get("actions"),
                triggered_by=str(data.get("triggered_by", "unknown")),
                reason=reason.strip(),
                timeout_seconds=int(data.get("timeout_seconds", 0)),
            )
            return {"ok": True, "success": True, "emergency": res, **res}
        elif action == "deactivate":
            res = deactivate(
                recovery_code=str(data.get("recovery_code", "")),
                actor=str(data.get("actor", "unknown")),
                force=bool(data.get("force", False)),
            )
            return {"ok": True, "success": True, "emergency": res, **res}
        elif action == "escalate":
            res = escalate(
                code=str(data.get("code", "")),
                level=int(data.get("level", 2)),
                actions=data.get("actions"),
                actor=str(data.get("actor", "unknown")),
                reason=str(data.get("reason", "")),
            )
            return {"ok": True, "success": True, "emergency": res, **res}
        elif action == "device_instruction":
            res = device_instruction(data.get("device"))
            return {"ok": True, "success": True, **res}
        elif action == "verify_recovery":
            return {"ok": True, "success": True, "valid": verify_recovery(str(data.get("recovery_code", "")))}
        else:
            return {"error": f"Unknown action: {action}", "ok": False, "success": False}
    except Exception as e:
        return {"error": str(e), "ok": False, "success": False}


if __name__ == "__main__":
    import sys
    if "--enforce" in sys.argv:
        enforced = enforce_if_active("windows_boot_guard")
        print(f"Emergency boot guard enforced={enforced}")
    else:
        print(json.dumps(status(), indent=2))


