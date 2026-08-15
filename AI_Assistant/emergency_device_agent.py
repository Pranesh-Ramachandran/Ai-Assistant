"""Poll JARVIS Emergency Protocol and enforce local device actions.

Start this on each paired computer. It heartbeats with its device id/token and
applies the emergency actions returned by the server. Supports lock, logout,
network restrict, and shutdown. Dry-run is the default.

Includes persistent lockdown: before enforcing shutdown, the agent writes a
local lockdown file so that on reboot the agent can immediately re-lock the
device even before contacting the server.
"""

from __future__ import annotations

import argparse
import ctypes
import hashlib
import json
import logging
import logging.handlers
import os
import platform
import signal
import subprocess
import sys
import threading
import time
import urllib.error
import urllib.request
from pathlib import Path
from typing import Any


# ---------------------------------------------------------------------------
# Lockdown persistence
# ---------------------------------------------------------------------------

def _lockdown_dir() -> Path:
    """Return the directory used for persistent lockdown state."""
    env = os.getenv("JARVIS_LOCKDOWN_DIR", "")
    if env:
        return Path(env)
    system = platform.system().lower()
    if system == "windows":
        return Path(os.getenv("PROGRAMDATA", "C:/ProgramData")) / "Jarvis"
    return Path("/var/lib/jarvis")


def _lockdown_path() -> Path:
    return _lockdown_dir() / "lockdown.json"


def _compute_lockdown_hash(data: dict[str, Any]) -> str:
    """SHA-256 integrity hash over lockdown state fields."""
    tmp = {k: v for k, v in sorted(data.items()) if k != "integrity_hash"}
    return hashlib.sha256(json.dumps(tmp, sort_keys=True).encode()).hexdigest()


class LockdownPersistence:
    """Manages a local lockdown state file that survives reboots.

    Before the agent triggers a shutdown, it writes lockdown.json so that on
    the next boot the agent can immediately re-lock the device — even if the
    network / JARVIS server is unreachable.
    """

    def __init__(self, lockdown_file: Path | None = None) -> None:
        self._path = lockdown_file or _lockdown_path()
        self._lock = threading.Lock()

    @property
    def path(self) -> Path:
        return self._path

    # -- read / write -------------------------------------------------------

    def read(self) -> dict[str, Any] | None:
        """Return the persisted lockdown state, or None if absent/corrupt."""
        with self._lock:
            if not self._path.exists():
                return None
            try:
                data = json.loads(self._path.read_text(encoding="utf-8"))
            except (OSError, json.JSONDecodeError):
                return None
            if not isinstance(data, dict):
                return None
            stored = data.get("integrity_hash", "")
            if stored and stored != _compute_lockdown_hash(data):
                return None  # tampered
            return data

    def write(self, emergency: dict[str, Any], server_url: str,
              device_id: str, recovery_code_hash: str = "") -> None:
        """Persist the current emergency state locally."""
        salt = os.urandom(16).hex()
        data = {
            "active": True,
            "activation_id": str(emergency.get("activation_id", "")),
            "level": int(emergency.get("level", 1)),
            "actions": list(emergency.get("actions") or []),
            "server_url": server_url,
            "device_id": device_id,
            "locked_at": int(time.time()),
            "recovery_salt": salt,
            "recovery_hash": recovery_code_hash,
        }
        data["integrity_hash"] = _compute_lockdown_hash(data)
        with self._lock:
            self._path.parent.mkdir(parents=True, exist_ok=True)
            tmp = self._path.with_suffix(".tmp")
            tmp.write_text(json.dumps(data, indent=2), encoding="utf-8")
            os.replace(tmp, self._path)

    def clear(self) -> None:
        """Remove the lockdown file (emergency is over)."""
        with self._lock:
            try:
                self._path.unlink(missing_ok=True)
            except OSError:
                pass

    def is_active(self) -> bool:
        state = self.read()
        return bool(state and state.get("active"))


# ---------------------------------------------------------------------------
# Network helpers
# ---------------------------------------------------------------------------

def _post_json(base_url: str, payload: dict[str, Any], timeout: int = 10) -> dict[str, Any]:
    body = json.dumps(payload).encode("utf-8")
    req = urllib.request.Request(
        base_url.rstrip("/") + "/api/devices",
        data=body,
        headers={"Content-Type": "application/json"},
        method="POST",
    )
    with urllib.request.urlopen(req, timeout=timeout) as response:
        raw = response.read().decode("utf-8")
    return json.loads(raw) if raw else {}


def _post_emergency(base_url: str, payload: dict[str, Any],
                    timeout: int = 10) -> dict[str, Any]:
    """POST to /api/emergency instead of /api/devices."""
    body = json.dumps(payload).encode("utf-8")
    req = urllib.request.Request(
        base_url.rstrip("/") + "/api/emergency",
        data=body,
        headers={"Content-Type": "application/json"},
        method="POST",
    )
    with urllib.request.urlopen(req, timeout=timeout) as response:
        raw = response.read().decode("utf-8")
    return json.loads(raw) if raw else {}


# ---------------------------------------------------------------------------
# OS-level enforcement actions
# ---------------------------------------------------------------------------

def lock_screen(*, dry_run: bool = True) -> str:
    system = platform.system().lower()
    if dry_run:
        return "dry-run: lock screen"
    if system == "windows":
        ctypes.windll.user32.LockWorkStation()  # type: ignore[attr-defined]
        return "locked screen"
    if system == "darwin":
        subprocess.run(
            ["/System/Library/CoreServices/Menu Extras/User.menu/Contents/Resources/CGSession", "-suspend"],
            check=False,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )
        return "locked screen"
    subprocess.run(
        ["loginctl", "lock-session"],
        check=False,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
    )
    return "locked screen"


def logout_user(*, dry_run: bool = True) -> str:
    if dry_run:
        return "dry-run: logout"
    system = platform.system().lower()
    if system == "windows":
        subprocess.Popen(["shutdown", "/l"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    elif system == "darwin":
        subprocess.Popen(["osascript", "-e", 'tell app "System Events" to log out'], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    else:
        subprocess.Popen(["loginctl", "terminate-session", ""], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    return "logout requested"


def restrict_network(*, dry_run: bool = True, allow_network_restrict: bool = False) -> str:
    if dry_run:
        return "dry-run: network restrict"
    if not allow_network_restrict:
        return "network restriction skipped: --allow-network-restrict is required"
    system = platform.system().lower()
    if system == "windows":
        subprocess.run(
            ["netsh", "advfirewall", "set", "allprofiles", "firewallpolicy", "blockinbound,blockoutbound"],
            check=False,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )
        return "network restricted via Windows Firewall"
    if system == "darwin":
        return "network restriction requires manual pfctl configuration on macOS"
    subprocess.run(
        ["iptables", "-P", "OUTPUT", "DROP"],
        check=False,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
    )
    return "network restricted via iptables"


def shutdown_device(*, dry_run: bool = True, allow_shutdown: bool = False) -> str:
    if dry_run:
        return "dry-run: shutdown"
    if not allow_shutdown:
        return "shutdown skipped: --allow-shutdown is required"
    system = platform.system().lower()
    if system == "windows":
        subprocess.Popen(["shutdown", "/s", "/t", "0"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    elif system == "darwin":
        subprocess.Popen(["osascript", "-e", 'tell app "System Events" to shut down'], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    else:
        subprocess.Popen(["systemctl", "poweroff"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    return "shutdown requested"


# ---------------------------------------------------------------------------
# Action enforcement
# ---------------------------------------------------------------------------

def enforce_actions(
    emergency: dict[str, Any],
    *,
    dry_run: bool = True,
    allow_shutdown: bool = False,
    allow_network_restrict: bool = False,
    last_shutdown_activation: str = "",
    lockdown: LockdownPersistence | None = None,
    server_url: str = "",
    device_id: str = "",
) -> tuple[list[str], str]:
    if not emergency.get("active"):
        # Emergency is no longer active — clear local lockdown if present
        if lockdown and lockdown.is_active():
            lockdown.clear()
        return [], last_shutdown_activation

    actions = emergency.get("actions") or []
    activation_id = str(emergency.get("activation_id") or "")
    results: list[str] = []

    if "lock" in actions:
        results.append(lock_screen(dry_run=dry_run))

    if "logout" in actions:
        results.append(logout_user(dry_run=dry_run))

    if "network_restrict" in actions:
        results.append(restrict_network(dry_run=dry_run, allow_network_restrict=allow_network_restrict))

    if "shutdown" in actions:
        # Persist lockdown state BEFORE triggering shutdown so the agent
        # can re-lock immediately on next boot.
        if lockdown and not dry_run:
            lockdown.write(emergency, server_url, device_id)

        if activation_id and activation_id == last_shutdown_activation:
            results.append("shutdown already requested for this activation")
        else:
            results.append(shutdown_device(dry_run=dry_run, allow_shutdown=allow_shutdown))
            last_shutdown_activation = activation_id
    elif lockdown and not dry_run:
        # Active emergency without shutdown — still persist so re-lock works on reboot
        if "lock" in actions or "network_restrict" in actions:
            lockdown.write(emergency, server_url, device_id)

    return results, last_shutdown_activation


# ---------------------------------------------------------------------------
# Local recovery
# ---------------------------------------------------------------------------

def recover_lockdown(server_url: str, recovery_code: str,
                     lockdown: LockdownPersistence,
                     timeout: int = 10) -> str:
    """Attempt to deactivate the emergency and clear local lockdown.

    Tries the server first. If unreachable, recovery fails (the code must be
    validated server-side for security).
    """
    try:
        resp = _post_emergency(server_url, {
            "action": "verify_recovery",
            "recovery_code": recovery_code,
        }, timeout=timeout)
        if resp.get("ok") and resp.get("valid"):
            lockdown.clear()
            return "Recovery successful — lockdown cleared"
        return f"Recovery denied: {resp.get('error', 'invalid recovery code')}"
    except (urllib.error.URLError, TimeoutError, OSError) as exc:
        return f"Cannot reach server for recovery verification: {exc}"


# ---------------------------------------------------------------------------
# Boot-time immediate enforcement
# ---------------------------------------------------------------------------

def _enforce_boot_lockdown(lockdown: LockdownPersistence, *,
                           dry_run: bool, logger: logging.Logger) -> None:
    """If a lockdown file exists on startup, lock the screen immediately."""
    state = lockdown.read()
    if not state or not state.get("active"):
        return
    logger.warning(
        "[Boot Lockdown] Local lockdown file found — activation_id=%s level=%d — "
        "enforcing immediate lock",
        state.get("activation_id", "?"), state.get("level", 0),
    )
    actions = state.get("actions") or []
    if "lock" in actions:
        result = lock_screen(dry_run=dry_run)
        logger.warning("[Boot Lockdown] lock result: %s", result)
    if "network_restrict" in actions:
        result = restrict_network(dry_run=dry_run, allow_network_restrict=True)
        logger.warning("[Boot Lockdown] network_restrict result: %s", result)


# ---------------------------------------------------------------------------
# Agent main loop
# ---------------------------------------------------------------------------

def run_agent(args: argparse.Namespace) -> int:
    logger = logging.getLogger("jarvis.agent")
    logger.setLevel(logging.INFO)
    formatter = logging.Formatter("%(asctime)s [%(levelname)s] %(name)s %(message)s")
    
    console_handler = logging.StreamHandler(sys.stdout)
    console_handler.setFormatter(formatter)
    logger.addHandler(console_handler)
    
    if args.log_file:
        file_handler = logging.handlers.RotatingFileHandler(args.log_file, maxBytes=1024*1024, backupCount=3)
        file_handler.setFormatter(formatter)
        logger.addHandler(file_handler)

    dry_run = not args.enforce
    last_shutdown_activation = ""
    lockdown = LockdownPersistence()

    logger.info(
        f"[Jarvis Emergency Agent] server={args.server} device={args.device_id} "
        f"mode={'dry-run' if dry_run else 'enforce'}"
    )

    # ---- Boot-time immediate enforcement ----------------------------------
    _enforce_boot_lockdown(lockdown, dry_run=dry_run, logger=logger)

    _stop_event = threading.Event()

    def signal_handler(signum: int, frame: Any) -> None:
        _stop_event.set()

    signal.signal(signal.SIGINT, signal_handler)
    signal.signal(signal.SIGTERM, signal_handler)

    _agent_start_time = time.time()
    _last_enforcement: list[str] = []
    backoff_delay = 5

    while not _stop_event.is_set():
        try:
            uptime_seconds = int(time.time() - _agent_start_time)
            data = _post_json(
                args.server,
                {
                    "action": "heartbeat",
                    "device_id": args.device_id,
                    "device_token": args.device_token,
                    "status": "online",
                    "metadata": {
                        "hostname": platform.node(),
                        "os": platform.platform(),
                        "agent_version": "3.0.0",
                        "uptime_seconds": uptime_seconds,
                        "last_enforcement": _last_enforcement,
                        "lockdown_active": lockdown.is_active(),
                    },
                },
                timeout=args.timeout,
            )
            
            backoff_delay = 5
            emergency = data.get("emergency") or {}
            results, last_shutdown_activation = enforce_actions(
                emergency,
                dry_run=dry_run,
                allow_shutdown=args.allow_shutdown,
                allow_network_restrict=args.allow_network_restrict,
                last_shutdown_activation=last_shutdown_activation,
                lockdown=lockdown,
                server_url=args.server,
                device_id=args.device_id,
            )
            
            if results:
                _last_enforcement = results
                logger.warning(f"[Emergency] active={bool(emergency.get('active'))} actions={emergency.get('actions', [])} results={results}")
            elif emergency.get("active") or args.verbose:
                logger.info(f"[Emergency] active={bool(emergency.get('active'))} actions={emergency.get('actions', [])} results={results}")
                
            if args.once:
                return 0
                
            if emergency.get("active"):
                wait = 2
            else:
                wait = int(emergency.get("poll_after_seconds") or args.interval)
            if _stop_event.wait(max(2, min(args.interval, wait))):
                break
                
        except (urllib.error.URLError, TimeoutError, OSError, ValueError) as exc:
            logger.error(f"[Jarvis Emergency Agent] poll failed: {exc}")

            # If server is unreachable but local lockdown exists, keep enforcing
            if lockdown.is_active() and not dry_run:
                logger.warning("[Offline Lockdown] Server unreachable — re-enforcing from local state")
                _enforce_boot_lockdown(lockdown, dry_run=dry_run, logger=logger)

            if args.once:
                return 1
            if _stop_event.wait(backoff_delay):
                break
            backoff_delay = min(backoff_delay * 2, args.interval)
        except KeyboardInterrupt:
            _stop_event.set()
            break

    logger.info("Agent shutting down gracefully")
    
    try:
        _post_json(
            args.server,
            {
                "action": "heartbeat",
                "device_id": args.device_id,
                "device_token": args.device_token,
                "status": "offline",
                "metadata": {
                    "hostname": platform.node(),
                    "os": platform.platform(),
                    "agent_version": "3.0.0",
                    "uptime_seconds": int(time.time() - _agent_start_time),
                    "last_enforcement": _last_enforcement,
                },
            },
            timeout=args.timeout,
        )
    except Exception as exc:
        logger.error(f"Final heartbeat failed: {exc}")

    return 0


# ---------------------------------------------------------------------------
# CLI
# ---------------------------------------------------------------------------

def parse_args(argv: list[str]) -> argparse.Namespace:
    parser = argparse.ArgumentParser(description="JARVIS Emergency Protocol device agent")
    parser.add_argument("--server", default=os.getenv("JARVIS_SERVER_URL", "http://127.0.0.1:7890"))
    parser.add_argument("--device-id", default=os.getenv("JARVIS_DEVICE_ID", ""))
    parser.add_argument("--device-token", default=os.getenv("JARVIS_DEVICE_TOKEN", ""))
    parser.add_argument("--interval", type=int, default=15)
    parser.add_argument("--timeout", type=int, default=10)
    parser.add_argument("--once", action="store_true", help="Poll once and exit")
    parser.add_argument("--verbose", action="store_true")
    parser.add_argument("--enforce", action="store_true", help="Apply local lock/logout actions instead of dry-run")
    parser.add_argument("--allow-shutdown", action="store_true", help="Permit local shutdown when emergency action includes shutdown")
    parser.add_argument("--allow-network-restrict", action="store_true", help="Permit local network restriction when emergency action includes network_restrict")
    parser.add_argument("--log-file", default=None, help="Path to log file")

    # Persistent lockdown management
    parser.add_argument("--recover", metavar="RECOVERY_CODE",
                        help="Clear local lockdown by verifying recovery code with the server")
    parser.add_argument("--install-service", action="store_true",
                        help="Register this agent as a boot service (requires admin/root)")
    parser.add_argument("--uninstall-service", action="store_true",
                        help="Remove the boot service registration")
    parser.add_argument("--service-status", action="store_true",
                        help="Check if the boot service is installed and running")
    parser.add_argument("--lockdown-status", action="store_true",
                        help="Show current local lockdown state")

    args = parser.parse_args(argv)

    # These sub-commands don't need device credentials
    if args.recover or args.uninstall_service or args.service_status or args.lockdown_status:
        return args

    if args.install_service:
        # install-service needs device-id and device-token
        if not args.device_id or not args.device_token:
            parser.error("--device-id and --device-token are required for --install-service")
        return args

    if not args.device_id or not args.device_token:
        parser.error("--device-id and --device-token are required, or set JARVIS_DEVICE_ID/JARVIS_DEVICE_TOKEN")
    return args


def main(argv: list[str] | None = None) -> int:
    args = parse_args(argv if argv is not None else sys.argv[1:])

    # -- Sub-commands that don't start the polling loop ---------------------

    if args.lockdown_status:
        lockdown = LockdownPersistence()
        state = lockdown.read()
        if state and state.get("active"):
            print(f"LOCKDOWN ACTIVE — level={state.get('level')} "
                  f"activation_id={state.get('activation_id')} "
                  f"locked_at={state.get('locked_at')}")
            return 1
        print("No active lockdown")
        return 0

    if args.recover:
        lockdown = LockdownPersistence()
        server = args.server
        # Try to get server URL from lockdown file if not specified
        state = lockdown.read()
        if state and state.get("server_url"):
            server = state["server_url"]
        result = recover_lockdown(server, args.recover, lockdown,
                                  timeout=args.timeout)
        print(result)
        return 0 if "successful" in result.lower() else 1

    if args.install_service:
        try:
            from service_installer import install_service
        except ImportError:
            print("Error: service_installer module not found", file=sys.stderr)
            return 1
        agent_path = str(Path(__file__).resolve())
        extra = []
        if args.allow_shutdown:
            extra.append("--allow-shutdown")
        if args.allow_network_restrict:
            extra.append("--allow-network-restrict")
        if args.log_file:
            extra.extend(["--log-file", args.log_file])
        result = install_service(
            agent_path=agent_path,
            device_id=args.device_id,
            device_token=args.device_token,
            server_url=args.server,
            extra_args=extra or None,
        )
        print(result)
        return 0

    if args.uninstall_service:
        try:
            from service_installer import uninstall_service
        except ImportError:
            print("Error: service_installer module not found", file=sys.stderr)
            return 1
        result = uninstall_service()
        print(result)
        return 0

    if args.service_status:
        try:
            from service_installer import service_status
        except ImportError:
            print("Error: service_installer module not found", file=sys.stderr)
            return 1
        info = service_status()
        print(f"Installed: {info['installed']}")
        print(f"Running:   {info['running']}")
        if info.get("details"):
            print(f"Details:   {info['details']}")
        return 0

    # -- Normal agent loop --------------------------------------------------
    return run_agent(args)


if __name__ == "__main__":
    raise SystemExit(main())
