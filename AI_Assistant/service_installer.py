"""
Cross-platform service registration module for the JARVIS Emergency Agent.

This module registers the emergency_device_agent.py script to auto-start at boot
BEFORE user login, so emergency lockdown persists across reboots.
"""
from __future__ import annotations

import argparse
import logging
import os
import platform
import subprocess
import sys
from typing import List, Optional

logger = logging.getLogger('jarvis.service')
logging.basicConfig(level=logging.INFO, format='%(levelname)s: %(message)s')

WINDOWS_TASK_NAME = "JarvisEmergencyAgent"
LINUX_SERVICE_NAME = "jarvis-emergency-agent"
LINUX_SERVICE_PATH = f"/etc/systemd/system/{LINUX_SERVICE_NAME}.service"
MACOS_DAEMON_NAME = "com.jarvis.emergency-agent"
MACOS_PLIST_PATH = f"/Library/LaunchDaemons/{MACOS_DAEMON_NAME}.plist"


def install_service(
    agent_path: str,
    device_id: str,
    device_token: str,
    server_url: str,
    recovery_code_hash: str = '',
    extra_args: Optional[List[str]] = None
) -> str:
    """Registers the agent as a boot service."""
    if extra_args is None:
        extra_args = []

    cmd_args = [
        sys.executable, agent_path,
        "--enforce",
        "--device-id", device_id,
        "--device-token", device_token,
        "--server", server_url
    ]
    if recovery_code_hash:
        cmd_args.extend(["--recovery-code-hash", recovery_code_hash])
    if extra_args:
        cmd_args.extend(extra_args)

    cmd_str = " ".join(f'"{arg}"' if ' ' in arg else arg for arg in cmd_args)
    os_name = platform.system().lower()

    if os_name == "windows":
        return _install_windows(cmd_str)
    elif os_name == "linux":
        return _install_linux(cmd_str)
    elif os_name == "darwin":
        return _install_macos(cmd_args)
    else:
        return f"Unsupported operating system: {os_name}"


def _install_windows(cmd_str: str) -> str:
    cmd = [
        "schtasks", "/create", "/tn", WINDOWS_TASK_NAME,
        "/tr", cmd_str,
        "/sc", "onstart", "/ru", "SYSTEM", "/rl", "HIGHEST", "/f"
    ]
    try:
        result = subprocess.run(cmd, capture_output=True, text=True, check=False)
        if result.returncode == 0:
            return "Windows scheduled task created successfully."
        else:
            return f"Failed to create task: {result.stderr or result.stdout}"
    except Exception as e:
        return f"Error during installation: {e}"


def _install_linux(cmd_str: str) -> str:
    unit_content = f"""[Unit]
Description=JARVIS Emergency Protocol Agent
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
ExecStart={cmd_str}
Restart=always
RestartSec=5
User=root

[Install]
WantedBy=multi-user.target
"""
    try:
        with open(LINUX_SERVICE_PATH, "w") as f:
            f.write(unit_content)
        subprocess.run(["systemctl", "daemon-reload"], capture_output=True, text=True, check=False)
        res = subprocess.run(["systemctl", "enable", "--now", LINUX_SERVICE_NAME], capture_output=True, text=True, check=False)
        if res.returncode == 0:
            return "systemd service installed and started."
        else:
            return f"Failed to enable service: {res.stderr or res.stdout}"
    except PermissionError:
        return "Permission denied. Must run as root to install systemd service."
    except Exception as e:
        return f"Error during installation: {e}"


def _install_macos(cmd_args: List[str]) -> str:
    plist_content = {
        "Label": MACOS_DAEMON_NAME,
        "ProgramArguments": cmd_args,
        "RunAtLoad": True,
        "KeepAlive": True
    }
    try:
        import plistlib
        with open(MACOS_PLIST_PATH, "wb") as f:
            plistlib.dump(plist_content, f)
        res = subprocess.run(["launchctl", "load", MACOS_PLIST_PATH], capture_output=True, text=True, check=False)
        if res.returncode == 0:
            return "LaunchDaemon installed and loaded."
        else:
            return f"Failed to load LaunchDaemon: {res.stderr or res.stdout}"
    except PermissionError:
        return "Permission denied. Must run as root to install LaunchDaemon."
    except Exception as e:
        return f"Error during installation: {e}"


def uninstall_service() -> str:
    """Removes the boot service registration."""
    os_name = platform.system().lower()

    if os_name == "windows":
        cmd = ["schtasks", "/delete", "/tn", WINDOWS_TASK_NAME, "/f"]
        try:
            result = subprocess.run(cmd, capture_output=True, text=True, check=False)
            if result.returncode == 0:
                return "Windows scheduled task removed successfully."
            else:
                return f"Failed to remove task: {result.stderr or result.stdout}"
        except Exception as e:
            return f"Error during uninstallation: {e}"

    elif os_name == "linux":
        try:
            subprocess.run(["systemctl", "disable", "--now", LINUX_SERVICE_NAME], capture_output=True, text=True, check=False)
            if os.path.exists(LINUX_SERVICE_PATH):
                os.remove(LINUX_SERVICE_PATH)
                subprocess.run(["systemctl", "daemon-reload"], capture_output=True, text=True, check=False)
                return "systemd service removed successfully."
            return "Service file not found."
        except PermissionError:
            return "Permission denied. Must run as root to uninstall systemd service."
        except Exception as e:
            return f"Error during uninstallation: {e}"

    elif os_name == "darwin":
        try:
            subprocess.run(["launchctl", "unload", MACOS_PLIST_PATH], capture_output=True, text=True, check=False)
            if os.path.exists(MACOS_PLIST_PATH):
                os.remove(MACOS_PLIST_PATH)
                return "LaunchDaemon removed successfully."
            return "LaunchDaemon file not found."
        except PermissionError:
            return "Permission denied. Must run as root to uninstall LaunchDaemon."
        except Exception as e:
            return f"Error during uninstallation: {e}"

    else:
        return f"Unsupported operating system: {os_name}"


def service_status() -> dict:
    """Returns the status of the service."""
    os_name = platform.system().lower()
    status = {'installed': False, 'running': False, 'details': ''}

    if os_name == "windows":
        cmd = ["schtasks", "/query", "/tn", WINDOWS_TASK_NAME]
        try:
            result = subprocess.run(cmd, capture_output=True, text=True, check=False)
            if result.returncode == 0:
                status['installed'] = True
                status['details'] = result.stdout.strip()
                status['running'] = "Running" in result.stdout # Note: schtasks output formatting varies
            else:
                status['details'] = "Task not found or unable to query."
        except Exception as e:
            status['details'] = f"Error querying status: {e}"

    elif os_name == "linux":
        cmd = ["systemctl", "is-active", LINUX_SERVICE_NAME]
        try:
            result = subprocess.run(cmd, capture_output=True, text=True, check=False)
            if result.returncode == 0 and result.stdout.strip() == "active":
                status['installed'] = True
                status['running'] = True
                status['details'] = "Service is active and running."
            elif os.path.exists(LINUX_SERVICE_PATH):
                status['installed'] = True
                status['details'] = f"Service installed but not running (status: {result.stdout.strip()})."
            else:
                status['details'] = "Service not found."
        except Exception as e:
            status['details'] = f"Error querying status: {e}"

    elif os_name == "darwin":
        cmd = ["launchctl", "list", MACOS_DAEMON_NAME]
        try:
            result = subprocess.run(cmd, capture_output=True, text=True, check=False)
            if result.returncode == 0:
                status['installed'] = True
                status['running'] = True
                status['details'] = "LaunchDaemon is loaded and running."
            elif os.path.exists(MACOS_PLIST_PATH):
                status['installed'] = True
                status['details'] = "LaunchDaemon plist exists but is not loaded."
            else:
                status['details'] = "LaunchDaemon not found."
        except Exception as e:
            status['details'] = f"Error querying status: {e}"

    else:
        status['details'] = f"Unsupported operating system: {os_name}"

    return status


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description="JARVIS Emergency Agent Service Installer")
    
    group = parser.add_mutually_exclusive_group(required=True)
    group.add_argument("--install", action="store_true", help="Install the agent service")
    group.add_argument("--uninstall", action="store_true", help="Uninstall the agent service")
    group.add_argument("--status", action="store_true", help="Check the agent service status")

    parser.add_argument("--agent-path", help="Absolute path to the emergency_device_agent.py script")
    parser.add_argument("--device-id", help="Device ID")
    parser.add_argument("--device-token", help="Device authentication token")
    parser.add_argument("--server", help="Server URL")
    parser.add_argument("--recovery-code-hash", default="", help="Optional recovery code hash")
    parser.add_argument("--extra-args", help="Comma-separated list of extra arguments (e.g. --allow-shutdown)")

    args = parser.parse_args()

    if args.install:
        if not all([args.agent_path, args.device_id, args.device_token, args.server]):
            logger.error("--agent-path, --device-id, --device-token, and --server are required for --install")
            sys.exit(1)
            
        extra = [arg.strip() for arg in args.extra_args.split(',')] if args.extra_args else []
        
        print("Installing JARVIS Emergency Agent service...")
        result_msg = install_service(
            agent_path=args.agent_path,
            device_id=args.device_id,
            device_token=args.device_token,
            server_url=args.server,
            recovery_code_hash=args.recovery_code_hash,
            extra_args=extra
        )
        print(result_msg)

    elif args.uninstall:
        print("Uninstalling JARVIS Emergency Agent service...")
        result_msg = uninstall_service()
        print(result_msg)

    elif args.status:
        print("Querying service status...")
        status_info = service_status()
        print(f"Installed: {status_info['installed']}")
        print(f"Running:   {status_info['running']}")
        print(f"Details:   {status_info['details']}")
