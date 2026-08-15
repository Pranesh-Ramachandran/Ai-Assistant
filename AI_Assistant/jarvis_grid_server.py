"""
JARVIS Neural Grid API Server — Full Feature Build
Endpoints:
  POST /api/chat          — text chat
  POST /api/listen        — STT: record mic → return transcript + AI reply
  POST /api/voice_id      — identify speaker from mic
  POST /api/enroll        — enroll new voice profile
  POST /api/devices       — pair/list/revoke trusted Jarvis devices
  POST /api/emergency     — activate/deactivate/status emergency lockdown
  POST /api/status        — system + AI status
  POST /api/clear         — clear conversation memory
  POST /api/system        — system info (battery, cpu, ram, wifi)
  POST /api/wake          — start/stop wake word listener
  POST /api/clap          — start/stop double-clap listener
"""
import sys, os, json, threading, time, re, glob, logging, hmac, signal, uuid
from logging.handlers import RotatingFileHandler

# ── Load Environment Variables ────────────────────────────────────────────────
env_path = os.path.join(os.path.dirname(__file__), "jarvis.env")
if os.path.exists(env_path):
    with open(env_path, "r") as f:
        for line in f:
            line = line.strip()
            if line and not line.startswith("#") and "=" in line:
                key, val = line.split("=", 1)
                # Deployment environment takes precedence over the local file.
                os.environ.setdefault(key.strip(), val.strip())

# ── Privacy-aware rotating logging ───────────────────────────────────────────
_log_file = os.path.join(os.path.dirname(__file__), "server.log")
_file_handler = RotatingFileHandler(
    _log_file,
    maxBytes=max(1, int(os.getenv("JARVIS_LOG_MAX_MB", "5"))) * 1024 * 1024,
    backupCount=max(1, int(os.getenv("JARVIS_LOG_BACKUPS", "3"))),
    encoding="utf-8",
)
logging.basicConfig(
    level=getattr(logging, os.getenv("JARVIS_LOG_LEVEL", "INFO").upper(), logging.INFO),
    format="%(asctime)s [%(levelname)s] %(name)s %(message)s",
    handlers=[_file_handler, logging.StreamHandler(sys.stdout)],
    force=True,
)
logger = logging.getLogger("JARVIS")
if os.path.exists(env_path):
    logger.info("Loaded environment variables from jarvis.env")
else:
    logger.warning("jarvis.env not found")

sys.path.insert(0, os.path.dirname(__file__))

# ── Startup cleanup: remove stale tmp JSON files ──────────────────────────────
for _f in glob.glob(os.path.join(os.path.dirname(__file__), "tmp*.json")):
    try:
        os.remove(_f)
    except Exception:
        pass

from http.server import SimpleHTTPRequestHandler
from urllib.parse import urlparse
import base64
from production_runtime import (
    BoundedThreadingHTTPServer,
    ConfirmationGuard,
    Metrics,
    ServerConfig,
    redacted_text,
    validate_payload,
)

UI_DIR = os.path.join(os.path.dirname(__file__), "neural_grid_ui")
CONFIG = ServerConfig.from_env()
HOST   = CONFIG.host
PORT   = CONFIG.port
METRICS = Metrics()
CONFIRMATIONS = ConfirmationGuard(CONFIG.require_confirmation)
_shutdown_event = threading.Event()

# ── AI Brain ──────────────────────────────────────────────────────────────────
try:
    from jarvis_ai_brain import ask as ai_ask, get_status as ai_status, clear_memory
    AI_READY = True
    print("[JARVIS] AI brain loaded OK")
except Exception as e:
    AI_READY = False
    print(f"[JARVIS] AI brain unavailable: {e}")
    def ai_ask(text, **kw): return f"AI brain offline. You said: {text}"
    def ai_status(): return {"ai_mode": "offline"}
    def clear_memory(): pass

# ── TTS ───────────────────────────────────────────────────────────────────────
try:
    from fast_tts import speak as tts_speak, stop_speaking, set_playback_start_callback, set_playback_end_callback
    TTS_READY = True
    print("[JARVIS] TTS loaded OK")
except Exception as e:
    TTS_READY = False
    def tts_speak(t, **kw): print(f"[TTS] {t}")
    def stop_speaking(): pass
    def set_playback_start_callback(fn): pass
    def set_playback_end_callback(fn): pass

_tts_speaking = False
_tts_lock = threading.Lock()

def _on_tts_started():
    """Called by fast_tts the moment audio begins playing."""
    try:
        _push_event("tts_start", {})
    except Exception as e:
        print(f"[TTS] Start callback error: {e}")

def _on_tts_ended():
    """Called by fast_tts when audio playback really ends."""
    global _tts_speaking, _passive_listen_active, _passive_listen_timer
    # Always reset speaking flag first so it can't get stuck
    with _tts_lock:
        _tts_speaking = False
    if not PASSIVE_FOLLOWUP_ENABLED:
        return

    try:
        _push_event("tts_done", {})
    except Exception as e:
        print(f"[TTS] End push error: {e}")
    
    try:
        # Activate passive listening for 5 seconds after TTS ends
        with _passive_listen_lock:
            _passive_listen_active = True
            if _passive_listen_timer:
                _passive_listen_timer.cancel()
            def _end_passive_listen():
                global _passive_listen_active
                with _passive_listen_lock:
                    _passive_listen_active = False
                print("[JARVIS] Passive listening window closed.")
            _passive_listen_timer = threading.Timer(PASSIVE_LISTEN_TIMEOUT, _end_passive_listen)
            _passive_listen_timer.daemon = True
            _passive_listen_timer.start()
            print(f"[JARVIS] Passive listening active for {PASSIVE_LISTEN_TIMEOUT}s")
            threading.Thread(target=_passive_listen_monitor, daemon=True).start()
    except Exception as e:
        print(f"[TTS] Passive listen setup error: {e}")


def _passive_listen_monitor():
    """Monitor microphone during passive listening window - no wake word needed."""
    global _passive_listen_active
    
    # Reuse stt module's listen() instead of creating new Recognizer/Microphone instances
    if not STT_READY:
        return
    
    try:
        start_time = time.time()
        while _passive_listen_active and (time.time() - start_time) < PASSIVE_LISTEN_TIMEOUT:
            # Disable passive mode before recording to prevent re-entry
            with _passive_listen_lock:
                if not _passive_listen_active:
                    break
                _passive_listen_active = False
                if _passive_listen_timer:
                    _passive_listen_timer.cancel()
            
            print("[Passive] Listening for command...")
            transcript = stt_listen()
            
            if transcript:
                if _is_wake_only(transcript):
                    print("[Passive] Wake phrase heard; waiting for the actual command")
                    _push_event("wake", {"state": "listening"})
                    _auto_listen_respond()
                    return
                logger.info("Passive transcript %s", redacted_text(transcript, CONFIG.log_transcripts))
                _push_event("stt", {"text": transcript})
                reply = _clean_ai_text(ai_ask(transcript))
                logger.info("Passive reply %s", redacted_text(reply, CONFIG.log_transcripts))
                _push_event("reply", {"text": reply})
                if TTS_READY and reply:
                    _speak_tracked(reply)
            else:
                print("[Passive] No speech detected in window")
            return  # Exit after one attempt
    except Exception as e:
        print(f"[Passive Listen] Error: {e}")

# ── TTS worker queue — prevents blocking HTTP threads on audio playback ─────
import queue as _queue
_tts_queue: _queue.Queue = _queue.Queue(maxsize=2)

def _tts_worker_loop():
    """Dedicated daemon thread: drains TTS queue so HTTP threads never block."""
    while not _shutdown_event.is_set():
        try:
            text = _tts_queue.get(timeout=1)
            tts_speak(text)
            _tts_queue.task_done()
        except _queue.Empty:
            pass
        except Exception as e:
            print(f"[TTS Worker] error: {e}")

_tts_worker_thread = threading.Thread(target=_tts_worker_loop, daemon=True, name="jarvis-tts-worker")
_tts_worker_thread.start()

def _speak_tracked(text):
    """Queue text for TTS. Never blocks the calling thread."""
    global _tts_speaking
    with _tts_lock:
        _tts_speaking = True
    # Drop oldest item if queue is full (don't let stale replies pile up)
    if _tts_queue.full():
        try:
            _tts_queue.get_nowait()
            _tts_queue.task_done()
        except _queue.Empty:
            pass
    try:
        _tts_queue.put_nowait(text)
    except _queue.Full:
        pass  # Already full after drain attempt — skip this speak

def _clean_ai_text(text):
    """Remove leaked tool markup, raw JSON objects, and redundant prefixes before returning or speaking."""
    if text is None:
        return ""
    text = str(text)
    # Remove markdown code blocks if they contain json tool calls
    text = re.sub(r'```(?:json)?\s*\{.*?\}\s*```', '', text, flags=re.DOTALL | re.IGNORECASE)
    text = re.sub(r'```[a-zA-Z]*\n?', '', text)
    # Remove <function> tags
    text = re.sub(r'<function[^>]*>.*?</function>', '', text, flags=re.DOTALL | re.IGNORECASE)
    text = re.sub(r'<function=[^>]*/?>', '', text, flags=re.IGNORECASE)
    text = re.sub(r'</function>', '', text, flags=re.IGNORECASE)
    text = re.sub(r'<function[^>]*>', '', text, flags=re.IGNORECASE)
    if '<function' in text.lower():
        match = re.search(r'<function', text, flags=re.IGNORECASE)
        if match:
            text = text[:match.start()]
    # Remove tool call signatures like get_weather>{"location":"..."}
    text = re.sub(r'(?:get_weather|get_information|get_news|get_time|set_alarm|control_light|call_sms|play_game)\s*>\s*\{[^}]*\}', '', text, flags=re.IGNORECASE)
    text = re.sub(r'(?:get_weather|get_information|get_news|get_time|set_alarm|control_light|call_sms|play_game)\s*>\s*', '', text, flags=re.IGNORECASE)
    # Remove raw JSON tool calls: {"name":"...","parameters":{...}} or {"name":"..."}
    text = re.sub(r'\{[\s\n]*"name"[\s\n]*:[\s\n]*"([^"]+)"[^{}]*\}', '', text, flags=re.DOTALL | re.IGNORECASE)
    text = re.sub(r'\{[\s\n]*"(?:name|function)"[\s\n]*:[^{}]*\}', '', text, flags=re.DOTALL | re.IGNORECASE)
    text = re.sub(r'\{[^{}]*"(?:location|query|category|room|action|type|time_str|message|command)"[^{}]*\}', '', text, flags=re.DOTALL | re.IGNORECASE)
    text = re.sub(r'^\s*\{[^}]*\}\s*$', '', text, flags=re.DOTALL)
    # Remove lead prefixes like "JARVIS:", "Assistant:", "System:"
    text = re.sub(r'^(?:JARVIS|Assistant|System)\s*:\s*', '', text, flags=re.IGNORECASE)
    text = re.sub(r'\s+', ' ', text)
    return text.strip()

def is_tts_speaking():
    with _tts_lock:
        return _tts_speaking

# register callback after TTS is loaded
if TTS_READY:
    set_playback_start_callback(_on_tts_started)
    set_playback_end_callback(_on_tts_ended)

# ── STT ───────────────────────────────────────────────────────────────────────
try:
    from stt import listen as stt_listen
    STT_READY = True
    print("[JARVIS] STT loaded OK")
except Exception as e:
    STT_READY = False
    def stt_listen(): return ""
    print(f"[JARVIS] STT unavailable: {e}")

# ── Voice ID ──────────────────────────────────────────────────────────────────
try:
    from voice_id import identify_from_mic, enroll_from_mic, get_profiles, delete_profile
    VOICE_ID_READY = True
    print("[JARVIS] Voice ID loaded OK")
except Exception as e:
    VOICE_ID_READY = False
    def identify_from_mic(**kw): return ("Guest", 0.0)
    def enroll_from_mic(name, **kw): return False
    def get_profiles(): return []
    def delete_profile(name): return False
    print(f"[JARVIS] Voice ID unavailable: {e}")

# ── Wake Word ─────────────────────────────────────────────────────────────────
try:
    from wake_word_detector import EfficientWakeWordSystem
    WAKE_READY = True
except Exception as e:
    WAKE_READY = False
    print(f"[JARVIS] Wake word unavailable: {e}")

# ── Double Clap Trigger ───────────────────────────────────────────────────────
try:
    from clap_trigger import DoubleClapTrigger
    CLAP_READY = True
except Exception as e:
    CLAP_READY = False
    print(f"[JARVIS] Clap trigger unavailable: {e}")

# ── System Access ─────────────────────────────────────────────────────────────
try:
    from system_access import get_system_info, get_battery, get_wifi_info, get_cpu_usage, get_ram_usage
    SYSTEM_READY = True
    print("[JARVIS] System access loaded OK")
except Exception as e:
    SYSTEM_READY = False
    def get_system_info(): return "System info unavailable."
    def get_battery(): return "Battery info unavailable."
    def get_wifi_info(): return "WiFi info unavailable."
    def get_cpu_usage(): return "CPU info unavailable."
    def get_ram_usage(): return "RAM info unavailable."

# ── Wake word state ───────────────────────────────────────────────────────────
_wake_system = None
_wake_active = False
_wake_lock   = threading.Lock()

# ── Clap trigger state ────────────────────────────────────────────────────────
_clap_system = None
_clap_active = False
_clap_lock = threading.Lock()
CLAP_TRIGGER_ENABLED = os.getenv("JARVIS_CLAP_TRIGGER", "false").lower() in {
    "1", "true", "yes", "on"
}
CLAP_THRESHOLD = float(os.getenv("JARVIS_CLAP_THRESHOLD", "0.45"))
CLAP_MAX_GAP = float(os.getenv("JARVIS_CLAP_MAX_GAP", "0.75"))
CLAP_MIN_GAP = float(os.getenv("JARVIS_CLAP_MIN_GAP", "0.12"))

# ── Passive listening state (after JARVIS speaks) ─────────────────────────────
_passive_listen_active = False  # True during passive listening window
_passive_listen_timer = None    # Timer to end passive listening after 5 seconds
_passive_listen_lock = threading.Lock()
PASSIVE_LISTEN_TIMEOUT = 5.0   # Wait 5 seconds after response for user to speak
PASSIVE_FOLLOWUP_ENABLED = os.getenv("JARVIS_PASSIVE_FOLLOWUP", "false").lower() in {
    "1", "true", "yes", "on"
}

_WAKE_ONLY_RE = re.compile(
    r"^(?:(?:hey|hi|hello|ok|okay)\s+)?(?:jarvis|jarvish|aria|arya)[.!?,\s]*$",
    re.IGNORECASE,
)


def _is_wake_only(text: str) -> bool:
    return bool(_WAKE_ONLY_RE.fullmatch((text or "").strip()))

# SSE clients for push events (wake word, voice ID)
_sse_clients: list = []
_sse_lock = threading.Lock()

def _init_wake_listener():
    """Start wake word listener on server startup."""
    global _wake_system, _wake_active
    if not WAKE_READY:
        print("[Wake] Wake word detector not available")
        return
    try:
        with _wake_lock:
            _wake_system = EfficientWakeWordSystem(wake_phrase="hey jarvis")
            _wake_system.start(wake_callback=_on_wake_word)
            _wake_active = True
        print("[Wake] Auto-started on server startup")
    except Exception as e:
        print(f"[Wake] Failed to auto-start: {e}")

def _init_clap_listener():
    """Start optional double-clap listener on server startup."""
    global _clap_system, _clap_active
    if not CLAP_TRIGGER_ENABLED:
        return
    if not CLAP_READY:
        print("[Clap] Double-clap trigger not available")
        return
    try:
        with _clap_lock:
            _clap_system = DoubleClapTrigger(
                threshold=CLAP_THRESHOLD,
                max_gap=CLAP_MAX_GAP,
                min_gap=CLAP_MIN_GAP,
            )
            _clap_system.start(_on_clap_trigger)
            _clap_active = True
        print("[Clap] Double-clap trigger enabled")
    except Exception as e:
        print(f"[Clap] Failed to start: {e}")

def _push_event(event: str, data: dict):
    """Push a server-sent event to all connected clients."""
    msg = f"event: {event}\ndata: {json.dumps(data)}\n\n"
    with _sse_lock:
        dead = []
        for client in _sse_clients[:]:  # ← Snapshot list to prevent iteration issues
            try:
                client.wfile.write(msg.encode())
                client.wfile.flush()
            except Exception:
                dead.append(client)
        for c in dead:
            if c in _sse_clients:  # ← Guard removal against race condition
                _sse_clients.remove(c)

def _on_wake_word():
    """Called when wake word detected — pause wake listener, listen for command, resume."""
    global _wake_active
    print("[JARVIS] Wake word detected!")
    _push_event("wake", {"state": "listening", "trigger": "wake_word"})

    # Pause wake listener so mic is free for STT
    with _wake_lock:
        if _wake_system:
            _wake_system.stop()

    time.sleep(0.3)  # let mic release
    try:
        import winsound
        winsound.MessageBeep(winsound.MB_OK)
    except Exception:
        pass
    threading.Thread(target=_auto_listen_respond, daemon=True).start()


def _on_clap_trigger():
    """Called when a double clap is detected; reuse the wake command flow."""
    global _clap_system
    print("[JARVIS] Double clap detected!")
    _push_event("wake", {"state": "listening", "trigger": "double_clap"})
    with _clap_lock:
        if _clap_system:
            _clap_system.stop()
            _clap_system = None
    try:
        import winsound
        winsound.MessageBeep(winsound.MB_OK)
    except Exception:
        pass
    threading.Thread(target=_auto_listen_respond, kwargs={"restart_clap": True}, daemon=True).start()


def _auto_listen_respond(restart_clap: bool = False):
    """Listen for command → AI → TTS → push reply → restart wake listener."""
    global _wake_system, _wake_active, _clap_system, _clap_active
    try:
        if not STT_READY:
            print("[STT] STT not ready")
            return
        print("[STT] Listening for command...")
        transcript = stt_listen(timeout=8, phrase_limit=7)
        # If STT captured the wake phrase again, do not send it to the brain.
        # Give the user one clean command window instead.
        if _is_wake_only(transcript):
            print("[STT] Wake phrase repeated; waiting for command...")
            _push_event("wake", {"state": "listening"})
            transcript = stt_listen(timeout=8, phrase_limit=7)
        logger.info("Wake transcript %s", redacted_text(transcript, CONFIG.log_transcripts))
        if not transcript:
            _push_event("stt", {"text": "", "error": "No speech detected"})
            _push_event("wake_done", {"reason": "no_speech"})
            print("[STT] No speech detected")
            return
        _push_event("stt", {"text": transcript})
        
        logger.info("Wake AI input %s", redacted_text(transcript, CONFIG.log_transcripts))
        reply = _clean_ai_text(ai_ask(transcript))
        logger.info("Wake reply %s", redacted_text(reply, CONFIG.log_transcripts))
        _push_event("reply", {"text": reply})
        
        if TTS_READY and reply:
            _speak_tracked(reply)
    except Exception as e:
        _push_event("wake_done", {"reason": "error"})
        print(f"[ERROR] _auto_listen_respond failed: {e}")
        import traceback
        traceback.print_exc()
    finally:
        # Always restart wake listener after responding
        with _wake_lock:
            if _wake_active and WAKE_READY:
                # CRITICAL: Stop old listener FIRST to prevent zombie threads
                if _wake_system:
                    try:
                        _wake_system.stop()
                    except Exception:
                        pass
                
                time.sleep(0.5)  # Ensure complete thread cleanup
                try:
                    _wake_system = EfficientWakeWordSystem(wake_phrase="hey jarvis")
                    _wake_system.start(wake_callback=_on_wake_word)
                except Exception as e:
                    print(f"[Wake] Failed to restart: {e}")
                    _wake_system = None
                    _wake_active = False
        if restart_clap:
            with _clap_lock:
                if _clap_active and CLAP_READY and _clap_system is None:
                    try:
                        _clap_system = DoubleClapTrigger(
                            threshold=CLAP_THRESHOLD,
                            max_gap=CLAP_MAX_GAP,
                            min_gap=CLAP_MIN_GAP,
                        )
                        _clap_system.start(_on_clap_trigger)
                    except Exception as e:
                        print(f"[Clap] Failed to restart: {e}")
                        _clap_system = None
                        _clap_active = False


# ═══════════════════════════════════════════════════════════════════════════════
# HTTP Handler
# ═══════════════════════════════════════════════════════════════════════════════

class JarvisHandler(SimpleHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def __init__(self, *args, **kwargs):
        super().__init__(*args, directory=UI_DIR, **kwargs)

    def setup(self):
        super().setup()
        self.connection.settimeout(CONFIG.socket_timeout)

    def handle_one_request(self):
        started = time.monotonic()
        self._response_status = 500
        self.request_id = uuid.uuid4().hex[:16]
        METRICS.request_started()
        try:
            super().handle_one_request()
        finally:
            path = urlparse(getattr(self, "path", "/unknown")).path
            METRICS.request_finished(path, self._response_status, time.monotonic() - started)

    def send_response(self, code, message=None):
        self._response_status = code
        super().send_response(code, message)

    def log_message(self, fmt, *args):
        logger.info("http client=%s request_id=%s %s", self.client_address[0], self.request_id, fmt % args)

    def _origin_allowed(self) -> bool:
        origin = (self.headers.get("Origin") or "").rstrip("/")
        return not origin or origin in CONFIG.allowed_origins

    def _authenticated(self, *, allow_query: bool = False) -> bool:
        if not CONFIG.api_token:
            return HOST in {"localhost", "127.0.0.1", "::1"}
        authorization = self.headers.get("Authorization", "")
        supplied = authorization[7:].strip() if authorization.lower().startswith("bearer ") else ""
        supplied = supplied or self.headers.get("X-Jarvis-Token", "").strip()
        if allow_query and not supplied:
            from urllib.parse import parse_qs
            supplied = parse_qs(urlparse(self.path).query).get("token", [""])[0]
        return bool(supplied) and hmac.compare_digest(supplied, CONFIG.api_token)

    def _require_api_access(self, *, allow_query: bool = False) -> bool:
        if not self._origin_allowed():
            self._json({"error": "origin not allowed", "request_id": self.request_id}, 403)
            return False
        if not self._authenticated(allow_query=allow_query):
            self._json({"error": "authentication required", "request_id": self.request_id}, 401)
            return False
        return True

    def _devices_public_payload_allowed(self, payload: dict) -> bool:
        action = str(payload.get("action") or "").lower()
        if action == "claim_pairing_code":
            return bool(payload.get("code"))
        if action == "heartbeat":
            return bool(payload.get("device_id") and payload.get("device_token"))
        return False

    def do_OPTIONS(self):
        if not self._origin_allowed():
            self._json({"error": "origin not allowed", "request_id": self.request_id}, 403)
            return
        self.send_response(204)
        self._cors()
        self._security_headers()
        self.send_header("Content-Length", "0")
        self.end_headers()

        super().do_GET()

    def do_POST(self):
        path = urlparse(self.path).path
        if not path.startswith("/api/"):
            self._json({"error": "not found", "request_id": self.request_id}, 404)
            return
        if path == "/api/devices":
            if not self._origin_allowed():
                self._json({"error": "origin not allowed", "request_id": self.request_id}, 403)
                return
            try:
                payload = self._read_json()
            except ValueError as exc:
                self._json({"error": str(exc), "request_id": self.request_id}, 400)
                return
            except TimeoutError:
                self._json({"error": "request body timed out", "request_id": self.request_id}, 408)
                return
            if not self._devices_public_payload_allowed(payload) and not self._authenticated():
                self._json({"error": "authentication required", "request_id": self.request_id}, 401)
                return
        else:
            if not self._require_api_access():
                return
            try:
                payload = self._read_json()
            except ValueError as exc:
                self._json({"error": str(exc), "request_id": self.request_id}, 400)
                return
            except TimeoutError:
                self._json({"error": "request body timed out", "request_id": self.request_id}, 408)
                return

        confirmed, token = CONFIRMATIONS.check(path, payload)
        if not confirmed:
            self._json({
                "error": "confirmation required",
                "needs_confirm": True,
                "confirmation_token": token,
                "request_id": self.request_id,
            }, 409)
            return

        try:
            self._dispatch_post(path, payload)
        except Exception as exc:
            self._internal_error(exc)

    def _dispatch_post(self, path, payload):

        if path == "/api/chat":
            self._handle_chat(payload)

        elif path == "/api/listen":
            self._handle_listen(payload)

        elif path == "/api/voice_id":
            self._handle_voice_id(payload)

        elif path == "/api/enroll":
            self._handle_enroll(payload)

        elif path == "/api/devices":
            self._handle_devices(payload)

        elif path == "/api/emergency":
            self._handle_emergency(payload)

        elif path == "/api/status":
            self._handle_status()
        elif path == "/api/system":
            self._handle_system(payload)

        elif path == "/api/wake":
            self._handle_wake(payload)

        elif path == "/api/clap":
            self._handle_clap(payload)

        elif path == "/api/tts_stop":
            stop_speaking()
            self._json({"ok": True})

        elif path == "/api/tts_status":
            self._json({"speaking": is_tts_speaking()})

        elif path == "/api/calendar":
            self._handle_calendar(payload)

        elif path == "/api/maps":
            self._handle_maps(payload)

        elif path == "/api/smarthome":
            self._handle_smarthome(payload)

        elif path == "/api/desktop":
            self._handle_desktop(payload)

        elif path == "/api/screen_control":
            self._handle_screen_control(payload)

        elif path == "/api/screen_describe":
            self._handle_screen_describe(payload)

        elif path == "/api/vision":
            self._handle_vision(payload)

        elif path == "/api/callsms":
            self._handle_callsms(payload)

        elif path == "/api/web":
            self._handle_web(payload)

        elif path == "/api/memory":
            self._handle_memory(payload)

        elif path == "/api/stt_lang":
            lang = (payload.get("lang") or "en").lower()
            if lang in ("en", "ta"):
                os.environ["JARVIS_STT_LANG"] = lang
            self._json({"lang": os.getenv("JARVIS_STT_LANG", "en")})

        elif path == "/api/game":
            self._handle_game(payload)

        elif path == "/api/booking":
            self._handle_booking(payload)

        elif path == "/api/music":
            self._handle_music(payload)

        else:
            self._json({"error": "not found"}, 404)

    # ── Handlers ──────────────────────────────────────────────────────────────

    def _handle_chat(self, payload):
        message = (payload.get("message") or "").strip()
        if not message:
            self._json({"error": "empty message"}, 400)
            return
        # Log raw input (task example shows leak here if ai_ask returns raw JSON)
        logger.info("Chat input %s", redacted_text(message, CONFIG.log_transcripts))

        emergency_words = ("emergency", "lockdown", "protocol")
        if any(word in message.lower() for word in emergency_words):
            reply = (
                "Emergency Protocol must be activated through the phone app's "
                "Emergency panel with biometric verification, or via the "
                "/api/emergency endpoint with proper authentication. "
                "I cannot activate it through chat."
            )
            if TTS_READY:
                _speak_tracked(reply)
            self._json({"reply": reply})
            return

        # Intercept wake word commands — LLM just says it's done, doesn't act
        _m = message.lower()
        if any(kw in _m for kw in ("wake word", "wakeword", "wake board", "wakeboard", "hey jarvis", "aria", "start listening", "stop listening")):
            if any(w in _m for w in ("turn off", "disable", "deactivate", "stop")):
                reply = self._toggle_wake("stop")
            else:
                reply = self._toggle_wake("start")
            logger.info("Chat reply %s", redacted_text(reply, CONFIG.log_transcripts))
            if TTS_READY:
                _speak_tracked(reply)
            self._json({"reply": reply, "wake_active": _wake_active})
            return

        reply = _clean_ai_text(ai_ask(message))
        # Safe log - _clean_ai_text strips tool JSON/tags
        logger.info("Chat reply %s", redacted_text(reply, CONFIG.log_transcripts))
        if TTS_READY and reply:
            _speak_tracked(reply)   # non-blocking — queued to TTS worker thread
        self._json({"reply": reply})

    def _toggle_wake(self, action: str) -> str:
        global _wake_system, _wake_active
        if action == "stop":
            with _wake_lock:
                if _wake_system:
                    _wake_system.stop()
                    _wake_system = None
                _wake_active = False
            _push_event("wake_state", {"active": False})
            return "Wake word disabled."
        if not WAKE_READY:
            return "Wake word detection unavailable — check that SpeechRecognition is installed."
        try:
            with _wake_lock:
                if not _wake_active:
                    _wake_system = EfficientWakeWordSystem(wake_phrase="hey jarvis")
                    _wake_system.start(wake_callback=_on_wake_word)
                    _wake_active = True
            _push_event("wake_state", {"active": True})
            return "Wake listener is now active. Say 'Hey Jarvis' or 'Aria' to trigger me."
        except Exception as e:
            with _wake_lock:
                if _wake_system:
                    try:
                        _wake_system.stop()
                    except Exception:
                        pass
                _wake_system = None
                _wake_active = False
            _push_event("wake_state", {"active": False, "error": str(e)})
            logger.exception("Wake listener failed to start")
            return "Wake listener failed to start. Check the server log for details."

    def _handle_listen(self, payload):
        """Record mic → STT → AI → TTS → return all."""
        if not STT_READY:
            self._json({"error": "STT not available"}, 503)
            return
        transcript = stt_listen()
        if not transcript:
            self._json({"transcript": "", "reply": "", "error": "No speech detected"})
            return
        # Log raw input (task example shows leak here if ai_ask returns raw JSON)
        logger.info("STT transcript %s", redacted_text(transcript, CONFIG.log_transcripts))

        # Intercept wake word commands same as chat
        _m = transcript.lower()
        if any(kw in _m for kw in ("wake word", "wakeword", "wake board", "wakeboard", "hey jarvis", "aria", "start listening", "stop listening")):
            if any(w in _m for w in ("turn off", "disable", "deactivate", "stop")):
                reply = self._toggle_wake("stop")
            else:
                reply = self._toggle_wake("start")
        else:
            reply = _clean_ai_text(ai_ask(transcript))
        # Safe log - _clean_ai_text strips tool JSON/tags
        logger.info("STT reply %s", redacted_text(reply, CONFIG.log_transcripts))
        if TTS_READY:
            _speak_tracked(reply)
        self._json({"transcript": transcript, "reply": reply, "wake_active": _wake_active})

    def _handle_voice_id(self, payload):
        """Identify speaker from mic."""
        if not VOICE_ID_READY:
            self._json({"name": "Guest", "confidence": 0, "error": "Voice ID not available"})
            return
        duration = float(payload.get("duration", 3.0))
        name, confidence = identify_from_mic(duration=duration)
        self._json({"name": name, "confidence": round(confidence, 2)})

    def _handle_enroll(self, payload):
        """Enroll a new voice profile (gated by owner voice signature or confirmation code 01001011)."""
        if not VOICE_ID_READY:
            self._json({"ok": False, "error": "Voice ID not available"})
            return
        name = (payload.get("name") or "").strip()
        if not name:
            self._json({"ok": False, "error": "Name required"}, 400)
            return
        code = payload.get("code") or payload.get("confirmation_code") or payload.get("pin")
        duration = float(payload.get("duration", 4.0))
        res = enroll_from_mic(name, duration=duration, confirmation_code=code)
        if isinstance(res, tuple):
            ok, message = res
        else:
            ok, message = bool(res), "Enrolled" if res else "Failed"
        profiles = get_profiles()
        status_code = 200 if ok else 403
        self._json({"ok": ok, "message": message, "profiles": profiles}, status_code=status_code)

    def _handle_devices(self, payload):
        """Pair, list, revoke, and heartbeat trusted JARVIS devices."""
        from device_registry import (
            claim_pairing_code,
            create_pairing_code,
            heartbeat,
            list_devices,
            register_device,
            revoke_device,
            status_summary,
        )

        action = str(payload.get("action") or "list").lower()
        try:
            if action == "list":
                self._json({"ok": True, "devices": list_devices()})
                return

            if action in {"create_pairing_code", "pairing_code"}:
                result = create_pairing_code(
                    name=payload.get("name", ""),
                    device_type=payload.get("device_type", "unknown"),
                    capabilities=payload.get("capabilities"),
                    ttl_seconds=int(payload.get("ttl_seconds", 300) or 300),
                )
                self._json({"ok": True, **result})
                return

            if action == "claim_pairing_code":
                result = claim_pairing_code(
                    code=payload.get("code", ""),
                    name=payload.get("name", ""),
                    platform_name=payload.get("platform", ""),
                    address=payload.get("address", ""),
                    capabilities=payload.get("capabilities"),
                    metadata=payload.get("metadata") if isinstance(payload.get("metadata"), dict) else None,
                )
                self._json({"ok": True, **result})
                return

            if action == "register":
                result = register_device(
                    name=payload.get("name", ""),
                    device_type=payload.get("device_type", "unknown"),
                    platform_name=payload.get("platform", ""),
                    address=payload.get("address", ""),
                    capabilities=payload.get("capabilities"),
                    metadata=payload.get("metadata") if isinstance(payload.get("metadata"), dict) else None,
                )
                self._json({"ok": True, **result})
                return

            if action == "revoke":
                ok = revoke_device(payload.get("device_id", ""))
                self._json({"ok": ok}, 200 if ok else 404)
                return

            if action == "heartbeat":
                device = heartbeat(
                    device_id=payload.get("device_id", ""),
                    device_token=payload.get("device_token", ""),
                    status=payload.get("status", "online"),
                    metadata=payload.get("metadata") if isinstance(payload.get("metadata"), dict) else None,
                )
                from emergency_protocol import device_instruction
                self._json({"ok": True, "device": device, "emergency": device_instruction(device)})
                return

            if action == "status":
                self._json({"ok": True, **status_summary()})
                return

            self._json({"ok": False, "error": "unknown device action"}, 400)
        except ValueError as exc:
            self._json({"ok": False, "error": str(exc)}, 400)
        except PermissionError as exc:
            self._json({"ok": False, "error": str(exc)}, 403)

    def _handle_emergency(self, payload):
        """Activate, deactivate, escalate, or inspect Emergency Protocol 01001011."""
        from emergency_protocol import activate, deactivate, status

        action = str(payload.get("action") or "status").lower()
        try:
            if action == "status":
                self._json({"ok": True, "emergency": status()})
                return

            if action == "activate":
                state = activate(
                    code=payload.get("code", ""),
                    level=int(payload.get("level", 1) or 1),
                    actions=payload.get("actions"),
                    triggered_by=payload.get("triggered_by", self.client_address[0]),
                    reason=payload.get("reason", ""),
                    timeout_seconds=int(payload.get("timeout_seconds", 0) or 0),
                )
                _push_event("emergency", {
                    "active": True,
                    "level": state.get("level"),
                    "activation_id": state.get("activation_id"),
                    "reason": state.get("reason", ""),
                })
                # TTS announcement for emergency activation
                level = state.get("level", 1)
                if TTS_READY:
                    _speak_tracked(
                        f"Emergency Protocol activated. Level {level}. "
                        f"All paired devices will enforce lockdown actions."
                    )
                self._json({"ok": True, "emergency": state})
                return

            if action == "biometric_activate":
                self._handle_biometric_activate(payload)
                return

            if action == "escalate":
                try:
                    from emergency_protocol import escalate
                except ImportError:
                    self._json({"ok": False, "error": "escalate not available"}, 501)
                    return
                state = escalate(
                    code=payload.get("code", ""),
                    level=int(payload.get("level", 2) or 2),
                    actions=payload.get("actions"),
                    actor=payload.get("actor", self.client_address[0]),
                    reason=payload.get("reason", ""),
                )
                _push_event("emergency", {
                    "active": True,
                    "level": state.get("level"),
                    "activation_id": state.get("activation_id"),
                    "escalated": True,
                })
                if TTS_READY:
                    _speak_tracked(
                        f"Emergency Protocol escalated to level {state.get('level')}."
                    )
                self._json({"ok": True, "emergency": state})
                return

            if action == "deactivate":
                actor = payload.get("actor", self.client_address[0])
                state = deactivate(
                    recovery_code=payload.get("recovery_code", ""),
                    actor=actor,
                    force=bool(payload.get("force") and self._authenticated()),
                )
                _push_event("emergency", {
                    "active": False,
                    "deactivated_by": actor,
                    "deactivated_at": state.get("deactivated_at"),
                })
                if TTS_READY:
                    _speak_tracked("Emergency Protocol deactivated. All clear.")
                self._json({"ok": True, "emergency": state})
                return

            if action == "verify_recovery":
                from emergency_protocol import verify_recovery
                code = payload.get("recovery_code", "")
                valid = verify_recovery(code)
                self._json({"ok": True, "valid": valid})
                return

            self._json({"ok": False, "error": "unknown emergency action"}, 400)
        except ValueError as exc:
            self._json({"ok": False, "error": str(exc)}, 400)
        except PermissionError as exc:
            self._json({"ok": False, "error": str(exc)}, 403)
    def _handle_biometric_activate(self, payload):
        """Activate emergency protocol with biometric verification.

        Requires the emergency code AND at least one biometric proof:
        - face_image_b64: base64-encoded face image (JPEG/PNG)
        - voice_sample_b64: base64-encoded voice sample (WAV)

        The server verifies the biometric data against enrolled profiles
        before proceeding with activation.
        """
        import tempfile

        from emergency_protocol import activate

        face_b64 = payload.get("face_image_b64", "")
        voice_b64 = payload.get("voice_sample_b64", "")

        if not face_b64 and not voice_b64:
            self._json({
                "ok": False,
                "error": "biometric_activate requires face_image_b64 or voice_sample_b64",
            }, 400)
            return

        verified_by = None
        verified_name = None
        verified_confidence = 0.0

        # Try face verification first
        if face_b64:
            try:
                from face_auth import verify_face
                raw = base64.b64decode(face_b64)
                suffix = ".jpg"
                if raw[:4] == b"\x89PNG":
                    suffix = ".png"
                fd, tmp_path = tempfile.mkstemp(suffix=suffix, prefix="jarvis_face_")
                try:
                    os.write(fd, raw)
                    os.close(fd)
                    name, confidence = verify_face(tmp_path, tolerance=0.6)
                    if name and confidence > 0.0:
                        verified_by = "face"
                        verified_name = name
                        verified_confidence = confidence
                        logger.info("Biometric face verified: %s (%.1f%%)", name, confidence * 100)
                finally:
                    try:
                        os.unlink(tmp_path)
                    except OSError:
                        pass
            except ImportError:
                logger.warning("face_auth module not available for biometric verification")
            except Exception as exc:
                logger.error("Face verification error: %s", exc)

        # Try voice verification if face didn't verify
        if not verified_by and voice_b64:
            try:
                from voice_auth import verify_voice
                raw = base64.b64decode(voice_b64)
                fd, tmp_path = tempfile.mkstemp(suffix=".wav", prefix="jarvis_voice_")
                try:
                    os.write(fd, raw)
                    os.close(fd)
                    name, confidence = verify_voice(tmp_path, min_confidence=0.85)
                    if name and confidence >= 0.85:
                        verified_by = "voice"
                        verified_name = name
                        verified_confidence = confidence
                        logger.info("Biometric voice verified: %s (%.1f%%)", name, confidence * 100)
                finally:
                    try:
                        os.unlink(tmp_path)
                    except OSError:
                        pass
            except ImportError:
                logger.warning("voice_auth module not available for biometric verification")
            except Exception as exc:
                logger.error("Voice verification error: %s", exc)

        if not verified_by:
            self._json({
                "ok": False,
                "error": "Biometric verification failed. Identity could not be confirmed.",
            }, 403)
            return

        # Biometric passed — proceed with activation
        try:
            triggered_by = f"{verified_name} ({verified_by} verified)"
            state = activate(
                code=payload.get("code", ""),
                level=int(payload.get("level", 1) or 1),
                actions=payload.get("actions"),
                triggered_by=triggered_by,
                reason=payload.get("reason", ""),
                timeout_seconds=int(payload.get("timeout_seconds", 0) or 0),
            )
            _push_event("emergency", {
                "active": True,
                "level": state.get("level"),
                "activation_id": state.get("activation_id"),
                "reason": state.get("reason", ""),
                "biometric_verified": True,
                "verified_by": verified_by,
                "verified_identity": verified_name,
            })
            level = state.get("level", 1)
            if TTS_READY:
                _speak_tracked(
                    f"Identity confirmed via {verified_by} verification. "
                    f"Emergency Protocol activated. Level {level}."
                )
            self._json({
                "ok": True,
                "emergency": state,
                "biometric": {
                    "verified": True,
                    "method": verified_by,
                    "identity": verified_name,
                    "confidence": round(verified_confidence, 3),
                },
            })
        except (ValueError, PermissionError, RuntimeError) as exc:
            status_code = 403 if isinstance(exc, PermissionError) else 400
            self._json({"ok": False, "error": str(exc)}, status_code)

    def _handle_status(self):
        try:
            from device_registry import status_summary
            device_summary = status_summary()
        except Exception:
            device_summary = {"device_count": 0, "online_count": 0}
        try:
            from emergency_protocol import status as emergency_status
            emergency = emergency_status()
        except Exception:
            emergency = {"active": False, "level": 0}
        status = {
            "ai_ready":      AI_READY,
            "tts_ready":     TTS_READY,
            "stt_ready":     STT_READY,
            "voice_id_ready": VOICE_ID_READY,
            "system_ready":  SYSTEM_READY,
            "speaking":      is_tts_speaking(),
            "wake_active":   _wake_active,
            "clap_ready":    CLAP_READY,
            "clap_active":   _clap_active,
            "paired_device_count": device_summary["device_count"],
            "online_device_count": device_summary["online_count"],
            "emergency_active": bool(emergency.get("active")),
            "emergency_level": int(emergency.get("level") or 0),
            "voice_profiles": get_profiles() if VOICE_ID_READY else [],
        }
        if AI_READY:
            status.update(ai_status())
        self._json(status)

    def _handle_smarthome(self, payload):
        try:
            from smart_home import control, set_scene, list_devices, get_status, add_device, remove_device
            action = (payload.get("action") or "control").lower()
            if action == "scene":
                result = set_scene(payload.get("scene", ""))
            elif action == "list":
                result = list_devices()
            elif action == "status":
                self._json(get_status()); return
            elif action == "add_device":
                result = add_device(
                    payload.get("name", ""),
                    payload.get("ip", ""),
                    payload.get("device_type", "tasmota"),
                    payload.get("tuya_id", ""),
                    payload.get("tuya_key", ""),
                )
                # also store hass_entity if provided
                if payload.get("hass_entity"):
                    from smart_home import _load_devices, _save_devices
                    devs = _load_devices()
                    key = payload["name"].lower()
                    if key in devs:
                        devs[key]["hass_entity"] = payload["hass_entity"]
                        _save_devices(devs)
            elif action == "remove_device":
                result = remove_device(payload.get("name", ""))
            else:
                result = control(payload.get("command", ""))
            if TTS_READY and result:
                _speak_tracked(result)
            self._json({"result": result})
        except Exception as e:
            self._internal_error(e)

    def _handle_desktop(self, payload):
        try:
            from desktop_control import handle, list_windows, find_recent_files
            action = (payload.get("action") or "command").lower()
            command = payload.get("command", "")

            # Screen-touching commands require voice gate
            _screen_actions = {"click", "screen_control", "screen"}
            _screen_keywords = ("click", "type ", "scroll", "press ", "what's on",
                                "describe screen", "read screen", "what do you see")
            needs_auth = (
                action in _screen_actions
                or any(kw in command.lower() for kw in _screen_keywords)
            )

            if needs_auth:
                try:
                    from screen_auth import verify_for_control, session_info
                    voice_verified = payload.get("voice_verified", False)
                    if not voice_verified:
                        ok, speaker, conf = verify_for_control()
                        if not ok:
                            self._json({
                                "error": "voice_auth_required",
                                "message": (
                                    f"Screen control requires voice verification "
                                    f"(got speaker='{speaker}', confidence={conf:.2f}). "
                                    f"Say your command out loud to authenticate."
                                ),
                                "auth_session": session_info(),
                            }, 403)
                            return
                except ImportError:
                    pass  # screen_auth not available, allow anyway

            if action == "windows":   result = list_windows()
            elif action == "recent":  result = find_recent_files(payload.get("ext", ""))
            else:                     result = handle(command)
            self._json({"result": result})
        except Exception as e:
            self._internal_error(e)

    def _handle_screen_control(self, payload):
        """
        Dedicated screen control endpoint.
        POST /api/screen_control
        Body: {
            "command": "click the OK button",         # natural language OR
            "action": "click",                         # explicit action
            "target": "OK button",                     # element description
            "text": "hello world",                     # for type action
            "key": "enter",                            # for press_key
            "direction": "down", "amount": 3,         # for scroll
            "x": 450, "y": 320,                        # direct coords (bypasses vision)
            "voice_audio_b64": "<base64 pcm>",         # pre-recorded voice for auth
            "pin": "1234"                               # PIN fallback
        }
        """
        try:
            from screen_auth import verify_for_control, verify_from_audio, verify_pin, session_info
            import numpy as np

            # ── Auth ──────────────────────────────────────────────────────────
            ok = False
            speaker = "Unknown"
            conf = 0.0

            pin = (payload.get("pin") or "").strip()
            if pin:
                ok, speaker, conf = verify_pin(pin)

            if not ok:
                audio_b64 = payload.get("voice_audio_b64", "")
                if audio_b64:
                    import base64
                    raw = base64.b64decode(audio_b64)
                    audio_data = np.frombuffer(raw, dtype=np.int16).astype(np.float32) / 32768.0
                    ok, speaker, conf = verify_from_audio(audio_data)

            if not ok:
                ok, speaker, conf = verify_for_control()

            if not ok:
                self._json({
                    "error": "voice_auth_failed",
                    "message": f"Voice not recognized (speaker='{speaker}', confidence={conf:.2f}). Enroll via Voice ID.",
                    "auth_session": session_info(),
                }, 403)
                return

            # ── Execute ───────────────────────────────────────────────────────
            from screen_vision import plan_action_from_command, screenshot_base64
            from screen_controller import execute_plan, click, type_text, press_key, scroll

            command = (payload.get("command") or "").strip()
            action  = (payload.get("action") or "").lower()

            # Build plan from explicit params or natural language command
            if action and action != "command":
                plan = {
                    "action":    action,
                    "target":    payload.get("target"),
                    "text":      payload.get("text"),
                    "key":       payload.get("key"),
                    "direction": payload.get("direction", "down"),
                    "amount":    int(payload.get("amount") or 3),
                    "coords":    (int(payload["x"]), int(payload["y"])) if "x" in payload and "y" in payload else None,
                    "explanation": f"Explicit action: {action}",
                }
            elif command:
                plan = plan_action_from_command(command)
            else:
                self._json({"error": "No command or action provided"}, 400)
                return

            result = execute_plan(plan)

            # Take after-screenshot so caller can see what changed
            after_b64 = screenshot_base64()

            logger.info("screen_control: speaker=%s action=%s result=%s",
                        speaker, plan.get("action"), result[:80])

            self._json({
                "ok": True,
                "result": result,
                "action_taken": plan,
                "speaker": speaker,
                "confidence": round(conf, 3),
                "screenshot_after": after_b64,
                "auth_session": session_info(),
            })

        except Exception as e:
            self._internal_error(e)

    def _handle_screen_describe(self, payload):
        """
        GET a description + screenshot of the current screen.
        POST /api/screen_describe
        Body: { "include_screenshot": true, "region": [x, y, w, h] }
        """
        try:
            from screen_vision import describe_screen, screenshot_base64, read_screen_text
            include_shot = payload.get("include_screenshot", True)
            action = (payload.get("action") or "describe").lower()

            if action == "read" or action == "ocr":
                result = read_screen_text()
            else:
                result = describe_screen()

            resp = {"description": result}
            if include_shot:
                resp["screenshot_b64"] = screenshot_base64()

            self._json(resp)
        except Exception as e:
            self._internal_error(e)

    def _handle_vision(self, payload):
        try:
            from vision_module import (
                handle, capture_and_describe, read_screen_and_describe,
                scan_qr_from_screen, scan_qr_from_camera,
                analyze_image_bytes, _scan_qr_bytes, read_image_text,
            )
            action     = (payload.get("action") or "command").lower()
            image_b64  = payload.get("image_b64") or payload.get("imageData") or ""
            prompt     = payload.get("prompt", "")
            use_cloud  = action == "analyze" or (payload.get("mode") or "").lower() == "cloud"

            if image_b64:
                if "," in image_b64:
                    image_b64 = image_b64.split(",", 1)[1]
                image_bytes = base64.b64decode(image_b64)

                if action == "qr" or "qr" in prompt.lower():
                    # Always local — never needs cloud
                    qr = _scan_qr_bytes(image_bytes)
                    result = f"QR code: {qr}" if qr else "No QR code found in image."
                elif use_cloud:
                    result = analyze_image_bytes(image_bytes,
                                                 prompt or "Describe this image clearly and briefly.",
                                                 use_cloud=True)
                else:
                    # Free: OCR only
                    result = analyze_image_bytes(image_bytes, use_cloud=False)
            elif action == "camera":
                result = capture_and_describe(use_cloud=use_cloud)
            elif action == "screen":
                result = read_screen_and_describe(use_cloud=use_cloud)
            elif action == "qr":
                result = scan_qr_from_screen()
            else:
                result = handle(payload.get("command", "what do you see"))

            if TTS_READY and result:
                _speak_tracked(result)
            self._json({"result": result})
        except Exception as e:
            self._internal_error(e)

    def _handle_callsms(self, payload):
        try:
            from call_sms import handle, announce_call
            from web_automation import get_pending, clear_pending
            action = (payload.get("action") or "command").lower()
            if action == "confirm":
                pending = get_pending()
                if pending:
                    result = pending.confirm()
                    clear_pending()
                else:
                    result = "Nothing pending confirmation."
            elif action == "cancel":
                clear_pending()
                result = "Cancelled."
            elif action == "announce":
                result = announce_call(payload.get("caller","Unknown"))
            else:
                result = handle(payload.get("command",""))
            if TTS_READY and result:
                _speak_tracked(result)
            pending = get_pending()
            self._json({"result": result,
                        "needs_confirm": pending is not None,
                        "confirm_prompt": pending.prompt if pending else ""})
        except Exception as e:
            self._internal_error(e)

    def _handle_web(self, payload):
        try:
            from web_automation import handle, get_pending, resolve
            action = (payload.get("action") or "command").lower()
            if action == "confirm":
                pending = get_pending()
                if pending:
                    result = pending.confirm()
                    from web_automation import clear_pending
                    clear_pending()
                else:
                    result = "Nothing pending confirmation."
            elif action == "cancel":
                from web_automation import clear_pending
                clear_pending()
                result = "Cancelled."
            else:
                result = handle(payload.get("command",""))
            if TTS_READY and result:
                _speak_tracked(result)
            pending = get_pending()
            self._json({"result": result, "needs_confirm": pending is not None,
                        "confirm_prompt": pending.prompt if pending else ""})
        except Exception as e:
            self._internal_error(e)

    def _handle_calendar(self, payload):
        try:
            from calendar_integration import (get_events_today, get_events_week,
                                               get_next_event, add_event,
                                               find_free_slots, is_connected)
            action = (payload.get("action") or "today").lower()
            if action == "today":    result = get_events_today()
            elif action == "week":   result = get_events_week()
            elif action == "next":   result = get_next_event()
            elif action == "free":   result = find_free_slots(int(payload.get("duration", 60)))
            elif action == "add":
                result = add_event(payload.get("summary","Meeting"),
                                   payload.get("when","tomorrow 10am"),
                                   int(payload.get("duration", 60)))
            else: result = get_events_today()
            if TTS_READY and payload.get("speak"):
                _speak_tracked(result)
            self._json({"result": result, "connected": is_connected()})
        except Exception as e:
            self._internal_error(e)

    def _handle_maps(self, payload):
        try:
            from maps_assistant import maps_assistant
            query = payload.get("query", "")
            if not query:
                self._json({"error": "No query"}); return
            result = maps_assistant.handle_location_query(query)
            if TTS_READY:
                _speak_tracked(result)
            self._json({"result": result})
        except Exception as e:
            self._internal_error(e)

    def _handle_memory(self, payload):
        try:
            from user_memory import (get_profile, set_profile, set_preference,
                                      get_preference, save_place, get_all_places,
                                      remember_contact, get_contact, get_summary,
                                      get_active_alarms, _load)
            action = (payload.get("action") or "get").lower()
            if action == "get":
                self._json({
                    "profile":     get_profile(),
                    "preferences": _load().get("preferences", {}),
                    "places":      get_all_places(),
                    "alarms":      get_active_alarms(),
                    "summary":     get_summary(),
                })
            elif action == "set_profile":
                set_profile(payload.get("name",""), payload.get("city",""),
                            payload.get("language","en"))
                self._json({"ok": True})
            elif action == "save_place":
                save_place(payload.get("label",""), payload.get("name",""),
                           float(payload.get("lat",0)), float(payload.get("lon",0)))
                self._json({"ok": True})
            elif action == "set_pref":
                set_preference(payload.get("key",""), payload.get("value",""))
                self._json({"ok": True})
            else:
                self._json({"error": "Unknown action"})
        except Exception as e:
            self._internal_error(e)

    def _handle_system(self, payload):
        """Return system stats."""
        query = (payload.get("query") or "all").lower()
        if query == "battery":
            self._json({"result": get_battery()})
        elif query == "wifi":
            self._json({"result": get_wifi_info()})
        elif query == "cpu":
            self._json({"result": get_cpu_usage()})
        elif query == "ram":
            self._json({"result": get_ram_usage()})
        else:
            self._json({"result": get_system_info()})

    def _handle_game(self, payload):
        try:
            from offline_entertainment import offline_entertainment as ent
            action = (payload.get("action") or "riddle").lower()
            if action == "riddle":      result = ent.get_random_riddle()
            elif action == "joke":      result = ent.get_random_joke()
            elif action == "quote":     result = ent.get_motivational_quote()
            elif action == "number":    result = ent.start_number_guessing_game()
            elif action == "math":      result = ent.start_math_quiz()
            elif action == "guess":
                guess = int(payload.get("guess", 0))
                result = ent.process_number_guess(guess)
            elif action == "answer":
                ans = payload.get("answer", "")
                result = ent.check_riddle_answer(ans)
            else:
                result = ent.get_random_riddle()
            if TTS_READY:
                _speak_tracked(result)
            self._json({"result": result})
        except Exception as e:
            self._internal_error(e)

    def _handle_booking(self, payload):
        try:
            from ticket_booking_hybrid import booking_adapter
            action = (payload.get("action") or "list").lower()
            city   = payload.get("city", "Chennai")

            if action == "list":
                movies = booking_adapter.search_movies(payload.get("query", ""), city)
                source = booking_adapter.source()
                response = {"movies": movies, "source": source}
                if not movies:
                    response["error"] = (
                        "Live booking data is unavailable right now."
                        if source != "demo" else
                        "Demo booking is disabled."
                    )
                self._json(response)

            elif action == "theaters":
                theaters = booking_adapter.get_theaters(payload.get("movie_id", ""), city)
                source = booking_adapter.source()
                response = {"theaters": theaters, "source": source}
                if not theaters:
                    response["error"] = (
                        "Live theater data is unavailable right now."
                        if source != "demo" else
                        "Demo booking is disabled."
                    )
                self._json(response)

            elif action == "showtimes":
                shows = booking_adapter.get_showtimes(
                    payload.get("movie_id", ""),
                    payload.get("venue_id", ""), city)
                source = booking_adapter.source()
                response = {"showtimes": shows, "source": source}
                if not shows:
                    response["error"] = (
                        "Live showtime data is unavailable right now."
                        if source != "demo" else
                        "Demo booking is disabled."
                    )
                self._json(response)

            elif action == "confirm":
                # Voice summary + return needs_confirm so UI shows banner
                seats   = int(payload.get("seats", 1))
                summary = booking_adapter.confirm_summary(
                    payload.get("movie", ""), payload.get("theater", ""),
                    payload.get("showtime", ""), seats)
                if TTS_READY:
                    _speak_tracked(summary)
                self._json({"summary": summary, "needs_confirm": True,
                            "confirm_prompt": summary, "source": booking_adapter.source()})

            elif action == "checkout":
                url = booking_adapter.checkout_url(
                    payload.get("movie_id", ""), payload.get("venue_id", ""),
                    payload.get("show_id", ""), int(payload.get("seats", 1)))
                source = booking_adapter.source()
                if not url:
                    self._json({
                        "error": "Live checkout is unavailable right now.",
                        "source": source,
                    })
                    return
                # Return URL to UI — browser open happens client-side so it
                # works on both desktop and mobile (window.open respects mobile browser)
                seats = int(payload.get("seats", 1))
                movie = payload.get("movie", "")
                showtime = payload.get("showtime", "")
                theater  = payload.get("theater", "")
                msg = (f"Opening BookMyShow for {movie} — {showtime} at {theater}. "
                       f"{seats} seat{'s' if seats > 1 else ''}. Complete payment on the site.")
                if TTS_READY:
                    _speak_tracked(msg)
                self._json({"url": url, "result": msg, "open_url": True, "source": source})

        except Exception as e:
            self._internal_error(e)

    def _handle_music(self, payload):
        try:
            import webbrowser
            query = (payload.get("query") or "").strip()
            if not query:
                self._json({"error": "No query provided"})
                return
            url = f"https://music.youtube.com/search?q={query.replace(' ', '+')}"
            webbrowser.open(url)
            result = f"Opening YouTube Music for '{query}'."
            if TTS_READY:
                _speak_tracked(result)
            self._json({"result": result, "url": url})
        except Exception as e:
            self._internal_error(e)

    def _handle_wake(self, payload):
        """Start or stop wake word listener."""
        global _wake_system, _wake_active
        action = (payload.get("action") or "start").lower()

        if action == "stop":
            with _wake_lock:
                if _wake_system:
                    _wake_system.stop()
                    _wake_system = None
                _wake_active = False
            self._json({"ok": True, "wake_active": False})
            return

        if not WAKE_READY:
            self._json({"ok": False, "wake_active": False, "error": "Wake word not available"})
            return

        try:
            with _wake_lock:
                if not _wake_active:
                    _wake_system = EfficientWakeWordSystem(wake_phrase="hey jarvis")
                    _wake_system.start(wake_callback=_on_wake_word)
                    _wake_active = True

            self._json({"ok": True, "wake_active": True, "message": "Wake listener is now active."})
        except Exception as e:
            with _wake_lock:
                if _wake_system:
                    try:
                        _wake_system.stop()
                    except Exception:
                        pass
                _wake_system = None
                _wake_active = False
            logger.exception("Wake listener API operation failed")
            self._json({"ok": False, "wake_active": False, "error": "wake listener operation failed"}, 500)

    def _handle_clap(self, payload):
        """Start or stop double-clap listener."""
        global _clap_system, _clap_active
        action = (payload.get("action") or "start").lower()

        if action == "stop":
            with _clap_lock:
                if _clap_system:
                    _clap_system.stop()
                    _clap_system = None
                _clap_active = False
            _push_event("clap_state", {"active": False})
            self._json({"ok": True, "clap_active": False})
            return

        if not CLAP_READY:
            self._json({"ok": False, "clap_active": False, "error": "Double-clap trigger not available"})
            return

        try:
            with _clap_lock:
                if not _clap_active or _clap_system is None or not _clap_system.is_listening:
                    _clap_system = DoubleClapTrigger(
                        threshold=CLAP_THRESHOLD,
                        max_gap=CLAP_MAX_GAP,
                        min_gap=CLAP_MIN_GAP,
                    )
                    _clap_system.start(_on_clap_trigger)
                    _clap_active = True
            _push_event("clap_state", {"active": True})
            self._json({"ok": True, "clap_active": True, "message": "Double-clap listener is now active."})
        except Exception:
            with _clap_lock:
                if _clap_system:
                    try:
                        _clap_system.stop()
                    except Exception:
                        pass
                _clap_system = None
                _clap_active = False
            _push_event("clap_state", {"active": False, "error": "start_failed"})
            logger.exception("Clap listener API operation failed")
            self._json({"ok": False, "clap_active": False, "error": "clap listener operation failed"}, 500)

    # ── Helpers ───────────────────────────────────────────────────────────────

    def _read_json(self):
        raw_length = self.headers.get("Content-Length")
        if raw_length is None:
            raise ValueError("Content-Length header is required")
        try:
            length = int(raw_length)
        except ValueError as exc:
            raise ValueError("invalid Content-Length header") from exc
        if length < 0 or length > CONFIG.max_body_bytes:
            self.close_connection = True
            raise ValueError(f"request body exceeds {CONFIG.max_body_bytes} bytes")
        content_type = self.headers.get("Content-Type", "").split(";", 1)[0].strip().lower()
        if length and content_type != "application/json":
            raise ValueError("Content-Type must be application/json")
        try:
            body = self.rfile.read(length)
        except OSError as exc:
            raise TimeoutError from exc
        try:
            payload = json.loads(body.decode("utf-8") if body else "{}")
        except (UnicodeDecodeError, json.JSONDecodeError) as exc:
            raise ValueError("malformed JSON body") from exc
        if not isinstance(payload, dict):
            raise ValueError("JSON body must be an object")
        validate_payload(payload, CONFIG.max_text_chars)
        return payload

    def _internal_error(self, exc):
        error_id = uuid.uuid4().hex[:12]
        logger.exception("request failed error_id=%s request_id=%s", error_id, self.request_id, exc_info=exc)
        self._json({
            "error": "internal server error",
            "error_id": error_id,
            "request_id": self.request_id,
        }, 500)

    def _security_headers(self):
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("X-Frame-Options", "DENY")
        self.send_header("Referrer-Policy", "no-referrer")
        self.send_header("Permissions-Policy", "camera=(self), microphone=(self), geolocation=(self)")
        self.send_header("Content-Security-Policy", "default-src 'self'; img-src 'self' data: blob:; media-src 'self' blob:; connect-src 'self' http://localhost:* http://127.0.0.1:*; script-src 'self' 'unsafe-inline'; style-src 'self' 'unsafe-inline'")

    def _cors(self):
        origin = (self.headers.get("Origin") or "").rstrip("/")
        if origin and origin in CONFIG.allowed_origins:
            self.send_header("Access-Control-Allow-Origin", origin)
            self.send_header("Vary", "Origin")
        self.send_header("Access-Control-Allow-Methods", "GET, POST, OPTIONS")
        self.send_header("Access-Control-Allow-Headers", "Content-Type, Authorization, X-Jarvis-Token")
        self.send_header("Access-Control-Max-Age", "600")

    def _json(self, data: dict, code: int = 200):
        body = json.dumps(data, ensure_ascii=False).encode("utf-8")
        self.send_response(code)
        self._cors()
        self._security_headers()
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", len(body))
        self.send_header("X-Request-ID", getattr(self, "request_id", "unknown"))
        self.end_headers()
        try:
            self.wfile.write(body)
        except (BrokenPipeError, ConnectionResetError):
            pass

    def _text(self, data: str, content_type: str, code: int = 200):
        body = data.encode("utf-8")
        self.send_response(code)
        self._cors()
        self._security_headers()
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", len(body))
        self.send_header("X-Request-ID", getattr(self, "request_id", "unknown"))
        self.end_headers()
        try:
            self.wfile.write(body)
        except (BrokenPipeError, ConnectionResetError):
            pass


def _shutdown_components():
    """Stop background components without leaking hardware or DB handles."""
    global _wake_system, _wake_active, _clap_system, _clap_active, _passive_listen_timer
    _shutdown_event.set()
    with _passive_listen_lock:
        if _passive_listen_timer:
            _passive_listen_timer.cancel()
            _passive_listen_timer = None
    with _wake_lock:
        if _wake_system:
            try:
                _wake_system.stop()
            except Exception:
                logger.exception("Failed to stop wake listener")
            _wake_system = None
        _wake_active = False
    with _clap_lock:
        if _clap_system:
            try:
                _clap_system.stop()
            except Exception:
                logger.exception("Failed to stop clap listener")
            _clap_system = None
        _clap_active = False
    try:
        stop_speaking()
    except Exception:
        logger.exception("Failed to stop TTS")
    with _sse_lock:
        for client in _sse_clients[:]:
            try:
                client.close_connection = True
                client.connection.shutdown(2)
            except Exception:
                pass
        _sse_clients.clear()
    try:
        import jarvis_rate_guard
        if jarvis_rate_guard._CONN is not None:
            jarvis_rate_guard._CONN.close()
            jarvis_rate_guard._CONN = None
    except Exception:
        logger.exception("Failed to close quota database")


def run_server():
    server = BoundedThreadingHTTPServer(
        (HOST, PORT), JarvisHandler, max_workers=CONFIG.max_workers, metrics=METRICS
    )

    def request_shutdown(signum=None, frame=None):
        logger.info("Shutdown requested signal=%s", signum)
        _shutdown_event.set()
        threading.Thread(target=server.shutdown, daemon=True, name="jarvis-shutdown").start()

    for sig_name in ("SIGINT", "SIGTERM"):
        sig = getattr(signal, sig_name, None)
        if sig is not None:
            signal.signal(sig, request_shutdown)

    logger.info("Neural Grid running at http://%s:%s workers=%s", HOST, PORT, CONFIG.max_workers)
    logger.info(
        "Components AI=%s TTS=%s STT=%s VoiceID=%s System=%s Wake=%s Clap=%s authentication=%s",
        AI_READY, TTS_READY, STT_READY, VOICE_ID_READY, SYSTEM_READY, WAKE_READY, CLAP_READY,
        "enabled" if CONFIG.api_token else "disabled",
    )
    _init_wake_listener()
    _init_clap_listener()
    try:
        server.serve_forever(poll_interval=0.5)
    except KeyboardInterrupt:
        request_shutdown(signal.SIGINT, None)
    finally:
        _shutdown_components()
        server.server_close()
        logger.info("JARVIS shutdown complete")


if __name__ == "__main__":
    run_server()
