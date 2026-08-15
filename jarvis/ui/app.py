"""
JARVIS Flask Web UI — secure, async-capable, rate-limited.
"""

import json
import logging
import os
import platform
import secrets
import stat
from functools import wraps
from pathlib import Path
from typing import Optional

import bcrypt

from flask import Flask, jsonify, redirect, render_template, request, session, url_for
from flask_limiter import Limiter
from flask_limiter.util import get_remote_address

logger = logging.getLogger(__name__)

_UI_DIR = str(Path(__file__).resolve().parent / "static")
_USERS_FILE = str(Path(__file__).resolve().parent.parent.parent / "data" / "users.json")

app = Flask(__name__, static_folder=_UI_DIR, static_url_path="", template_folder=_UI_DIR)

# CORS not needed — localhost only

_SECRET_FILE = str(Path(__file__).resolve().parent.parent.parent / "data" / ".flask_secret")


def _load_or_create_secret() -> str:
    """Use env var if set, else persist a generated key to data/.flask_secret."""
    env_key = os.environ.get("FLASK_SECRET_KEY")
    if env_key:
        return env_key
    secret_path = Path(_SECRET_FILE)
    if secret_path.exists():
        try:
            return secret_path.read_text(encoding="utf-8").strip()
        except OSError:
            pass
    new_key = secrets.token_hex(32)
    try:
        secret_path.parent.mkdir(parents=True, exist_ok=True)
        secret_path.write_text(new_key, encoding="utf-8")
        if platform.system() != "Windows":
            import stat as _stat
            os.chmod(_SECRET_FILE, _stat.S_IRUSR | _stat.S_IWUSR)
        logger.info("Generated and persisted new FLASK_SECRET_KEY to %s", _SECRET_FILE)
    except OSError as e:
        logger.warning("Could not persist secret key: %s — sessions will reset on restart", e)
    return new_key


app.secret_key = _load_or_create_secret()

# ── Secure cookie settings ────────────────────────────────────────────────────
app.config["SESSION_COOKIE_HTTPONLY"] = True
app.config["SESSION_COOKIE_SAMESITE"] = "Strict"
# Secure cookies: only enable when JARVIS_HTTPS=true (i.e. behind a TLS reverse-proxy)
app.config["SESSION_COOKIE_SECURE"] = os.environ.get("JARVIS_HTTPS", "false").lower() == "true"

# ── Rate limiting ─────────────────────────────────────────────────────────────
_RATE_LIMIT_DB = str(Path(__file__).resolve().parent.parent.parent / "data" / "rate_limit.db")

try:
    limiter = Limiter(
        key_func=get_remote_address,
        app=app,
        default_limits=["200 per day", "60 per hour"],
        storage_uri=f"sqlite:///{_RATE_LIMIT_DB}",
    )
except Exception:
    limiter = Limiter(
        key_func=get_remote_address,
        app=app,
        default_limits=["200 per day", "60 per hour"],
        storage_uri="memory://",
    )

# ── Thread-safe lazy brain init ──────────────────────────────────────────────
_brain = None
_brain_lock = __import__("threading").Lock()


def _get_brain():
    global _brain
    if _brain is None:
        with _brain_lock:
            if _brain is None:
                from jarvis.core.brain import JarvisBrain
                _brain = JarvisBrain()
    return _brain


# ── User store helpers ────────────────────────────────────────────────────────

def _load_users() -> dict:
    if os.path.exists(_USERS_FILE):
        try:
            with open(_USERS_FILE, "r", encoding="utf-8") as f:
                return json.load(f)
        except (json.JSONDecodeError, OSError) as e:
            logger.warning("Could not load users file: %s", e)
    return {}


def _save_users(users: dict) -> None:
    try:
        os.makedirs(os.path.dirname(_USERS_FILE), exist_ok=True)
        with open(_USERS_FILE, "w", encoding="utf-8") as f:
            json.dump(users, f, indent=2)
        if platform.system() != "Windows":
            os.chmod(_USERS_FILE, stat.S_IRUSR | stat.S_IWUSR)
    except OSError as e:
        logger.error("Could not save users file: %s", e)


def _hash_password(password: str) -> str:
    return bcrypt.hashpw(password.encode("utf-8"), bcrypt.gensalt()).decode("utf-8")


def _verify_password(password: str, stored: str) -> bool:
    try:
        return bcrypt.checkpw(password.encode("utf-8"), stored.encode("utf-8"))
    except Exception:
        return False


def _validate_input(data: Optional[dict], *required_fields: str) -> Optional[str]:
    """Return error string if validation fails, else None."""
    if not data:
        return "No data provided"
    for field in required_fields:
        val = data.get(field, "")
        if not val or not str(val).strip():
            return f"Missing field: {field}"
    return None


def _csrf_token() -> str:
    token = session.get("_csrf_token")
    if not token:
        token = secrets.token_urlsafe(32)
        session["_csrf_token"] = token
    return token


def _csrf_valid() -> bool:
    expected = session.get("_csrf_token", "")
    supplied = (
        request.headers.get("X-CSRF-Token", "")
        or request.form.get("_csrf_token", "")
        or ((request.get_json(silent=True) or {}).get("_csrf_token", "") if request.is_json else "")
    )
    return bool(expected and supplied and secrets.compare_digest(str(expected), str(supplied)))


def _is_local_bind() -> bool:
    host = os.environ.get("FLASK_HOST", "127.0.0.1")
    return host in ("127.0.0.1", "localhost", "::1")


@app.before_request
def _require_csrf_for_writes():
    if request.method not in {"POST", "PUT", "PATCH", "DELETE"}:
        return None
    if not _csrf_valid():
        return jsonify({"success": False, "message": "Invalid CSRF token"}), 400
    return None


# ── Routes ────────────────────────────────────────────────────────────────────

@app.route("/")
def index():
    if "user" not in session:
        # Auto-login from localhost — no password needed on your own machine
        if request.remote_addr in ("127.0.0.1", "::1", "localhost"):
            session["user"] = "pranesh"
        else:
            return redirect(url_for("login"))
    return render_template("index.html", csrf_token=_csrf_token())


@app.route("/login")
def login():
    return render_template("login.html", csrf_token=_csrf_token())


@app.route("/csrf")
def csrf():
    return jsonify({"csrf_token": _csrf_token()})


@app.route("/auth", methods=["POST"])
@limiter.limit("10 per minute")
def authenticate():
    data = request.get_json(silent=True)
    action = (data or {}).get("action", "")

    if action == "login":
        err = _validate_input(data, "email", "password")
        if err:
            return jsonify({"success": False, "message": err}), 400

        email = data["email"].strip().lower()
        users = _load_users()
        user = users.get(email)
        if not user or not _verify_password(data["password"], user["password"]):
            return jsonify({"success": False, "message": "Invalid credentials"}), 401

        session["user"] = email
        return jsonify({"success": True, "redirect": "/"})

    if action == "register":
        err = _validate_input(data, "name", "email", "password")
        if err:
            return jsonify({"success": False, "message": err}), 400

        email = data["email"].strip().lower()
        password = data["password"]
        if len(password) < 8:
            return jsonify({"success": False, "message": "Password must be at least 8 characters"}), 400

        users = _load_users()
        if email in users:
            return jsonify({"success": False, "message": "Email already registered"}), 409

        users[email] = {"name": data["name"].strip(), "password": _hash_password(password)}
        _save_users(users)
        session["user"] = email
        return jsonify({"success": True, "message": f"Welcome {data['name'].strip()}", "redirect": "/"})

    return jsonify({"success": False, "message": "Invalid action"}), 400


@app.route("/send_message", methods=["POST"])
@limiter.limit("30 per minute")
def send_message():
    if "user" not in session:
        return jsonify({"success": False, "message": "Authentication required"}), 401

    data = request.get_json(silent=True)
    message = ((data or {}).get("message") or "").strip()

    if not message:
        return jsonify({"success": False, "message": "Empty message"}), 400
    if len(message) > 1000:
        return jsonify({"success": False, "message": "Message too long (max 1000 chars)"}), 400

    brain = _get_brain()
    intent = brain.analyze_intent(message)
    response = brain.generate_response(intent, message, session_id=session.get("user"))
    return jsonify({"success": True, "response": response, "intent": intent})


@app.route("/logout")
def logout():
    user = session.pop("user", None)
    if user:
        try:
            from jarvis.core.ai_brain import clear_session_memory
            clear_session_memory(user)
        except Exception:
            pass
    return redirect(url_for("login"))


@app.route("/status")
def status():
    if "user" not in session:
        return jsonify({"status": "ok", "authenticated": False}), 200
    from jarvis.core.ai_brain import get_status
    data = get_status()
    data["version"] = "3.1.0"
    data["authenticated"] = True
    return jsonify(data)


@app.route("/health")
def health():
    return jsonify({"status": "ok", "service": "jarvis"}), 200


# ── Voice auth routes ─────────────────────────────────────────────────────────

@app.route("/voice_login", methods=["POST"])
@limiter.limit("10 per minute")
def voice_login():
    from jarvis.services.voice_id import verify, list_profiles

    audio_file = request.files.get("audio")

    # Block server-side mic capture when not bound to localhost
    if not audio_file:
        host = os.environ.get("FLASK_HOST", "127.0.0.1")
        if host not in ("127.0.0.1", "localhost", "::1"):
            return jsonify({"success": False, "message": "Server-side mic capture is only available on localhost."}), 403

    if not list_profiles():
        return jsonify({"success": False, "message": "No voice profiles enrolled yet."}), 400

    if audio_file:
        filename = audio_file.filename or ""
        if not filename.lower().endswith(".pcm"):
            return jsonify({"success": False, "message": "Only raw PCM audio (.pcm) accepted."}), 400
        import numpy as np
        raw = audio_file.read()
        if len(raw) > 10 * 1024 * 1024:  # 10 MB max
            return jsonify({"success": False, "message": "Audio file too large."}), 400
        audio_np = np.frombuffer(raw, dtype=np.float32)
        name, confidence = verify(audio_np, 16000)
    else:
        # Server-side mic capture (voice mode)
        from jarvis.services.voice_id import verify_from_mic
        name, confidence = verify_from_mic(duration=3.0)

    if name != "unknown" and confidence >= 0.5:
        session["user"] = name
        session["voice_verified"] = True
        logger.info("Voice login: '%s' (conf=%.2f)", name, confidence)
        return jsonify({"success": True, "user": name, "confidence": confidence, "redirect": "/"})

    return jsonify({"success": False, "message": "Voice not recognized.", "confidence": confidence}), 401


@app.route("/voice_enroll", methods=["POST"])
@limiter.limit("5 per hour")
def voice_enroll():
    """
    Enroll a new voice profile.
    Expects JSON {"name": "<username>", "samples": N} — triggers server-side mic recording.
    Only allowed if already authenticated or no profiles exist yet (first-run).
    """
    from jarvis.services.voice_id import enroll, list_profiles

    if not _is_local_bind() or os.environ.get("JARVIS_ALLOW_SERVER_MIC_ENROLL", "false").lower() != "true":
        return jsonify({
            "success": False,
            "message": "Server-side voice enrollment is disabled for web deployment."
        }), 403

    existing = list_profiles()
    if existing and "user" not in session:
        return jsonify({"success": False, "message": "Must be logged in to enroll a new profile."}), 401

    data = request.get_json(silent=True) or {}
    name = (data.get("name") or "").strip()
    if not name:
        return jsonify({"success": False, "message": "Name required."}), 400
    if len(name) > 32 or not name.replace("_", "").replace("-", "").isalnum():
        return jsonify({"success": False, "message": "Name must be alphanumeric (max 32 chars)."}), 400

    try:
        samples = min(max(int(data.get("samples", 5)), 3), 10)
    except (TypeError, ValueError):
        return jsonify({"success": False, "message": "Invalid sample count."}), 400
    success = enroll(name, samples=samples)
    if success:
        return jsonify({"success": True, "message": f"Voice profile '{name}' enrolled."})
    return jsonify({"success": False, "message": "Enrollment failed — not enough clear samples."}), 500


@app.route("/voice_profiles", methods=["GET"])
def voice_profiles():
    if "user" not in session:
        return jsonify({"success": False, "message": "Not authenticated."}), 401
    from jarvis.services.voice_id import list_profiles
    return jsonify({"profiles": list_profiles()})


@app.route("/voice_profiles/<name>", methods=["DELETE"])
def delete_voice_profile(name: str):
    if "user" not in session:
        return jsonify({"success": False, "message": "Not authenticated."}), 401
    from jarvis.services.voice_id import delete_profile
    if delete_profile(name):
        return jsonify({"success": True})
    return jsonify({"success": False, "message": "Profile not found."}), 404


# ── Document Intelligence routes ───────────────────────────────────

@app.route("/document_upload", methods=["POST"])
@limiter.limit("10 per minute")
def document_upload():
    """Upload and process documents."""
    if "user" not in session:
        return jsonify({"success": False, "message": "Authentication required"}), 401
    
    try:
        from jarvis.services.document_intelligence import get_document_intelligence
        doc_intel = get_document_intelligence()
    except ImportError:
        return jsonify({"success": False, "message": "Document intelligence not available"}), 500
    
    if "document" not in request.files:
        return jsonify({"success": False, "message": "No document file provided"}), 400
    
    file = request.files["document"]
    if not file.filename:
        return jsonify({"success": False, "message": "No file selected"}), 400
    
    # Validate file size (10MB max)
    file.seek(0, 2)
    size = file.tell()
    file.seek(0)
    if size > 10 * 1024 * 1024:
        return jsonify({"success": False, "message": "File too large (max 10MB)"}), 400
    
    import tempfile
    import os
    
    # Save to temporary file
    with tempfile.NamedTemporaryFile(delete=False, suffix=Path(file.filename).suffix) as temp_file:
        file.save(temp_file.name)
        temp_path = temp_file.name
    
    try:
        query = request.form.get("query", "").strip()
        result = doc_intel.process_document(temp_path, query or None)
        
        return jsonify({
            "success": True,
            "result": result,
            "filename": file.filename
        })
    
    finally:
        # Clean up temp file
        try:
            os.unlink(temp_path)
        except OSError:
            pass


@app.route("/document_analyze", methods=["POST"])
@limiter.limit("10 per minute")
def document_analyze():
    """Analyze document structure and metadata."""
    if "user" not in session:
        return jsonify({"success": False, "message": "Authentication required"}), 401

    data = request.get_json(silent=True)
    file_path = (data or {}).get("file_path", "").strip()

    if not file_path:
        return jsonify({"success": False, "message": "File path required"}), 400

    if os.environ.get("JARVIS_ALLOW_SERVER_FILE_ANALYZE", "false").lower() != "true":
        return jsonify({"success": False, "message": "Server-side file path analysis is disabled."}), 403

    # Prevent path traversal — only allow files under the configured safe directory
    from pathlib import Path as _Path
    try:
        resolved = _Path(file_path).resolve()
    except Exception:
        return jsonify({"success": False, "message": "Invalid file path"}), 400
    safe_root = _Path(os.environ.get("JARVIS_DOCUMENT_ROOT", _Path(__file__).resolve().parent.parent.parent / "data" / "documents")).resolve()
    try:
        resolved.relative_to(safe_root)
    except ValueError:
        return jsonify({"success": False, "message": "File path is outside the configured document root"}), 403
    if not resolved.is_file():
        return jsonify({"success": False, "message": "File not found"}), 404

    try:
        from jarvis.services.document_intelligence import get_document_intelligence
        doc_intel = get_document_intelligence()
        result = doc_intel.analyze_document_structure(str(resolved))
        return jsonify({"success": True, "analysis": result})
    except ImportError:
        return jsonify({"success": False, "message": "Document intelligence not available"}), 500
    except Exception as e:
        return jsonify({"success": False, "message": str(e)}), 500


@app.route("/document_formats", methods=["GET"])
def document_formats():
    """Get supported document formats."""
    try:
        from jarvis.services.document_intelligence import get_document_intelligence
        doc_intel = get_document_intelligence()
        return jsonify({
            "success": True,
            "formats": doc_intel.list_supported_formats()
        })
    except ImportError:
        return jsonify({"success": False, "message": "Document intelligence not available"}), 500
