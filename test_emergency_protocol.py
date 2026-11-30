from __future__ import annotations

import json
import threading
import time

import pytest


@pytest.fixture()
def protocol(tmp_path, monkeypatch):
    import AI_Assistant.emergency_protocol as ep

    monkeypatch.setattr(ep, "_STATE_FILE", tmp_path / "emergency_state.json")
    monkeypatch.setenv("JARVIS_EMERGENCY_CODE", "01001011")
    monkeypatch.setenv("JARVIS_EMERGENCY_RECOVERY_CODE", "recover-01001011")
    monkeypatch.setenv("JARVIS_EMERGENCY_COOLDOWN_SECS", "0")
    # Reset the attempt tracker so prior test runs don't leak lockout state
    ep._ATTEMPT_TRACKER.record_success()
    return ep


@pytest.fixture()
def protocol_with_cooldown(tmp_path, monkeypatch):
    """Protocol fixture with a 2-second cooldown for testing cooldown enforcement."""
    import AI_Assistant.emergency_protocol as ep

    monkeypatch.setattr(ep, "_STATE_FILE", tmp_path / "emergency_state.json")
    monkeypatch.setenv("JARVIS_EMERGENCY_CODE", "01001011")
    monkeypatch.setenv("JARVIS_EMERGENCY_RECOVERY_CODE", "recover-01001011")
    monkeypatch.setenv("JARVIS_EMERGENCY_COOLDOWN_SECS", "2")
    ep._ATTEMPT_TRACKER.record_success()
    return ep


# ── Test 1: Invalid activation code ──────────────────────────────────────────


def test_activate_invalid_code(protocol):
    """Wrong emergency code must raise PermissionError."""
    with pytest.raises(PermissionError, match="Invalid emergency code"):
        protocol.activate(code="wrong", level=1, triggered_by="test")


# ── Test 2: Valid activation ─────────────────────────────────────────────────


def test_activate_valid(protocol):
    """Correct code activates the protocol with expected state."""
    state = protocol.activate(
        code="01001011",
        level=3,
        actions=["lock", "shutdown"],
        triggered_by="phone",
        reason="test emergency",
    )
    assert state["active"] is True
    assert state["level"] == 3
    assert state["actions"] == ["lock", "shutdown"]
    assert state["activation_id"]
    assert state["triggered_by"] == "phone"
    assert state["reason"] == "test emergency"
    assert state["protocol"] == "01001011"
    assert state["activated_at"] is not None
    assert state["deactivated_at"] is None


# ── Test 3: Idempotent re-activation ─────────────────────────────────────────


def test_activate_idempotent(protocol):
    """Re-activating while already active keeps the same activation_id."""
    first = protocol.activate(code="01001011", level=1, triggered_by="test")
    second = protocol.activate(code="01001011", level=2, triggered_by="test")
    assert first["activation_id"] == second["activation_id"]
    assert second["level"] == 2


# ── Test 4: Escalation ──────────────────────────────────────────────────────


def test_escalate(protocol):
    """Escalation bumps level while preserving activation_id."""
    original = protocol.activate(code="01001011", level=1, triggered_by="test")
    escalated = protocol.escalate(
        code="01001011", level=2, actor="admin", reason="threat increased"
    )
    assert escalated["activation_id"] == original["activation_id"]
    assert escalated["activated_at"] == original["activated_at"]
    assert escalated["level"] == 2
    assert escalated["reason"] == "threat increased"


def test_escalate_requires_active(protocol):
    """Escalation on inactive protocol raises ValueError."""
    with pytest.raises(ValueError, match="not active"):
        protocol.escalate(code="01001011", level=2, actor="test")


def test_escalate_rejects_lower_level(protocol):
    """Cannot escalate to a lower or equal level."""
    protocol.activate(code="01001011", level=2, triggered_by="test")
    with pytest.raises(ValueError, match="higher level"):
        protocol.escalate(code="01001011", level=1, actor="test")
    with pytest.raises(ValueError, match="higher level"):
        protocol.escalate(code="01001011", level=2, actor="test")


# ── Test 5: Deactivation with invalid recovery code ─────────────────────────


def test_deactivate_invalid_recovery(protocol):
    """Wrong recovery code must raise PermissionError."""
    protocol.activate(code="01001011", level=1, triggered_by="test")
    with pytest.raises(PermissionError, match="Invalid recovery code"):
        protocol.deactivate(recovery_code="wrong", actor="test")


# ── Test 6: Valid deactivation ───────────────────────────────────────────────


def test_deactivate_valid(protocol):
    """Correct recovery code deactivates the protocol."""
    protocol.activate(code="01001011", level=2, triggered_by="test")
    state = protocol.deactivate(recovery_code="recover-01001011", actor="phone")
    assert state["active"] is False
    assert state["level"] == 0
    assert state["actions"] == []
    assert state["deactivated_at"] is not None


# ── Test 7: Force deactivation ───────────────────────────────────────────────


def test_deactivate_force(protocol):
    """Force bypass skips recovery code validation."""
    protocol.activate(code="01001011", level=1, triggered_by="test")
    state = protocol.deactivate(recovery_code="", actor="admin", force=True)
    assert state["active"] is False


# ── Test 8: Cooldown enforcement ─────────────────────────────────────────────


def test_cooldown_enforcement(protocol_with_cooldown):
    """Re-activation during cooldown window must be rejected."""
    ep = protocol_with_cooldown
    ep.activate(code="01001011", level=1, triggered_by="test")
    ep.deactivate(recovery_code="recover-01001011", actor="test")
    # Immediate re-activation should fail (cooldown is 2s)
    with pytest.raises(PermissionError, match="cooldown"):
        ep.activate(code="01001011", level=1, triggered_by="test")


def test_cooldown_expires(protocol_with_cooldown):
    """After cooldown expires, re-activation should succeed."""
    ep = protocol_with_cooldown
    ep.activate(code="01001011", level=1, triggered_by="test")
    ep.deactivate(recovery_code="recover-01001011", actor="test")
    time.sleep(2.1)
    state = ep.activate(code="01001011", level=1, triggered_by="test")
    assert state["active"] is True


# ── Test 9: Auto-timeout ────────────────────────────────────────────────────


def test_auto_timeout(protocol, monkeypatch):
    """Expired activation is reported as inactive."""
    protocol.activate(
        code="01001011", level=1, triggered_by="test", timeout_seconds=2
    )
    # Before timeout, should be active
    assert protocol.status()["active"] is True
    # After timeout
    time.sleep(2.5)
    status = protocol.status()
    assert status["active"] is False


# ── Test 10: Brute-force lockout ─────────────────────────────────────────────


def test_brute_force_lockout(protocol, monkeypatch):
    """5 bad codes in rapid succession triggers lockout."""
    import AI_Assistant.emergency_protocol as ep

    monkeypatch.setenv("JARVIS_EMERGENCY_MAX_ATTEMPTS", "5")
    monkeypatch.setenv("JARVIS_EMERGENCY_ATTEMPT_WINDOW", "60")
    monkeypatch.setenv("JARVIS_EMERGENCY_LOCKOUT_SECS", "300")
    ep._ATTEMPT_TRACKER.record_success()  # Reset tracker

    for _ in range(5):
        with pytest.raises(PermissionError, match="Invalid emergency code"):
            protocol.activate(code="bad_code", level=1, triggered_by="attacker")

    # The 6th attempt should hit lockout, not "Invalid emergency code"
    with pytest.raises(PermissionError, match="locked out"):
        protocol.activate(code="bad_code", level=1, triggered_by="attacker")

    # Even the correct code should be locked out
    with pytest.raises(PermissionError, match="locked out"):
        protocol.activate(code="01001011", level=1, triggered_by="legit_user")


# ── Test 11: Device instruction filtering ────────────────────────────────────


def test_device_instruction_filtering(protocol):
    """Device capabilities filter the actions returned."""
    protocol.activate(
        code="01001011", level=3, actions=["lock", "shutdown"], triggered_by="test"
    )
    instruction = protocol.device_instruction({"capabilities": ["lock"]})
    assert instruction["active"] is True
    assert instruction["actions"] == ["lock"]
    assert "shutdown" not in instruction["actions"]


# ── Test 12: Device instruction when inactive ────────────────────────────────


def test_device_instruction_inactive(protocol):
    """Inactive protocol returns empty actions."""
    instruction = protocol.device_instruction()
    assert instruction["active"] is False
    assert instruction["actions"] == []
    assert instruction["poll_after_seconds"] == 15


# ── Test 13: Event log capping ───────────────────────────────────────────────


def test_event_log_cap(protocol):
    """Event log is capped at 100 entries."""
    # Generate 110 activations/deactivations to exceed cap
    for i in range(55):
        protocol.activate(code="01001011", level=1, triggered_by=f"test{i}")
        protocol.deactivate(recovery_code="recover-01001011", actor=f"test{i}")
    state = protocol.status()
    assert len(state.get("event_log", [])) <= 100


# ── Test 14: State integrity check ───────────────────────────────────────────


def test_state_integrity_tampered(protocol, tmp_path):
    """Tampered state file is rejected and reset to empty."""
    import AI_Assistant.emergency_protocol as ep

    # Activate to create state file
    protocol.activate(code="01001011", level=2, triggered_by="test")
    state_file = tmp_path / "emergency_state.json"
    assert state_file.exists()

    # Tamper with the state
    data = json.loads(state_file.read_text(encoding="utf-8"))
    data["level"] = 99  # Tamper!
    state_file.write_text(json.dumps(data, indent=2, sort_keys=True), encoding="utf-8")

    # Loading should detect hash mismatch and reset
    with ep._LOCK:
        loaded = ep._load_state()
    assert loaded["active"] is False
    assert loaded["level"] == 0


# ── Test 15: Concurrent activation/deactivation ─────────────────────────────


def test_concurrent_activation(protocol):
    """Threaded activate/deactivate must not corrupt state."""
    errors: list[Exception] = []

    def activate_loop() -> None:
        try:
            for _ in range(10):
                protocol.activate(code="01001011", level=1, triggered_by="thread-a")
        except Exception as exc:
            errors.append(exc)

    def deactivate_loop() -> None:
        try:
            for _ in range(10):
                protocol.deactivate(recovery_code="recover-01001011", actor="thread-b")
        except Exception as exc:
            errors.append(exc)

    threads = [
        threading.Thread(target=activate_loop),
        threading.Thread(target=deactivate_loop),
    ]
    for t in threads:
        t.start()
    for t in threads:
        t.join(timeout=10)

    # No exceptions should have leaked (PermissionError from cooldown is OK but
    # shouldn't happen with cooldown=0)
    assert not errors, f"Unexpected errors: {errors}"

    # Final state should be valid JSON and loadable
    state = protocol.status()
    assert isinstance(state, dict)
    assert "active" in state


# ── Test 16: Device agent enforce_actions ────────────────────────────────────


def test_enforce_actions_dry_run():
    """Device agent enforce_actions returns dry-run results for all action types."""
    from AI_Assistant.emergency_device_agent import enforce_actions

    emergency = {
        "active": True,
        "activation_id": "test123",
        "actions": ["lock", "logout", "network_restrict", "shutdown"],
    }
    results, last_shutdown = enforce_actions(
        emergency,
        dry_run=True,
        allow_shutdown=True,
        allow_network_restrict=True,
    )
    assert "dry-run: lock screen" in results
    assert "dry-run: logout" in results
    assert "dry-run: network restrict" in results
    assert "dry-run: shutdown" in results
    assert last_shutdown == "test123"


def test_enforce_actions_inactive():
    """No actions enforced when emergency is inactive."""
    from AI_Assistant.emergency_device_agent import enforce_actions

    results, _ = enforce_actions({"active": False, "actions": ["lock"]})
    assert results == []


def test_enforce_actions_shutdown_dedup():
    """Shutdown is only requested once per activation_id."""
    from AI_Assistant.emergency_device_agent import enforce_actions

    emergency = {"active": True, "activation_id": "abc", "actions": ["shutdown"]}
    results1, last = enforce_actions(emergency, dry_run=True)
    results2, _ = enforce_actions(emergency, dry_run=True, last_shutdown_activation=last)
    assert "dry-run: shutdown" in results1
    assert "shutdown already requested for this activation" in results2


def test_enforce_actions_network_restrict_requires_flag():
    """Network restrict is skipped without --allow-network-restrict."""
    from AI_Assistant.emergency_device_agent import enforce_actions

    emergency = {"active": True, "activation_id": "test", "actions": ["network_restrict"]}
    results, _ = enforce_actions(
        emergency, dry_run=False, allow_network_restrict=False
    )
    assert any("--allow-network-restrict" in r for r in results)
