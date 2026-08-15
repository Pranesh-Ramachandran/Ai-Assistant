"""Tests for persistent lockdown, boot-time enforcement, and recovery in
emergency_device_agent.py."""

from __future__ import annotations

import json
import os

import pytest


# ---------------------------------------------------------------------------
# Fixtures
# ---------------------------------------------------------------------------

@pytest.fixture()
def lockdown_cls(tmp_path, monkeypatch):
    """Import LockdownPersistence with a temp lockdown directory."""
    monkeypatch.setenv("JARVIS_LOCKDOWN_DIR", str(tmp_path))
    import AI_Assistant.emergency_device_agent as eda
    return eda.LockdownPersistence


@pytest.fixture()
def lockdown(tmp_path, monkeypatch):
    """Return a LockdownPersistence instance using a temp directory."""
    monkeypatch.setenv("JARVIS_LOCKDOWN_DIR", str(tmp_path))
    import AI_Assistant.emergency_device_agent as eda
    return eda.LockdownPersistence(tmp_path / "lockdown.json")


@pytest.fixture()
def agent(monkeypatch):
    """Import the agent module."""
    import AI_Assistant.emergency_device_agent as eda
    return eda


@pytest.fixture()
def sample_emergency():
    return {
        "active": True,
        "activation_id": "abc123",
        "level": 3,
        "actions": ["lock", "shutdown"],
        "reason": "test lockdown",
    }


@pytest.fixture()
def inactive_emergency():
    return {
        "active": False,
        "activation_id": "",
        "level": 0,
        "actions": [],
    }


# ---------------------------------------------------------------------------
# LockdownPersistence tests
# ---------------------------------------------------------------------------


class TestLockdownPersistence:
    """Tests for LockdownPersistence read/write/clear/integrity."""

    def test_write_and_read(self, lockdown, sample_emergency):
        lockdown.write(sample_emergency, "http://localhost:7890", "dev-01")
        state = lockdown.read()
        assert state is not None
        assert state["active"] is True
        assert state["activation_id"] == "abc123"
        assert state["level"] == 3
        assert state["actions"] == ["lock", "shutdown"]
        assert state["server_url"] == "http://localhost:7890"
        assert state["device_id"] == "dev-01"
        assert "integrity_hash" in state
        assert "locked_at" in state

    def test_read_empty(self, lockdown):
        assert lockdown.read() is None
        assert lockdown.is_active() is False

    def test_clear(self, lockdown, sample_emergency):
        lockdown.write(sample_emergency, "http://localhost:7890", "dev-01")
        assert lockdown.is_active() is True
        lockdown.clear()
        assert lockdown.is_active() is False
        assert lockdown.read() is None

    def test_is_active(self, lockdown, sample_emergency):
        assert lockdown.is_active() is False
        lockdown.write(sample_emergency, "http://localhost:7890", "dev-01")
        assert lockdown.is_active() is True

    def test_tampered_file_returns_none(self, lockdown, sample_emergency):
        lockdown.write(sample_emergency, "http://localhost:7890", "dev-01")
        # tamper with the file
        data = json.loads(lockdown.path.read_text(encoding="utf-8"))
        data["level"] = 999  # modify without updating hash
        lockdown.path.write_text(json.dumps(data), encoding="utf-8")
        assert lockdown.read() is None

    def test_corrupt_json_returns_none(self, lockdown, sample_emergency):
        lockdown.write(sample_emergency, "http://localhost:7890", "dev-01")
        lockdown.path.write_text("NOT VALID JSON{{{{", encoding="utf-8")
        assert lockdown.read() is None

    def test_missing_file_returns_none(self, lockdown):
        assert lockdown.read() is None

    def test_write_creates_parent_dirs(self, tmp_path, sample_emergency):
        import AI_Assistant.emergency_device_agent as eda
        nested = tmp_path / "deep" / "nested" / "lockdown.json"
        lp = eda.LockdownPersistence(nested)
        lp.write(sample_emergency, "http://localhost:7890", "dev-01")
        assert nested.exists()
        assert lp.is_active() is True


# ---------------------------------------------------------------------------
# enforce_actions with lockdown persistence tests
# ---------------------------------------------------------------------------


class TestEnforceActionsWithLockdown:
    """Tests that enforce_actions properly writes/clears lockdown file."""

    def test_shutdown_writes_lockdown_before_shutdown(self, agent, lockdown, sample_emergency):
        results, _ = agent.enforce_actions(
            sample_emergency,
            dry_run=False,
            allow_shutdown=True,
            lockdown=lockdown,
            server_url="http://localhost:7890",
            device_id="dev-01",
        )
        # Lockdown file should have been written
        assert lockdown.is_active() is True
        state = lockdown.read()
        assert state["activation_id"] == "abc123"
        assert any("shutdown" in r.lower() for r in results)

    def test_lock_only_writes_lockdown(self, agent, lockdown):
        emergency = {
            "active": True,
            "activation_id": "lock-only",
            "level": 1,
            "actions": ["lock"],
        }
        agent.enforce_actions(
            emergency,
            dry_run=False,
            lockdown=lockdown,
            server_url="http://localhost:7890",
            device_id="dev-01",
        )
        assert lockdown.is_active() is True

    def test_inactive_emergency_clears_lockdown(self, agent, lockdown, sample_emergency, inactive_emergency):
        # First write a lockdown
        lockdown.write(sample_emergency, "http://localhost:7890", "dev-01")
        assert lockdown.is_active() is True

        # Enforce with inactive emergency → should clear
        agent.enforce_actions(
            inactive_emergency,
            dry_run=False,
            lockdown=lockdown,
            server_url="http://localhost:7890",
            device_id="dev-01",
        )
        assert lockdown.is_active() is False

    def test_dry_run_does_not_write_lockdown(self, agent, lockdown, sample_emergency):
        agent.enforce_actions(
            sample_emergency,
            dry_run=True,
            lockdown=lockdown,
            server_url="http://localhost:7890",
            device_id="dev-01",
        )
        assert lockdown.is_active() is False


# ---------------------------------------------------------------------------
# Boot-time enforcement tests
# ---------------------------------------------------------------------------


class TestBootEnforcement:
    """Tests for _enforce_boot_lockdown."""

    def test_boot_lockdown_enforces_when_file_exists(self, agent, lockdown, sample_emergency, caplog):
        import logging
        logger = logging.getLogger("test.boot")
        lockdown.write(sample_emergency, "http://localhost:7890", "dev-01")

        # Should not crash and should log
        agent._enforce_boot_lockdown(lockdown, dry_run=True, logger=logger)

    def test_boot_lockdown_noop_when_no_file(self, agent, lockdown, caplog):
        import logging
        logger = logging.getLogger("test.boot")

        # Should be a no-op
        agent._enforce_boot_lockdown(lockdown, dry_run=True, logger=logger)


# ---------------------------------------------------------------------------
# CLI parse_args tests
# ---------------------------------------------------------------------------


class TestCLIArgs:
    """Tests for command-line argument parsing."""

    def test_lockdown_status_no_credentials(self, agent):
        args = agent.parse_args(["--lockdown-status"])
        assert args.lockdown_status is True

    def test_recover_no_credentials(self, agent):
        args = agent.parse_args(["--recover", "my-secret-code"])
        assert args.recover == "my-secret-code"

    def test_service_status_no_credentials(self, agent):
        args = agent.parse_args(["--service-status"])
        assert args.service_status is True

    def test_install_service_needs_credentials(self, agent):
        with pytest.raises(SystemExit):
            agent.parse_args(["--install-service"])

    def test_normal_run_needs_credentials(self, agent):
        with pytest.raises(SystemExit):
            agent.parse_args([])

    def test_normal_run_with_credentials(self, agent):
        args = agent.parse_args(["--device-id", "dev-01", "--device-token", "tok"])
        assert args.device_id == "dev-01"
        assert args.device_token == "tok"


# ---------------------------------------------------------------------------
# verify_recovery in emergency_protocol tests
# ---------------------------------------------------------------------------


class TestVerifyRecovery:
    """Tests for the verify_recovery function in emergency_protocol."""

    @pytest.fixture()
    def protocol(self, tmp_path, monkeypatch):
        import AI_Assistant.emergency_protocol as ep
        monkeypatch.setattr(ep, "_STATE_FILE", tmp_path / "emergency_state.json")
        monkeypatch.setenv("JARVIS_EMERGENCY_CODE", "01001011")
        monkeypatch.setenv("JARVIS_EMERGENCY_RECOVERY_CODE", "recover-01001011")
        monkeypatch.setenv("JARVIS_EMERGENCY_COOLDOWN_SECS", "0")
        ep._ATTEMPT_TRACKER.record_success()
        return ep

    def test_valid_recovery_code(self, protocol):
        assert protocol.verify_recovery("recover-01001011") is True

    def test_invalid_recovery_code(self, protocol):
        assert protocol.verify_recovery("wrong-code") is False

    def test_empty_recovery_code(self, protocol):
        assert protocol.verify_recovery("") is False


# ---------------------------------------------------------------------------
# service_installer tests
# ---------------------------------------------------------------------------


class TestServiceInstaller:
    """Basic tests for service_installer module."""

    def test_import(self):
        import AI_Assistant.service_installer as si
        assert hasattr(si, "install_service")
        assert hasattr(si, "uninstall_service")
        assert hasattr(si, "service_status")

    def test_service_status_returns_dict(self):
        import AI_Assistant.service_installer as si
        status = si.service_status()
        assert isinstance(status, dict)
        assert "installed" in status
        assert "running" in status
        assert "details" in status
