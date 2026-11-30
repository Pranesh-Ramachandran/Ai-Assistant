"""
JARVIS Android ADB Companion Tool — Remote Phone Control & Inspection
Inspired by the adewaskar/jarvis integration model.

Allows JARVIS (PC backend) to control and inspect any connected Android device
(specifically targeting Nothing Phone (2)) via ADB over USB or Wireless ADB.

Capabilities:
  - get_phone_status: Battery level, charging state, screen status, device model, Wi-Fi IP
  - capture_phone_screenshot: Takes an instant screenshot and saves it for Vision analysis
  - launch_phone_app: Launches applications by common name or package ID
  - send_phone_key: Sends hardware key events (volume, home, back, power/wake)
  - open_phone_url: Opens any web URL in the phone's browser
"""

import os
import re
import shutil
import subprocess
import logging
from pathlib import Path
from typing import Dict, Any, Optional, List

LOGGER = logging.getLogger(__name__)

# Common app package mappings for intuitive voice commands
APP_PACKAGE_MAP = {
    "chrome": "com.android.chrome",
    "browser": "com.android.chrome",
    "youtube": "com.google.android.youtube",
    "camera": "com.nothing.camera",
    "nothing camera": "com.nothing.camera",
    "maps": "com.google.android.apps.maps",
    "google maps": "com.google.android.apps.maps",
    "whatsapp": "com.whatsapp",
    "spotify": "com.spotify.music",
    "settings": "com.android.settings",
    "play store": "com.android.vending",
    "calculator": "com.google.android.calculator",
    "clock": "com.google.android.deskclock",
    "alarm": "com.google.android.deskclock",
    "gallery": "com.google.android.apps.photos",
    "photos": "com.google.android.apps.photos",
    "gmail": "com.google.android.gm",
    "email": "com.google.android.gm",
    "jarvis": "com.jarvis.flutter",
}

KEY_CODE_MAP = {
    "home": "3",
    "back": "4",
    "call": "5",
    "end_call": "6",
    "volume_up": "24",
    "volume_down": "25",
    "power": "26",
    "camera": "27",
    "menu": "82",
    "play_pause": "85",
    "stop": "86",
    "next": "87",
    "previous": "88",
    "wake": "224",
    "sleep": "223",
}


def find_adb() -> Optional[str]:
    """Find adb.exe on PATH or in standard Android SDK directories."""
    adb_path = shutil.which("adb")
    if adb_path:
        return adb_path

    # Check common Windows SDK locations
    candidates = [
        Path(os.environ.get("LOCALAPPDATA", "")) / "Android" / "Sdk" / "platform-tools" / "adb.exe",
        Path(os.environ.get("USERPROFILE", "")) / "AppData" / "Local" / "Android" / "Sdk" / "platform-tools" / "adb.exe",
        Path("C:/Android/platform-tools/adb.exe"),
    ]
    for c in candidates:
        if c.exists():
            return str(c)

    return None


def run_adb_command(args: List[str], timeout: int = 15) -> Dict[str, Any]:
    """Execute an ADB command safely."""
    adb_bin = find_adb()
    if not adb_bin:
        return {
            "success": False,
            "error": "ADB executable not found. Make sure Android SDK platform-tools is installed.",
            "output": "",
        }

    cmd = [adb_bin] + args
    try:
        proc = subprocess.run(
            cmd,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            timeout=timeout,
            shell=False,
        )
        return {
            "success": proc.returncode == 0,
            "returncode": proc.returncode,
            "output": proc.stdout.strip(),
            "error": proc.stderr.strip() if proc.returncode != 0 else "",
        }
    except subprocess.TimeoutExpired:
        return {"success": False, "error": f"ADB command timed out after {timeout}s", "output": ""}
    except Exception as e:
        return {"success": False, "error": str(e), "output": ""}


def get_connected_device() -> Optional[str]:
    """Return the serial of the first connected active device, or None."""
    res = run_adb_command(["devices"])
    if res["success"]:
        lines = res["output"].splitlines()
        for line in lines[1:]:
            parts = line.strip().split()
            if len(parts) >= 2 and parts[1] == "device":
                return parts[0]

    # If no devices found, attempt auto-reconnect to cached wireless endpoint
    cfg_paths = [
        Path(__file__).resolve().parent.parent / ".adb_wireless.json",
        Path("D:/ai/.adb_wireless.json"),
    ]
    for cp in cfg_paths:
        if cp.exists():
            try:
                import json
                with open(cp, "r", encoding="utf-8") as f:
                    cfg = json.load(f)
                endpoint = cfg.get("last_endpoint")
                if endpoint:
                    run_adb_command(["connect", endpoint])
                    res2 = run_adb_command(["devices"])
                    if res2["success"]:
                        for line in res2["output"].splitlines()[1:]:
                            parts = line.strip().split()
                            if len(parts) >= 2 and parts[1] == "device":
                                return parts[0]
            except Exception:
                pass

    return None


# ─────────────────────────────────────────────────────────────────────────────
# Core Tools for LLM Function Calling
# ─────────────────────────────────────────────────────────────────────────────

def get_phone_status() -> Dict[str, Any]:
    """
    Get live status of the connected phone (Nothing Phone (2) or any Android device).
    
    Returns:
        Device connection, battery level, charging status, model, OS version, Wi-Fi IP.
    """
    device = get_connected_device()
    if not device:
        return {
            "connected": False,
            "message": "No Android phone is currently connected via USB or Wireless ADB. Connect your Nothing Phone (2) to enable remote phone control.",
        }

    # Query device info
    model = run_adb_command(["-s", device, "shell", "getprop", "ro.product.model"]).get("output", "Unknown")
    brand = run_adb_command(["-s", device, "shell", "getprop", "ro.product.brand"]).get("output", "")
    android_ver = run_adb_command(["-s", device, "shell", "getprop", "ro.build.version.release"]).get("output", "")
    nothing_ver = run_adb_command(["-s", device, "shell", "getprop", "ro.nothing.version"]).get("output", "")

    # Query battery
    batt_res = run_adb_command(["-s", device, "shell", "dumpsys", "battery"])
    battery_info = {"level": None, "charging": False, "temperature_c": None}
    if batt_res["success"]:
        level_match = re.search(r"level:\s*(\d+)", batt_res["output"])
        if level_match:
            battery_info["level"] = int(level_match.group(1))
        status_match = re.search(r"status:\s*(\d+)", batt_res["output"])
        # status 2 = charging, 5 = full
        if status_match and status_match.group(1) in ("2", "5"):
            battery_info["charging"] = True
        temp_match = re.search(r"temperature:\s*(\d+)", batt_res["output"])
        if temp_match:
            battery_info["temperature_c"] = round(int(temp_match.group(1)) / 10.0, 1)

    # Query Wi-Fi IP
    ip_res = run_adb_command(["-s", device, "shell", "ip", "route"])
    wifi_ip = None
    if ip_res["success"]:
        ip_match = re.search(r"src\s+([0-9]+\.[0-9]+\.[0-9]+\.[0-9]+)", ip_res["output"])
        if ip_match:
            wifi_ip = ip_match.group(1)

    return {
        "connected": True,
        "serial": device,
        "device_model": model,
        "brand": brand,
        "android_version": android_ver,
        "nothing_os_version": nothing_ver if nothing_ver else "Standard Android",
        "battery_percentage": battery_info["level"],
        "is_charging": battery_info["charging"],
        "battery_temperature_c": battery_info["temperature_c"],
        "wifi_ip": wifi_ip,
    }


def capture_phone_screenshot(output_path: Optional[str] = None) -> Dict[str, Any]:
    """
    Capture a live screenshot of the connected phone's display and save to disk.
    
    Args:
        output_path: Destination file path (defaults to artifact/scratch directory).
        
    Returns:
        Status and file path of the captured screenshot.
    """
    device = get_connected_device()
    if not device:
        return {"success": False, "error": "No phone connected via ADB to capture screenshot."}

    if not output_path:
        scratch_dir = Path(__file__).resolve().parent.parent / "scratches"
        scratch_dir.mkdir(parents=True, exist_ok=True)
        output_path = str(scratch_dir / "phone_screen_latest.png")

    adb_bin = find_adb()
    if not adb_bin:
        return {"success": False, "error": "ADB binary not found."}

    try:
        with open(output_path, "wb") as f:
            proc = subprocess.run(
                [adb_bin, "-s", device, "exec-out", "screencap", "-p"],
                stdout=f,
                stderr=subprocess.PIPE,
                timeout=15,
            )
        if proc.returncode == 0 and os.path.exists(output_path) and os.path.getsize(output_path) > 1000:
            return {
                "success": True,
                "screenshot_path": output_path,
                "size_bytes": os.path.getsize(output_path),
                "message": f"Phone screenshot saved successfully to {output_path}. Can be sent to Gemini Vision for analysis.",
            }
        else:
            return {"success": False, "error": "Failed to capture screenshot data."}
    except Exception as e:
        return {"success": False, "error": str(e)}


def launch_phone_app(app_name: str) -> Dict[str, Any]:
    """
    Launch an app on the connected phone by common name (e.g. 'YouTube', 'Camera', 'WhatsApp')
    or package ID.
    
    Args:
        app_name: Friendly name or full Android package ID
    """
    device = get_connected_device()
    if not device:
        return {"success": False, "error": "No phone connected via ADB."}

    pkg = APP_PACKAGE_MAP.get(app_name.lower().strip(), app_name.strip())

    # Launch using monkey runner intent
    cmd = ["-s", device, "shell", "monkey", "-p", pkg, "-c", "android.intent.category.LAUNCHER", "1"]
    res = run_adb_command(cmd)

    if res["success"] and "No activities found" not in res["output"]:
        return {
            "success": True,
            "package": pkg,
            "message": f"Successfully launched {app_name} ({pkg}) on your phone.",
        }
    else:
        # Fallback to standard am start
        res2 = run_adb_command(["-s", device, "shell", "am", "start", "-a", "android.intent.action.MAIN", "-n", f"{pkg}/.MainActivity"])
        return {
            "success": res2["success"],
            "package": pkg,
            "message": f"Attempted to open {app_name} ({pkg}). Output: {res2.get('output', '')}",
        }


def send_phone_key(key: str) -> Dict[str, Any]:
    """
    Send a hardware key event to the phone (e.g. 'home', 'back', 'volume_up', 'volume_down', 'wake').
    """
    device = get_connected_device()
    if not device:
        return {"success": False, "error": "No phone connected via ADB."}

    keycode = KEY_CODE_MAP.get(key.lower().strip(), key.strip())
    res = run_adb_command(["-s", device, "shell", "input", "keyevent", keycode])
    return {
        "success": res["success"],
        "key": key,
        "keycode": keycode,
        "message": f"Sent key {key} to phone." if res["success"] else res.get("error", "Failed to send key"),
    }


def open_phone_url(url: str) -> Dict[str, Any]:
    """Open a URL in the default web browser on the connected phone."""
    device = get_connected_device()
    if not device:
        return {"success": False, "error": "No phone connected via ADB."}

    if not url.startswith("http://") and not url.startswith("https://"):
        url = "https://" + url

    res = run_adb_command(["-s", device, "shell", "am", "start", "-a", "android.intent.action.VIEW", "-d", url])
    return {
        "success": res["success"],
        "url": url,
        "message": f"Opened {url} on phone." if res["success"] else res.get("error", "Failed to open URL"),
    }


__all__ = [
    "get_phone_status",
    "capture_phone_screenshot",
    "launch_phone_app",
    "send_phone_key",
    "open_phone_url",
]

