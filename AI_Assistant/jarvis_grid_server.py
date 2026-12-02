"""
JARVIS Neural Grid Server — jarvis_grid_server.py
Threaded HTTP + SSE server on port 7890 (configured via jarvis.env).

Endpoints:
  GET  /health/ready          → 200 OK (used by jarvis_desktop.py health check)
  GET  /health                → JSON status
  GET  /api/status            → JSON component status
  POST /api/chat              → {message} → {response, intent, source}
  POST /api/tts               → {text} → audio/mpeg stream
  GET  /api/sse               → SSE event stream (heartbeat + push events)
  POST /api/system            → {action} → system info / control
  GET  /api/system/info       → JSON system stats
  POST /api/voice/enroll      → voice profile enrollment
  GET  /api/voice/profiles    → list enrolled profiles
  POST /api/call              → {to, message} → Twilio call
  POST /api/sms               → {to, message} → Twilio SMS
  POST /api/devices           → trusted device pairing
  POST /api/emergency         → emergency protocol
  GET  /*                     → serve neural_grid_ui/ static files
"""

from __future__ import annotations

import io
import json
import logging
import logging.handlers
import os
import platform
import queue
import re
import sys
import threading
import time
import traceback
import uuid
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path
from socketserver import ThreadingMixIn
from typing import Any, Optional
from urllib.parse import parse_qs, urlparse

# ── Bootstrap: load jarvis.env before anything else ──────────────────────────
_APP_DIR = Path(__file__).resolve().parent

def _load_env() -> None:
    env_path = _APP_DIR / "jarvis.env"
    if not env_path.exists():
        return
    try:
        from dotenv import load_dotenv
        load_dotenv(str(env_path), override=False)
        logging.getLogger("JARVIS").info("Loaded environment variables from jarvis.env")
    except ImportError:
        # Manual parse fallback
        with open(env_path, encoding="utf-8") as f:
            for line in f:
                line = line.strip()
                if not line or line.startswith("#") or "=" not in line:
                    continue
                key, _, val = line.partition("=")
                os.environ.setdefault(key.strip(), val.strip())

_load_env()

# ── Config ────────────────────────────────────────────────────────────────────
HOST         = os.environ.get("JARVIS_HOST", "0.0.0.0")
PORT         = int(os.environ.get("JARVIS_PORT", "7890"))
MAX_WORKERS  = int(os.environ.get("JARVIS_MAX_WORKERS", "16"))
MAX_BODY     = int(os.environ.get("JARVIS_MAX_BODY_BYTES", str(8 * 1024 * 1024)))
SOCK_TIMEOUT = int(os.environ.get("JARVIS_SOCKET_TIMEOUT", "30"))
MAX_SSE      = int(os.environ.get("JARVIS_MAX_SSE_CLIENTS", "4"))
LOG_LEVEL    = os.environ.get("JARVIS_LOG_LEVEL", "INFO").upper()
LOG_MAX_MB   = int(os.environ.get("JARVIS_LOG_MAX_MB", "5"))
LOG_BACKUPS  = int(os.environ.get("JARVIS_LOG_BACKUPS", "3"))
ALLOWED_ORIGINS = os.environ.get("JARVIS_ALLOWED_ORIGINS", "*")

class _ConfigProxy:
    max_workers = MAX_WORKERS
    host = HOST
    port = PORT

CONFIG = _ConfigProxy()

UI_DIR = _APP_DIR / "neural_grid_ui"

# ── Logging ───────────────────────────────────────────────────────────────────
_log_path = _APP_DIR / "server.log"
_handler  = logging.handlers.RotatingFileHandler(
    str(_log_path), maxBytes=LOG_MAX_MB * 1024 * 1024, backupCount=LOG_BACKUPS,
    encoding="utf-8",
)
logging.basicConfig(
    level=getattr(logging, LOG_LEVEL, logging.INFO),
    format="%(asctime)s [%(levelname)s] JARVIS %(message)s",
    handlers=[_handler, logging.StreamHandler(sys.stdout)],
)
logger = logging.getLogger("JARVIS")

# ── Component lazy-loaders ────────────────────────────────────────────────────
_BRAIN:   Any = None
_TTS:     Any = None
_SYSTEM:  Any = None
_VOICE_ID: Any = None
_TWILIO:  Any = None
_WAKE:    Any = None
_CLAP:    Any = None
_INIT_LOCK = threading.Lock()
_READY = threading.Event()

def _add_syspath() -> None:
    p = str(_APP_DIR)
    if p not in sys.path:
        sys.path.insert(0, p)

_add_syspath()


def _init_components() -> None:
    global _BRAIN, _TTS, _SYSTEM, _VOICE_ID, _TWILIO, _WAKE, _CLAP
    with _INIT_LOCK:
        if _READY.is_set():
            return

        # Brain
        try:
            from jarvis_brain import JarvisBrain
            _BRAIN = JarvisBrain()
            logger.info("AI brain loaded")
        except Exception as e:
            logger.warning("AI brain not loaded: %s", e)

        # TTS
        try:
            from fast_tts import speak, stop_speaking, prewarm
            prewarm()
            class _TTSProxy:
                def __init__(self):
                    self._is_speaking = False
                def speak(self, text):
                    self._is_speaking = True
                    try:
                        speak(text)
                    finally:
                        self._is_speaking = False
                def stop(self):
                    stop_speaking()
                    self._is_speaking = False
                def is_speaking(self):
                    return self._is_speaking
            _TTS = _TTSProxy()
            logger.info("TTS loaded")
        except Exception as e:
            logger.warning("TTS not loaded: %s", e)

        # System
        try:
            import system_access as _sa
            _SYSTEM = _sa
            logger.info("System access loaded")
        except Exception as e:
            logger.warning("System access not loaded: %s", e)

        # Voice ID
        try:
            import voice_id
            _VOICE_ID = voice_id
            logger.info("Voice ID loaded")
        except Exception as e:
            logger.warning("Voice ID not loaded: %s", e)

        # Twilio
        try:
            import twilio_calls
            _TWILIO = twilio_calls
            logger.info("Twilio loaded (configured=%s)", twilio_calls.get_status()["configured"])
        except Exception as e:
            logger.warning("Twilio not loaded: %s", e)

        # Wake word detector
        try:
            from wake_word_detector import EfficientWakeWordSystem
            _WAKE = EfficientWakeWordSystem(wake_phrase="hey astra")
            _WAKE.start(wake_callback=lambda: _sse_broadcast("wake", {"detected": True, "ts": int(time.time())}))
            logger.info("Wake word loaded (listening for 'hey astra')")
        except Exception as e:
            logger.warning("Wake word not loaded: %s", e)

        # Clap trigger
        try:
            from clap_trigger import ClapDetector
            _CLAP = ClapDetector()
            _CLAP.start(callback=lambda: _sse_broadcast("clap", {"detected": True, "ts": int(time.time())}))
            logger.info("Clap trigger loaded")
        except Exception as e:
            logger.warning("Clap trigger not loaded: %s", e)

        _READY.set()
        logger.info(
            "Components AI=%s TTS=%s System=%s VoiceID=%s Twilio=%s Wake=%s Clap=%s",
            _BRAIN is not None, _TTS is not None, _SYSTEM is not None,
            _VOICE_ID is not None, _TWILIO is not None,
            _WAKE is not None, _CLAP is not None,
        )


# ── SSE broker ────────────────────────────────────────────────────────────────
_SSE_CLIENTS: dict[str, queue.Queue] = {}
_SSE_LOCK = threading.Lock()

def _sse_broadcast(event: str, data: Any) -> None:
    payload = json.dumps(data, ensure_ascii=False)
    msg = f"event: {event}\ndata: {payload}\n\n"
    with _SSE_LOCK:
        dead = []
        for cid, q in _SSE_CLIENTS.items():
            try:
                q.put_nowait(msg)
            except queue.Full:
                dead.append(cid)
        for cid in dead:
            _SSE_CLIENTS.pop(cid, None)

def _sse_heartbeat() -> None:
    """Send a keep-alive ping every 25 seconds to prevent client timeouts."""
    while True:
        time.sleep(25)
        _sse_broadcast("ping", {"ts": int(time.time())})


threading.Thread(target=_sse_heartbeat, daemon=True, name="sse-heartbeat").start()


def _proactive_monitor_loop() -> None:
    """Autonomous proactive background loop. Checks system load, reminders, and health."""
    last_cpu_alert = 0
    last_alarm_check = 0

    while True:
        time.sleep(15)
        now = time.time()

        # 1. Check system stress (CPU > 90% sustained)
        if _SYSTEM and (now - last_cpu_alert > 300):
            try:
                cpu_str = _SYSTEM.get_cpu_usage()
                # e.g., "CPU Usage: 92%"
                digits = "".join(c for c in str(cpu_str) if c.isdigit())
                if digits and int(digits) > 90:
                    last_cpu_alert = now
                    alert_msg = f"System alert: High CPU utilization detected at {digits}%."
                    _sse_broadcast("proactive", {
                        "type": "system_warning",
                        "message": alert_msg,
                        "level": "warning",
                        "ts": int(now),
                    })
                    logger.warning("[Proactive Monitor] %s", alert_msg)
            except Exception as e:
                logger.debug("Proactive CPU check error: %s", e)

        # 2. Check scheduled memory reminders / alarms
        if now - last_alarm_check > 30:
            last_alarm_check = now
            try:
                mem_file = _APP_DIR / ".jarvis_memory.json"
                if mem_file.exists():
                    with open(mem_file, encoding="utf-8") as f:
                        mem = json.load(f)
                    alarms = mem.get("alarms", [])
                    now_hm = time.strftime("%H:%M")
                    for alarm in alarms:
                        if alarm.get("active") and alarm.get("time") == now_hm:
                            alarm["active"] = False
                            msg = f"Reminder: {alarm.get('message', 'Scheduled alert')} at {now_hm}."
                            _sse_broadcast("proactive", {
                                "type": "reminder",
                                "message": msg,
                                "level": "info",
                                "ts": int(now),
                            })
                            if _TTS:
                                threading.Thread(target=_TTS.speak, args=(msg,), daemon=True).start()
                            with open(mem_file, "w", encoding="utf-8") as f:
                                json.dump(mem, f, indent=2)
            except Exception as e:
                logger.debug("Proactive reminder check error: %s", e)


def _lockdown_watchdog_loop() -> None:
    """Keep lockdown_shield.py alive and enforce OS re-lock if killed via Ctrl+Alt+Del."""
    import subprocess
    shield_proc = None
    while True:
        time.sleep(2.5)
        try:
            import emergency_protocol
            st = emergency_protocol.status()
            if st.get("active") and int(st.get("level", 1)) >= 2 and os.name == "nt":
                # Check if our tracked shield process or any lockdown_shield.py is alive
                alive = shield_proc is not None and shield_proc.poll() is None
                if not alive:
                    out = subprocess.check_output(
                        ["wmic", "process", "where", "name='python.exe'", "get", "commandline"],
                        stderr=subprocess.DEVNULL,
                        creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0),
                    ).decode("utf-8", errors="ignore")
                    alive = "lockdown_shield.py" in out
                if not alive:
                    logger.warning("[LockdownWatchdog] Shield missing while lockdown active! Re-locking and respawning...")
                    try:
                        import ctypes
                        ctypes.windll.user32.LockWorkStation()
                    except Exception:
                        pass
                    shield_script = _APP_DIR / "lockdown_shield.py"
                    if shield_script.exists():
                        shield_proc = subprocess.Popen(
                            [sys.executable, str(shield_script)],
                            stdout=subprocess.DEVNULL,
                            stderr=subprocess.DEVNULL,
                            creationflags=getattr(subprocess, "DETACHED_PROCESS", 0),
                        )
        except Exception:
            pass


threading.Thread(target=_proactive_monitor_loop, daemon=True, name="jarvis-proactive-monitor").start()
threading.Thread(target=_lockdown_watchdog_loop, daemon=True, name="jarvis-lockdown-watchdog").start()


# ── Helper utilities ──────────────────────────────────────────────────────────

def _read_body(handler: BaseHTTPRequestHandler) -> Optional[bytes]:
    length = int(handler.headers.get("Content-Length", 0))
    if length > MAX_BODY:
        return None
    return handler.rfile.read(length) if length else b""


def _json_body(handler: BaseHTTPRequestHandler) -> Optional[dict]:
    raw = _read_body(handler)
    if not raw:
        return {}
    try:
        return json.loads(raw.decode("utf-8"))
    except Exception:
        return None


def _send_json(handler: BaseHTTPRequestHandler, data: dict, status: int = 200) -> None:
    body = json.dumps(data, ensure_ascii=False).encode("utf-8")
    handler.send_response(status)
    handler.send_header("Content-Type", "application/json; charset=utf-8")
    handler.send_header("Content-Length", str(len(body)))
    handler.send_header("Access-Control-Allow-Origin", ALLOWED_ORIGINS)
    handler.end_headers()
    handler.wfile.write(body)


def _send_plain(handler: BaseHTTPRequestHandler, text: str, status: int = 200) -> None:
    body = text.encode("utf-8")
    handler.send_response(status)
    handler.send_header("Content-Type", "text/plain; charset=utf-8")
    handler.send_header("Content-Length", str(len(body)))
    handler.send_header("Access-Control-Allow-Origin", ALLOWED_ORIGINS)
    handler.end_headers()
    handler.wfile.write(body)


# ── Route handlers ────────────────────────────────────────────────────────────

def _handle_health_ready(handler: BaseHTTPRequestHandler) -> None:
    _send_plain(handler, "ok")


def _handle_health(handler: BaseHTTPRequestHandler) -> None:
    _send_json(handler, {"status": "ok", "ready": _READY.is_set(), "service": "jarvis-neural-grid"})


def _handle_status(handler: BaseHTTPRequestHandler) -> None:
    data: dict = {
        "ai":       _BRAIN is not None,
        "tts":      _TTS is not None,
        "system":   _SYSTEM is not None,
        "voice_id": _VOICE_ID is not None,
        "twilio":   _TWILIO.get_status() if _TWILIO else {"configured": False},
        "wake":     _WAKE is not None,
        "clap":     _CLAP is not None,
        "ready":    _READY.is_set(),
        "version":  "4.0.0",
        "uptime":   int(time.time() - _START_TIME),
    }
    if _BRAIN and hasattr(_BRAIN, "__class__"):
        try:
            from jarvis_ai_brain import get_status as ai_status
            data["ai_detail"] = ai_status()
        except Exception:
            pass
    _send_json(handler, data)


def _handle_chat(handler: BaseHTTPRequestHandler) -> None:
    data = _json_body(handler)
    if data is None:
        _send_json(handler, {"error": "Invalid JSON"}, 400)
        return
    message = (data.get("message") or "").strip()
    if not message:
        _send_json(handler, {"error": "Empty message"}, 400)
        return

    # Ingest mobile GPS coordinates if provided
    lat = data.get("latitude")
    lon = data.get("longitude")
    if lat is not None and lon is not None:
        try:
            import gps_manager
            gps_manager.save_location(float(lat), float(lon))
        except Exception:
            pass

    # Ambient on-screen context from mobile Accessibility / Screen Reader
    screen_ctx = data.get("screen_context")
    full_prompt = message
    if screen_ctx and isinstance(screen_ctx, dict):
        pkg = screen_ctx.get("packageName", "")
        win = screen_ctx.get("windowTitle", "")
        txt = screen_ctx.get("contentText", "")
        is_jarvis_self = "com.jarvis" in str(pkg).lower()
        explicit_screen_query = bool(re.search(r'\b(screen|summarize|read\s*(?:this|screen)|explain\s*(?:this|screen)|what(?:\'?s|\s*is)\s*on\s*(?:my\s*)?screen)\b', message, re.IGNORECASE))
        # Never inject JARVIS app UI into standard conversation unless user explicitly asks about the screen
        if txt and str(txt).strip() and (not is_jarvis_self or explicit_screen_query):
            full_prompt = (
                f"{message}\n\n"
                f"[Phone Screen Context from app '{pkg}' ({win})]:\n"
                f"{str(txt)[:3500]}"
            )

    if len(message) > int(os.environ.get("JARVIS_MAX_TEXT_CHARS", "10000")):
        _send_json(handler, {"error": "Message too long"}, 400)
        return

    # Form Autofill Trigger (Google Forms / Placement Forms)
    form_url_match = re.search(r'https?://docs\.google\.com/forms/[^\s]+', message)
    if form_url_match or (re.search(r'\b(fill|autofill)\b', message, re.IGNORECASE) and re.search(r'\b(form|placement|deltax)\b', message, re.IGNORECASE)):
        form_url = form_url_match.group(0) if form_url_match else "https://docs.google.com/forms/u/1/d/e/1FAIpQLSc5zhB8WGIYvtN4f03qIubBGOhPn6HSB0E9JmeNHzuuLzM3ZQ"
        try:
            from placement_form_filler import autofill_placement_form
            auto_submit = bool(re.search(r'\b(submit|send\s*it|submit\s*it|direct\s*submit)\b', message, re.IGNORECASE))
            result = autofill_placement_form(form_url, auto_submit=auto_submit)
            if result.get("success"):
                title = result.get("form_title", "Placement Form")
                filled = result.get("filled_count", 0)
                total = result.get("total_questions", 0)
                prefilled = result.get("prefilled_url", "")
                fields = result.get("filled_fields", {})

                if auto_submit and result.get("submitted"):
                    response = f"I have automatically submitted your '{title}' placement form with all {filled}/{total} verified profile fields."
                else:
                    response = (
                        f"I have automatically filled the '{title}' placement form with all {filled}/{total} fields from your profile:\n\n"
                        f"• Name: {fields.get('Full Name', 'Pranesh Ramachandran')}\n"
                        f"• Reg No: {fields.get('Reg No', '727723EUCS164')}\n"
                        f"• Dept: {fields.get('Dept', 'CSE')} | Gender: {fields.get('Gender', 'Male')}\n"
                        f"• CGPA: {fields.get('U.G CGPA', '8.05')} | Arrears: {fields.get('arrear count ', '0')}\n"
                        f"• 10th: {fields.get('10th % [ eg : 85]', '84')}% | 12th: {fields.get('12th % /diploma  [ eg : 85]', '74')}%\n"
                        f"• Resume, GitHub & LeetCode (119 solved) attached.\n\n"
                        f"Ready to submit: {prefilled}"
                    )
                _send_json(handler, {
                    "response": response,
                    "reply": response,
                    "text": response,
                    "intent": "form_autofill",
                    "source": "placement_form_filler",
                    "prefilled_url": prefilled
                })
                _sse_broadcast("reply", {"role": "assistant", "text": response, "content": response, "intent": "form_autofill"})
                return
        except Exception as fe:
            logger.warning("Form autofill handler error: %s", fe)

    if not _BRAIN:
        _send_json(handler, {"response": "AI brain not available.", "reply": "AI brain not available.", "intent": "unknown", "source": "offline"})
        return

    try:
        intent   = _BRAIN.analyze_intent(full_prompt)
        response = _BRAIN.generate_response(intent, full_prompt)
        source   = "brain"

        # Broadcast to SSE clients
        _sse_broadcast("reply", {"role": "assistant", "text": response, "content": response, "intent": intent})

        # Async TTS on server only if explicitly requested
        if data.get("server_tts", False) and _TTS:
            threading.Thread(target=_TTS.speak, args=(response,), daemon=True).start()

        _send_json(handler, {"response": response, "reply": response, "text": response, "intent": intent, "source": source})
    except Exception as e:
        logger.error("Chat error: %s", traceback.format_exc())
        _send_json(handler, {"error": str(e)}, 500)


def _handle_location(handler: BaseHTTPRequestHandler) -> None:
    """POST /api/location {latitude: float, longitude: float} -> saves GPS coordinates."""
    data = _json_body(handler) or {}
    lat = data.get("latitude")
    lon = data.get("longitude")
    if lat is not None and lon is not None:
        try:
            import gps_manager
            gps_manager.save_location(float(lat), float(lon))
            _send_json(handler, {"success": True, "latitude": float(lat), "longitude": float(lon)})
            return
        except Exception as e:
            _send_json(handler, {"success": False, "error": str(e)}, 500)
            return
    _send_json(handler, {"success": False, "error": "Missing coordinates"}, 400)


def _handle_listen(handler: BaseHTTPRequestHandler) -> None:
    """POST /api/listen — listen via microphone on server, transcribe, get response, and speak."""
    try:
        from stt import listen as stt_listen
        logger.info("[STT] Starting server listen...")
        transcript = stt_listen(timeout=8.0, phrase_limit=7.0)
    except Exception as e:
        logger.warning("[STT] Listen error: %s", e)
        transcript = ""

    if not transcript:
        _send_json(handler, {"transcript": "", "reply": "I couldn't hear anything, sir.", "response": "I couldn't hear anything, sir."})
        return

    _sse_broadcast("stt", {"text": transcript, "role": "user"})

    response = ""
    intent = "unknown"
    if _BRAIN:
        try:
            intent = _BRAIN.analyze_intent(transcript)
            response = _BRAIN.generate_response(intent, transcript)
        except Exception as e:
            logger.error("Brain error in listen: %s", e)
            response = f"I heard '{transcript}', but encountered an error processing it."
    else:
        response = f"I heard '{transcript}', but AI brain is not loaded."

    _sse_broadcast("reply", {"role": "assistant", "text": response, "content": response, "intent": intent})

    if _TTS:
        threading.Thread(target=_TTS.speak, args=(response,), daemon=True).start()

    _send_json(handler, {"transcript": transcript, "reply": response, "response": response, "intent": intent})


def _handle_clear(handler: BaseHTTPRequestHandler) -> None:
    """POST /api/clear — clear conversation memory."""
    cleared = False
    try:
        from jarvis_ai_brain import clear_memory as ai_clear
        ai_clear()
        cleared = True
    except Exception as e:
        logger.warning("Clear memory in jarvis_ai_brain: %s", e)

    if _BRAIN and hasattr(_BRAIN, "context"):
        _BRAIN.context["conversation"] = []
        _BRAIN.context["last_intent"] = None
        _BRAIN.context["last_response"] = None
        _BRAIN.context["last_command"] = None
        cleared = True

    _sse_broadcast("clear", {"cleared": True})
    _send_json(handler, {"ok": True, "cleared": cleared, "message": "Memory cleared"})


def _handle_tts_stop(handler: BaseHTTPRequestHandler) -> None:
    """POST /api/tts_stop — stop active speech output."""
    if _TTS and hasattr(_TTS, "stop"):
        _TTS.stop()
    _sse_broadcast("tts_done", {"stopped": True})
    _send_json(handler, {"ok": True, "stopped": True})


def _handle_tts_status(handler: BaseHTTPRequestHandler) -> None:
    """POST /api/tts_status — check whether TTS is speaking."""
    speaking = False
    if _TTS and hasattr(_TTS, "is_speaking"):
        speaking = _TTS.is_speaking()
    _send_json(handler, {"speaking": speaking})


def _handle_tts(handler: BaseHTTPRequestHandler) -> None:
    """POST /api/tts {text} → stream audio/mpeg"""
    data = _json_body(handler)
    if data is None:
        _send_json(handler, {"error": "Invalid JSON"}, 400)
        return
    text = (data.get("text") or "").strip()
    if not text:
        _send_json(handler, {"error": "No text"}, 400)
        return
    if _TTS:
        threading.Thread(target=_TTS.speak, args=(text,), daemon=True).start()
    _send_json(handler, {"ok": True})


def _handle_sse(handler: BaseHTTPRequestHandler) -> None:
    """GET /api/sse — Server-Sent Events stream."""
    with _SSE_LOCK:
        if len(_SSE_CLIENTS) >= MAX_SSE:
            _send_json(handler, {"error": "Too many SSE clients"}, 503)
            return
        cid = str(uuid.uuid4())
        q: queue.Queue = queue.Queue(maxsize=64)
        _SSE_CLIENTS[cid] = q

    handler.send_response(200)
    handler.send_header("Content-Type", "text/event-stream")
    handler.send_header("Cache-Control", "no-cache")
    handler.send_header("X-Accel-Buffering", "no")
    handler.send_header("Access-Control-Allow-Origin", ALLOWED_ORIGINS)
    handler.end_headers()

    # Send initial connected event
    try:
        handler.wfile.write(b"event: connected\ndata: {\"status\": \"ok\"}\n\n")
        handler.wfile.flush()
    except Exception:
        with _SSE_LOCK:
            _SSE_CLIENTS.pop(cid, None)
        return

    try:
        while True:
            try:
                msg = q.get(timeout=30)
                handler.wfile.write(msg.encode("utf-8"))
                handler.wfile.flush()
            except queue.Empty:
                # Send keep-alive comment
                handler.wfile.write(b": ka\n\n")
                handler.wfile.flush()
    except (BrokenPipeError, ConnectionResetError, OSError):
        pass
    finally:
        with _SSE_LOCK:
            _SSE_CLIENTS.pop(cid, None)


def _handle_system_info(handler: BaseHTTPRequestHandler) -> None:
    try:
        import psutil
        import platform
        info = {
            "cpu": psutil.cpu_percent(),
            "ram": psutil.virtual_memory().percent,
            "disk": psutil.disk_usage('C:\\').percent if os.name == 'nt' else psutil.disk_usage('/').percent,
            "battery": psutil.sensors_battery().percent if psutil.sensors_battery() else 100,
            "os": platform.platform(),
            "status": "online",
        }
        _send_json(handler, info)
    except Exception as e:
        _send_json(handler, {"os": platform.platform(), "status": "online", "cpu": 0, "ram": 0})


def _handle_system(handler: BaseHTTPRequestHandler) -> None:
    data = _json_body(handler)
    action = (data or {}).get("action", "").lower().strip()
    if not action:
        _send_json(handler, {"error": "action required"}, 400)
        return

    if action in ("shutdown", "poweroff"):
        import subprocess
        logger.info("[System] PC Shutdown requested via authorized API call")
        subprocess.Popen(["shutdown", "/s", "/t", "3"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        _send_json(handler, {"result": "Shutdown command issued successfully"})
        return
    if action in ("lock", "lockscreen"):
        import subprocess
        logger.info("[System] PC Lock requested via API call")
        subprocess.Popen(["rundll32.exe", "user32.dll,LockWorkStation"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        _send_json(handler, {"result": "PC workstation locked successfully"})
        return

    if not _SYSTEM:
        _send_json(handler, {"error": "System access not available"}, 503)
        return
    try:
        fn_map = {
            "cpu":        lambda: _SYSTEM.get_cpu_usage(),
            "ram":        lambda: _SYSTEM.get_ram_usage(),
            "disk":       lambda: _SYSTEM.get_disk_usage(),
            "battery":    lambda: _SYSTEM.get_battery(),
            "screenshot": lambda: _SYSTEM.take_screenshot() if hasattr(_SYSTEM, "take_screenshot") else "Not supported",
            "lock":       lambda: _SYSTEM.lock_screen() if hasattr(_SYSTEM, "lock_screen") else "Not supported",
            "processes":  lambda: _SYSTEM.get_processes() if hasattr(_SYSTEM, "get_processes") else "Not supported",
        }
        result = fn_map.get(action, lambda: f"Unknown action: {action}")()
        _send_json(handler, {"result": result})
    except Exception as e:
        _send_json(handler, {"error": str(e)}, 500)


def _handle_voice_enroll(handler: BaseHTTPRequestHandler) -> None:
    """POST /api/voice/enroll {name: 'Owner', audio_b64: '...', code: '01001011'}"""
    try:
        import voice_id
        import base64
        import numpy as np
        data = _json_body(handler) or {}
        name = data.get("name", "Owner").strip()
        code = data.get("code", "01001011")
        audio_b64 = data.get("audio_b64")

        variation = data.get("variation", "baseline")
        if audio_b64:
            raw_bytes = base64.b64decode(audio_b64)
            if raw_bytes.startswith(b'RIFF'):
                import io, wave
                with wave.open(io.BytesIO(raw_bytes), 'rb') as wf:
                    sr_rate = wf.getframerate()
                    frames = wf.readframes(wf.getnframes())
                    audio_np = np.frombuffer(frames, dtype=np.int16).astype(np.float32) / 32768.0
            else:
                sr_rate = 16000
                audio_np = np.frombuffer(raw_bytes, dtype=np.int16).astype(np.float32) / 32768.0
            ok, msg = voice_id.enroll_from_audio(name, audio_np, sr_rate, confirmation_code=code, variation_label=variation)
            _send_json(handler, {"success": ok, "message": msg, "profiles": voice_id.get_profiles()})
        else:
            _send_json(handler, {"success": False, "error": "No audio data received. Record audio on device and send audio_b64."}, 400)
    except Exception as e:
        _send_json(handler, {"success": False, "error": str(e)}, 500)


def _handle_voice_verify(handler: BaseHTTPRequestHandler) -> None:
    """POST /api/voice/verify {audio_b64: '...'}"""
    try:
        import voice_id
        import base64
        import numpy as np
        data = _json_body(handler) or {}
        audio_b64 = data.get("audio_b64")
        if not audio_b64:
            _send_json(handler, {"success": False, "message": "Missing audio_b64"}, 400)
            return

        raw_bytes = base64.b64decode(audio_b64)
        audio_np = np.frombuffer(raw_bytes, dtype=np.int16).astype(np.float32) / 32768.0
        verified, speaker, conf = voice_id.verify_owner_voice(audio_np, 16000)
        _send_json(handler, {
            "success": True,
            "verified": verified,
            "speaker": speaker,
            "confidence": round(conf, 2),
            "is_owner": verified and speaker != "Guest"
        })
    except Exception as e:
        _send_json(handler, {"success": False, "error": str(e)}, 500)


def _handle_wake_verify(handler: BaseHTTPRequestHandler) -> None:
    """POST /api/wake/verify {audio_b64: '...'} -> {wake: bool, text: str, is_owner: bool, confidence: float}"""
    try:
        import base64
        import io
        import re
        import numpy as np
        import speech_recognition as sr

        data = _json_body(handler) or {}
        audio_b64 = data.get("audio_b64")
        if not audio_b64:
            _send_json(handler, {"wake": False, "error": "Missing audio"}, 400)
            return

        raw_bytes = base64.b64decode(audio_b64)
        sample_rate = data.get("sample_rate", 16000)

        # 1. Biometric Voice Signature Verification (Fast: ~50ms)
        import voice_id
        is_owner = False
        speaker = "Guest"
        conf = 0.0
        audio_float = np.frombuffer(raw_bytes, dtype=np.int16).astype(np.float32) / 32768.0

        # AGC normalization: boost quiet far-field audio, and attenuate clipped loud audio
        peak = float(np.max(np.abs(audio_float))) if len(audio_float) > 0 else 0.0
        if 0.003 < peak < 0.40:
            gain = min(6.0, 0.70 / peak)
            audio_float = np.clip(audio_float * gain, -1.0, 1.0)
            raw_bytes = (audio_float * 32767.0).astype(np.int16).tobytes()
        elif peak > 0.90:
            audio_float = np.clip(audio_float * (0.78 / peak), -1.0, 1.0)
            raw_bytes = (audio_float * 32767.0).astype(np.int16).tobytes()

        try:
            auth, speaker, conf = voice_id.verify_owner_voice(audio_float, sample_rate=sample_rate, min_confidence=0.50)
            is_owner = auth and ("Owner" in (speaker or ""))
        except Exception as ve:
            logger.warning("[WakeVerify] Voice biometric verification error: %s", ve)

        # Strict wake phrase matcher with word boundaries for ASTRA:
        # Prevents false wakes from casual words, reel dialogs, and video audio.
        def _check_wake_text(t: str) -> bool:
            if not t:
                return False
            low = t.lower().strip()
            wake_pattern = r'\b(hey\s*astra|astra|hi\s*astra|ok\s*astra|hello\s*astra)\b'
            return bool(re.search(wake_pattern, low))

        # Local Vosk Grammar STT (restricted to 'hey astra' / 'astra' / '[unk]' — fast offline ~150ms)
        text = ""
        try:
            from stt import _recognize_vosk_grammar
            text = _recognize_vosk_grammar(raw_bytes, sample_rate, ["hey astra", "astra", "[unk]"]) or ""
        except Exception:
            pass

        wake_match = _check_wake_text(text)

        # Optional custom openWakeWord model hook (drop hey_astra.onnx in AI_Assistant/models/)
        if not wake_match:
            try:
                from pathlib import Path as _Path
                _oww_path = _Path(__file__).resolve().parent / "models" / "hey_astra.onnx"
                if _oww_path.exists():
                    from openwakeword.model import Model as _OwwModel
                    global _OWW_MODEL
                    if "_OWW_MODEL" not in globals() or _OWW_MODEL is None:
                        _OWW_MODEL = _OwwModel(wakeword_models=[str(_oww_path)], inference_framework="onnx")
                    _oww_MODEL_inst = _OWW_MODEL
                    _oww_MODEL_inst.reset()
                    _pcm_i16 = np.frombuffer(raw_bytes, dtype=np.int16)
                    for _i in range(0, len(_pcm_i16), 1280):
                        _frame = _pcm_i16[_i:_i + 1280]
                        if len(_frame) == 1280:
                            _preds = _oww_MODEL_inst.predict(_frame)
                            if any(float(v) >= 0.50 for v in _preds.values()):
                                wake_match = True
                                text = "hey astra"
                                break
            except Exception as _oww_err:
                logger.debug("[WakeVerify] openWakeWord skipped: %s", _oww_err)

        # Cloud STT fallback (single fast en-IN check only when real speech energy is present)
        if not wake_match and peak > 0.04:
            audio_data = sr.AudioData(raw_bytes, sample_rate, 2)
            candidates = []
            try:
                from stt import _recognize_google_https
                res_all = _recognize_google_https(audio_data, language="en-IN", show_all=True)
                if isinstance(res_all, dict) and "alternative" in res_all:
                    candidates = [alt.get("transcript", "") for alt in res_all["alternative"] if alt.get("transcript")]
                elif isinstance(res_all, str) and res_all:
                    candidates = [res_all]
            except Exception:
                pass

            for cand in candidates:
                if _check_wake_text(cand):
                    wake_match = True
                    text = cand
                    break
            if not text and candidates:
                text = candidates[0]

        logger.info("[WakeVerify] %d bytes -> text: '%s' | speaker: %s (conf: %.2f, owner: %s) -> wake: %s",
                    len(raw_bytes), text, speaker, conf, is_owner, wake_match)

        if wake_match:
            _sse_broadcast("wake", {
                "detected": True,
                "source": "verified_kws",
                "speaker": speaker,
                "confidence": round(conf, 2),
                "ts": int(time.time()),
            })

        _send_json(handler, {
            "wake": wake_match,
            "text": text if text else ("hey astra" if wake_match else ""),
            "is_owner": is_owner,
            "speaker": speaker,
            "confidence": round(conf, 2),
        })
    except Exception as e:
        logger.warning("[WakeVerify] Error: %s", e)
        _send_json(handler, {"wake": False, "error": str(e)}, 500)


def _handle_voice_command(handler: BaseHTTPRequestHandler) -> None:
    """POST /api/voice/command {audio_b64: '...', sample_rate: 16000} -> transcribes and runs brain."""
    try:
        import base64
        import numpy as np
        import speech_recognition as sr

        data = _json_body(handler) or {}
        audio_b64 = data.get("audio_b64")
        if not audio_b64:
            _send_json(handler, {"success": False, "error": "Missing audio_b64"}, 400)
            return

        raw_bytes = base64.b64decode(audio_b64)
        sample_rate = int(data.get("sample_rate", 16000))

        # Far-field AGC normalization
        audio_float = np.frombuffer(raw_bytes, dtype=np.int16).astype(np.float32) / 32768.0
        peak = float(np.max(np.abs(audio_float))) if len(audio_float) > 0 else 0.0
        if 0.003 < peak < 0.45:
            gain = min(6.0, 0.75 / peak)
            audio_float = np.clip(audio_float * gain, -1.0, 1.0)
            raw_bytes = (audio_float * 32767.0).astype(np.int16).tobytes()

        # Strict Owner Voice ID gate for lock-screen commands
        if bool(data.get("require_owner_voice")):
            try:
                import voice_id
                auth, speaker, conf = voice_id.verify_owner_voice(audio_float, sample_rate=sample_rate, min_confidence=0.25)
                is_owner = bool(auth and "Owner" in (speaker or ""))
            except Exception as ve:
                logger.warning("[VoiceCommand] Voice ID verification error: %s", ve)
                is_owner, speaker, conf = False, "Guest", 0.0
            if not is_owner:
                logger.warning("[VoiceCommand] REJECTED on lock screen (speaker=%s, conf=%.2f)", speaker, conf)
                _send_json(handler, {
                    "success": True,
                    "transcript": "",
                    "reply": "Voice signature not recognized. Unlock your phone to continue.",
                    "rejected_voice": True,
                })
                return

        audio_data = sr.AudioData(raw_bytes, sample_rate, 2)
        transcript = ""
        try:
            from stt import _recognize_google_https
            transcript = _recognize_google_https(audio_data, language="en-IN") or ""
        except Exception:
            pass

        if not transcript:
            try:
                recognizer = sr.Recognizer()
                transcript = recognizer.recognize_google(audio_data, language="en-US") or ""
            except Exception:
                pass

        if not transcript:
            try:
                from stt import _recognize_vosk
                transcript = _recognize_vosk(raw_bytes, sample_rate) or ""
            except Exception:
                pass

        transcript = transcript.strip()
        if not transcript:
            _send_json(handler, {"success": False, "transcript": "", "reply": ""})
            return

        logger.info("[VoiceCommand] Transcribed: '%s'", transcript)
        _sse_broadcast("transcript", {"role": "user", "text": transcript, "content": transcript})

        reply = "AI brain not available."
        intent = "unknown"
        if _BRAIN:
            intent = _BRAIN.analyze_intent(transcript)
            reply = _BRAIN.generate_response(intent, transcript)
            _sse_broadcast("reply", {"role": "assistant", "text": reply, "content": reply, "intent": intent})

        _send_json(handler, {
            "success": True,
            "transcript": transcript,
            "reply": reply,
            "intent": intent,
        })
    except Exception as e:
        logger.warning("[VoiceCommand] Error: %s", e)
        _send_json(handler, {"success": False, "error": str(e)}, 500)


def _handle_diagnostics_log(handler: BaseHTTPRequestHandler) -> None:
    """POST /api/diagnostics/log {logs: [...], device: '...'}"""
    try:
        data = _json_body(handler) or {}
        logs = data.get("logs", [])
        device = data.get("device", "NothingPhone2")
        from pathlib import Path
        log_file = Path(__file__).parent / "jarvis_system_diagnostics.log"
        with open(log_file, "a", encoding="utf-8") as f:
            f.write(f"\n--- Diagnostic Log Sync from {device} at {time.strftime('%Y-%m-%d %H:%M:%S')} ---\n")
            for item in logs:
                f.write(f"{item}\n")
        logger.info("[Diagnostics] Stored %d log entries from %s", len(logs), device)
        _send_json(handler, {"success": True, "count": len(logs)})
    except Exception as e:
        _send_json(handler, {"success": False, "error": str(e)}, 500)


def _handle_call(handler: BaseHTTPRequestHandler) -> None:
    """POST /api/call {to, message} → place a Twilio phone call"""
    data = _json_body(handler)
    to      = (data or {}).get("to", "").strip()
    message = (data or {}).get("message", "Hello, this is JARVIS calling.").strip()
    if not to:
        _send_json(handler, {"success": False, "message": "Missing 'to' phone number"}, 400)
        return
    if not _TWILIO:
        _send_json(handler, {"success": False, "message": "Twilio module not loaded"}, 503)
        return
    result = _TWILIO.make_call(to, message)
    _send_json(handler, result, 200 if result["success"] else 500)


def _handle_sms(handler: BaseHTTPRequestHandler) -> None:
    """POST /api/sms {to, message} → send a Twilio SMS"""
    data    = _json_body(handler)
    to      = (data or {}).get("to", "").strip()
    message = (data or {}).get("message", "").strip()
    if not to or not message:
        _send_json(handler, {"success": False, "message": "Missing 'to' or 'message'"}, 400)
        return
    if not _TWILIO:
        _send_json(handler, {"success": False, "message": "Twilio module not loaded"}, 503)
        return
    result = _TWILIO.send_sms(to, message)
    _send_json(handler, result, 200 if result["success"] else 500)


def _handle_voice_profiles(handler: BaseHTTPRequestHandler) -> None:
    if not _VOICE_ID:
        _send_json(handler, {"profiles": []})
        return
    try:
        _send_json(handler, {"profiles": _VOICE_ID.list_profiles()})
    except Exception as e:
        _send_json(handler, {"error": str(e)}, 500)


# ── Placement & Job Form Autofill ─────────────────────────────────────────────

def _handle_form_autofill(handler: BaseHTTPRequestHandler) -> None:
    """POST /api/form/autofill {url: str, auto_submit: bool}"""
    data = _json_body(handler) or {}
    url = (data.get("url") or "").strip()
    auto_submit = bool(data.get("auto_submit", False))
    if not url:
        _send_json(handler, {"success": False, "error": "Missing 'url' parameter."}, 400)
        return
    try:
        from placement_form_filler import autofill_placement_form
        res = autofill_placement_form(url, auto_submit=auto_submit)
        _send_json(handler, res, 200 if res.get("success") else 500)
    except Exception as e:
        logger.error("Form autofill endpoint error: %s", e)
        _send_json(handler, {"success": False, "error": str(e)}, 500)


def _handle_form_profile_get(handler: BaseHTTPRequestHandler) -> None:
    """GET /api/form/profile -> returns current student profile"""
    try:
        from placement_form_filler import load_student_profile
        _send_json(handler, {"success": True, "profile": load_student_profile()})
    except Exception as e:
        _send_json(handler, {"success": False, "error": str(e)}, 500)


def _handle_form_profile_set(handler: BaseHTTPRequestHandler) -> None:
    """POST /api/form/profile {profile: dict} -> updates student profile"""
    data = _json_body(handler) or {}
    profile = data.get("profile") if "profile" in data else data
    if not profile or not isinstance(profile, dict):
        _send_json(handler, {"success": False, "error": "Invalid profile data"}, 400)
        return
    try:
        from placement_form_filler import save_student_profile
        ok = save_student_profile(profile)
        _send_json(handler, {"success": ok})
    except Exception as e:
        _send_json(handler, {"success": False, "error": str(e)}, 500)


# ── Device registry + emergency (delegated to existing modules) ───────────────

def _handle_devices(handler: BaseHTTPRequestHandler) -> None:
    try:
        from device_registry import handle_api_request
        data = _json_body(handler) or {}
        result = handle_api_request(data)
        status_code = 400 if (result.get("ok") is False or result.get("success") is False) else 200
        _send_json(handler, result, status_code)
    except Exception as e:
        _send_json(handler, {"ok": False, "success": False, "error": str(e)}, 500)


def _handle_emergency(handler: BaseHTTPRequestHandler) -> None:
    try:
        from emergency_protocol import handle_api_request
        data = _json_body(handler) or {}
        result = handle_api_request(data)
        status_code = 400 if (result.get("ok") is False or result.get("success") is False) else 200
        _send_json(handler, result, status_code)
    except Exception as e:
        _send_json(handler, {"ok": False, "success": False, "error": str(e)}, 500)



def _handle_wake_toggle(handler: BaseHTTPRequestHandler) -> None:
    """POST /api/wake {enabled: bool} — toggle wake word listening."""
    data = _json_body(handler) or {}
    if not _WAKE:
        _send_json(handler, {"success": False, "enabled": False, "message": "Wake word module not loaded"})
        return
    enabled = data.get("enabled")
    try:
        if enabled is True and not _WAKE.is_active():
            _WAKE.start(wake_callback=lambda: _sse_broadcast("wake", {"detected": True, "ts": int(time.time())}))
            _send_json(handler, {"success": True, "enabled": True, "message": "Wake word listening started"})
        elif enabled is False and _WAKE.is_active():
            _WAKE.stop()
            _send_json(handler, {"success": True, "enabled": False, "message": "Wake word listening stopped"})
        else:
            # Return current status
            _send_json(handler, {"success": True, "enabled": _WAKE.is_active()})
    except Exception as e:
        _send_json(handler, {"success": False, "message": str(e)}, 500)


def _handle_vision_capture(handler: BaseHTTPRequestHandler) -> None:
    """POST /api/vision/capture {cloud: bool} -> captures camera and analyzes."""
    data = _json_body(handler) or {}
    use_cloud = bool(data.get("cloud", False))
    try:
        from vision_module import capture_and_describe
        result = capture_and_describe(use_cloud=use_cloud)
        _sse_broadcast("vision", {"type": "camera_capture", "result": result, "ts": int(time.time())})
        _send_json(handler, {"success": True, "result": result})
    except Exception as e:
        logger.error("Vision capture error: %s", traceback.format_exc())
        _send_json(handler, {"success": False, "error": str(e)}, 500)


def _handle_vision_screen(handler: BaseHTTPRequestHandler) -> None:
    """POST /api/vision/screen {cloud: bool} -> captures screen and analyzes."""
    data = _json_body(handler) or {}
    use_cloud = bool(data.get("cloud", False))
    try:
        from vision_module import read_screen_and_describe
        result = read_screen_and_describe(use_cloud=use_cloud)
        _sse_broadcast("vision", {"type": "screen_capture", "result": result, "ts": int(time.time())})
        _send_json(handler, {"success": True, "result": result})
    except Exception as e:
        logger.error("Vision screen error: %s", traceback.format_exc())
        _send_json(handler, {"success": False, "error": str(e)}, 500)


def _handle_document(handler: BaseHTTPRequestHandler) -> None:
    """POST /api/document {action, file_b64, file_path, filename, query} -> processes or queries document."""
    data = _json_body(handler) or {}
    file_b64 = data.get("file_b64")
    file_path = data.get("file_path")
    filename = data.get("filename", "document.pdf")
    query = (data.get("query") or "").strip()

    extracted_text = ""
    try:
        if file_b64:
            import base64
            file_bytes = base64.b64decode(file_b64)
            # Try plain UTF-8 text first
            try:
                extracted_text = file_bytes.decode("utf-8")
            except Exception:
                # If PDF, attempt PyPDF2
                if filename.lower().endswith(".pdf"):
                    try:
                        import io
                        import PyPDF2
                        reader = PyPDF2.PdfReader(io.BytesIO(file_bytes))
                        extracted_text = "\n".join([page.extract_text() or "" for page in reader.pages])
                    except Exception as pe:
                        logger.warning("PDF extraction failed: %s", pe)
                if not extracted_text:
                    try:
                        extracted_text = file_bytes.decode("latin-1", errors="ignore")
                    except Exception:
                        extracted_text = f"[Binary file: {filename}, size: {len(file_bytes)} bytes]"
        elif file_path and os.path.exists(file_path):
            with open(file_path, "r", encoding="utf-8", errors="ignore") as f:
                extracted_text = f.read()

        if not extracted_text.strip():
            extracted_text = f"Document '{filename}' could not be extracted as text."

        preview = extracted_text[:8000]

        prompt = (
            f"You are JARVIS. The user has uploaded an attached document titled '{filename}'.\n\n"
            f"--- Document Content ---\n{preview}\n-------------------------\n\n"
        )
        if query:
            prompt += f"User Query regarding the document: {query}\nPlease answer the question accurately based on the document."
        else:
            prompt += "Please provide a concise executive summary of this document, highlighting the key points, main conclusions, and actionable takeaways."

        response = ""
        # Skip _BRAIN intent routing for documents — it misclassifies structured prompts.
        # Always go directly to the LLM (jarvis_ai_brain.ask) which handles free-form text properly.
        try:
            from jarvis_ai_brain import ask as ai_ask
            response = ai_ask(prompt)
        except Exception as ae:
            logger.warning("AI brain unavailable for document: %s", ae)

        if not response:
            # Clean local fallback: extract key lines from the document directly
            lines = [l.strip() for l in extracted_text.splitlines() if l.strip()]
            key_lines = lines[:15]
            snippet = "\n".join(key_lines)
            if query:
                response = f"I couldn't reach the AI for detailed analysis. Here is the relevant excerpt from '{filename}':\n\n{snippet}"
            else:
                response = (
                    f"**{filename}** — {len(extracted_text):,} characters\n\n"
                    f"**Document Preview:**\n{snippet}\n\n"
                    f"*(Connect API keys in .env for full AI-powered analysis)*"
                )

        _sse_broadcast("document", {"filename": filename, "summary": response, "query": query})
        _send_json(handler, {"success": True, "reply": response, "summary": response, "filename": filename})
    except Exception as e:
        logger.error("Document handler error: %s", traceback.format_exc())
        _send_json(handler, {"success": False, "error": str(e)}, 500)


# ── Request handler ───────────────────────────────────────────────────────────

class JarvisHandler(BaseHTTPRequestHandler):
    server_version = "JarvisNeuralGrid/4.0"

    def __init__(self, *args, **kwargs):
        super().__init__(*args, **kwargs)

    def log_message(self, fmt, *args) -> None:  # type: ignore[override]
        rid = getattr(self, "_request_id", "?")
        logger.info("http client=%s request_id=%s " + fmt, self.client_address[0], rid, *args)

    def handle_one_request(self) -> None:
        self._request_id = uuid.uuid4().hex
        try:
            super().handle_one_request()
        except TimeoutError as e:
            logger.info("Request timed out: %s", e)
        except (ConnectionResetError, ConnectionAbortedError, BrokenPipeError):
            pass

    def _cors_preflight(self) -> bool:
        if self.command == "OPTIONS":
            self.send_response(204)
            self.send_header("Access-Control-Allow-Origin", ALLOWED_ORIGINS)
            self.send_header("Access-Control-Allow-Methods", "GET, POST, DELETE, OPTIONS")
            self.send_header("Access-Control-Allow-Headers", "Content-Type, Authorization")
            self.end_headers()
            return True
        return False

    def do_OPTIONS(self) -> None:
        self._cors_preflight()

    def do_GET(self) -> None:
        parsed = urlparse(self.path)
        path   = parsed.path.rstrip("/") or "/"
        logger.info("do_GET received path=%s", path)

        if path in ("/health/ready", "/health/ready/"):
            _handle_health_ready(self)
        elif path in ("/health",):
            _handle_health(self)
        elif path in ("/api/status",):
            _handle_status(self)
        elif path in ("/api/sse", "/api/events"):  # /api/events = alias used by Neural Grid UI
            _handle_sse(self)
        elif path in ("/api/system/info",):
            _handle_system_info(self)
        elif path in ("/api/voice/profiles",):
            _handle_voice_profiles(self)
        elif path in ("/api/form/profile",):
            _handle_form_profile_get(self)
        else:
            # Serve static UI files
            self._serve_static(parsed.path)

    def do_POST(self) -> None:
        if self._cors_preflight():
            return
        parsed = urlparse(self.path)
        path   = parsed.path.rstrip("/") or "/"

        route_map = {
            "/api/chat":             _handle_chat,
            "/api/listen":           _handle_listen,
            "/api/clear":            _handle_clear,
            "/api/tts":              _handle_tts,
            "/api/tts_stop":         _handle_tts_stop,
            "/api/tts_status":       _handle_tts_status,
            "/api/system":           _handle_system,
            "/api/call":             _handle_call,
            "/api/sms":              _handle_sms,
            "/api/status":           _handle_status,
            "/api/wake":             _handle_wake_toggle,
            "/api/devices":          _handle_devices,
            "/api/emergency":        _handle_emergency,
            "/api/voice/enroll":     _handle_voice_enroll,
            "/api/voice/verify":     _handle_voice_verify,
            "/api/voice/command":    _handle_voice_command,
            "/api/wake/verify":      _handle_wake_verify,
            "/api/diagnostics/log":  _handle_diagnostics_log,
            "/api/location":         _handle_location,
            "/api/vision/capture":   _handle_vision_capture,
            "/api/vision/screen":    _handle_vision_screen,
            "/api/document":         _handle_document,
            "/api/form/autofill":    _handle_form_autofill,
            "/api/form/profile":     _handle_form_profile_set,
        }
        handler_fn = route_map.get(path)
        if handler_fn:
            handler_fn(self)
        else:
            _send_json(self, {"error": "Not found"}, 404)

    def _serve_static(self, path: str) -> None:
        """Serve a file from the neural_grid_ui directory."""
        # Sanitize path
        safe = path.lstrip("/") or "index.html"
        if not safe:
            safe = "index.html"
        # Prevent directory traversal
        target = (UI_DIR / safe).resolve()
        if not str(target).startswith(str(UI_DIR.resolve())):
            _send_plain(self, "Forbidden", 403)
            return
        if target.is_dir():
            target = target / "index.html"
        if not target.exists():
            _send_plain(self, "Not Found", 404)
            return
        ext    = target.suffix.lower()
        ctype  = {
            ".html": "text/html; charset=utf-8",
            ".js":   "application/javascript",
            ".css":  "text/css",
            ".json": "application/json",
            ".png":  "image/png",
            ".ico":  "image/x-icon",
            ".svg":  "image/svg+xml",
            ".webp": "image/webp",
        }.get(ext, "application/octet-stream")
        data = target.read_bytes()
        self.send_response(200)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Access-Control-Allow-Origin", ALLOWED_ORIGINS)
        self.send_header("Cache-Control", "no-cache")
        self.end_headers()
        self.wfile.write(data)


# ── Threaded HTTP server ───────────────────────────────────────────────────────

class ThreadedHTTPServer(ThreadingMixIn, HTTPServer):
    daemon_threads   = True
    allow_reuse_address = True
    timeout          = SOCK_TIMEOUT


class BoundedThreadingHTTPServer(ThreadedHTTPServer):
    def __init__(self, server_address, RequestHandlerClass, max_workers=16, metrics=None):
        self.max_workers = max_workers
        self.metrics = metrics if metrics is not None else {}
        super().__init__(server_address, RequestHandlerClass)


METRICS: dict[str, Any] = {"requests_total": 0, "active_connections": 0}



# ── Entry point ────────────────────────────────────────────────────────────────

_START_TIME = time.time()


def main() -> None:
    # Re-enforce emergency lockdown immediately if PC was force-shutdown while locked
    try:
        from emergency_protocol import enforce_if_active
        if enforce_if_active("server_startup"):
            logger.warning("Emergency lockdown re-enforced on server startup!")
    except Exception as e:
        logger.warning("Emergency startup check failed: %s", e)

    # Init components in background so server is ready faster
    init_thread = threading.Thread(target=_init_components, name="jarvis-init", daemon=True)
    init_thread.start()

    server = ThreadedHTTPServer((HOST, PORT), JarvisHandler)
    logger.info("Neural Grid running at http://%s:%d workers=%d", HOST, PORT, MAX_WORKERS)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        logger.info("Shutting down…")
        server.shutdown()


if __name__ == "__main__":
    main()
