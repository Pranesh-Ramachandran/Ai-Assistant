"""
JARVIS Twilio Integration — Phone Calls & SMS

Requires in jarvis.env / .env:
  TWILIO_ACCOUNT_SID=ACxxxxxxxxxxxxxxxxxxxxxxxxxxxxx
  TWILIO_AUTH_TOKEN=your_auth_token
  TWILIO_PHONE_NUMBER=+1xxxxxxxxxx   # your Twilio number

Public API:
  make_call(to_number, message)   → dict
  send_sms(to_number, message)    → dict
  handle(command)                 → str  (NLP router for JARVIS brain)
  get_status()                    → dict
"""

from __future__ import annotations

import os
import re
import logging
from typing import Optional

logger = logging.getLogger(__name__)

# ── Load Twilio credentials ───────────────────────────────────────────────────

def _load_env() -> None:
    """Load jarvis.env if python-dotenv is available."""
    try:
        from dotenv import load_dotenv
        env_path = os.path.join(os.path.dirname(__file__), "jarvis.env")
        if os.path.exists(env_path):
            load_dotenv(env_path, override=False)
    except ImportError:
        pass

_load_env()

ACCOUNT_SID    = os.environ.get("TWILIO_ACCOUNT_SID", "")
AUTH_TOKEN     = os.environ.get("TWILIO_AUTH_TOKEN", "")
FROM_NUMBER    = os.environ.get("TWILIO_PHONE_NUMBER", "")
TWIML_BASE_URL = os.environ.get("TWILIO_TWIML_URL", "")  # Optional: for call TwiML


def _is_configured() -> bool:
    return bool(ACCOUNT_SID and AUTH_TOKEN and FROM_NUMBER)


def _get_client():
    """Return a Twilio REST client or raise ImportError/ValueError."""
    if not _is_configured():
        raise ValueError(
            "Twilio not configured. Add TWILIO_ACCOUNT_SID, TWILIO_AUTH_TOKEN, "
            "and TWILIO_PHONE_NUMBER to jarvis.env"
        )
    try:
        from twilio.rest import Client
        return Client(ACCOUNT_SID, AUTH_TOKEN)
    except ImportError:
        raise ImportError("Twilio SDK not installed. Run: pip install twilio")


# ── Core actions ──────────────────────────────────────────────────────────────

def make_call(to_number: str, message: str = "Hello, this is JARVIS calling.") -> dict:
    """
    Place a phone call to `to_number` and speak `message` via TTS.
    Returns {'success': bool, 'sid': str, 'message': str}
    """
    try:
        client = _get_client()
        # Build TwiML inline so no external URL is needed
        safe_msg = message.replace("&", "and").replace("<", "").replace(">", "")
        twiml = f'<Response><Say voice="alice">{safe_msg}</Say></Response>'
        call = client.calls.create(
            to=to_number,
            from_=FROM_NUMBER,
            twiml=twiml,
        )
        logger.info("Call placed: SID=%s to=%s", call.sid, to_number)
        return {"success": True, "sid": call.sid, "message": f"Calling {to_number}…"}
    except ValueError as e:
        return {"success": False, "message": str(e)}
    except ImportError as e:
        return {"success": False, "message": str(e)}
    except Exception as e:
        logger.error("make_call failed: %s", e)
        return {"success": False, "message": f"Call failed: {e}"}


def send_sms(to_number: str, message: str) -> dict:
    """
    Send an SMS to `to_number` with `message`.
    Returns {'success': bool, 'sid': str, 'message': str}
    """
    try:
        client = _get_client()
        msg = client.messages.create(
            to=to_number,
            from_=FROM_NUMBER,
            body=message,
        )
        logger.info("SMS sent: SID=%s to=%s", msg.sid, to_number)
        return {"success": True, "sid": msg.sid, "message": f"SMS sent to {to_number}."}
    except ValueError as e:
        return {"success": False, "message": str(e)}
    except ImportError as e:
        return {"success": False, "message": str(e)}
    except Exception as e:
        logger.error("send_sms failed: %s", e)
        return {"success": False, "message": f"SMS failed: {e}"}


def get_call_log(limit: int = 5) -> list[dict]:
    """Return recent calls from Twilio."""
    try:
        client = _get_client()
        calls = client.calls.list(limit=limit)
        return [
            {
                "to": c.to,
                "from": c.from_,
                "status": c.status,
                "duration": c.duration,
                "start_time": str(c.start_time),
            }
            for c in calls
        ]
    except Exception as e:
        return [{"error": str(e)}]


def get_status() -> dict:
    """Return Twilio configuration status (no secrets exposed)."""
    return {
        "configured": _is_configured(),
        "phone_number": FROM_NUMBER if FROM_NUMBER else "not set",
        "sdk_available": _twilio_sdk_available(),
    }


def _twilio_sdk_available() -> bool:
    try:
        import twilio  # noqa: F401
        return True
    except ImportError:
        return False


# ── Contact lookup helper ─────────────────────────────────────────────────────

def _lookup_number(name: str) -> Optional[str]:
    """Look up a phone number from user_memory contacts."""
    try:
        from user_memory import get_contact
        return get_contact(name)
    except Exception:
        return None


def _clean_number(raw: str) -> str:
    """Normalize a phone number string — keep digits and leading +."""
    digits = re.sub(r"[^\d+]", "", raw)
    return digits if digits else raw


# ── NLP Intent Router ─────────────────────────────────────────────────────────

def handle(command: str) -> str:
    """
    Route natural-language call/SMS commands from JARVIS brain.

    Supported patterns:
      "call [name/number]"
      "call [name/number] saying [message]"
      "text/sms/whatsapp [name/number] saying/: [message]"
      "twilio status"
      "call log"
    """
    cmd = command.lower().strip()

    # ── Status check ──────────────────────────────────────────────────────────
    if "twilio status" in cmd or "call status" in cmd:
        s = get_status()
        if s["configured"]:
            return f"Twilio is configured. Your number: {s['phone_number']}. SDK: {'ready' if s['sdk_available'] else 'not installed (pip install twilio)'}."
        return "Twilio is not configured. Add TWILIO_ACCOUNT_SID, TWILIO_AUTH_TOKEN, and TWILIO_PHONE_NUMBER to jarvis.env."

    # ── Call log ──────────────────────────────────────────────────────────────
    if re.search(r"(call log|recent calls|call history)", cmd):
        log = get_call_log(5)
        if not log or "error" in log[0]:
            return "Could not retrieve call log: " + log[0].get("error", "unknown error")
        lines = [f"{c['to']} — {c['status']} ({c['duration']}s)" for c in log]
        return "Recent calls:\n" + "\n".join(lines)

    # ── Make a call ───────────────────────────────────────────────────────────
    m = re.search(
        r"call\s+(.+?)(?:\s+(?:saying?|and say)\s+(.+))?$",
        cmd,
    )
    if m:
        target  = m.group(1).strip()
        message = (m.group(2) or "").strip()
        if not message:
            message = "Hello, this is JARVIS calling on your behalf."

        # Try contact lookup first
        number = _lookup_number(target)
        if not number:
            # Check if target looks like a phone number
            if re.search(r"\d{7,}", target):
                number = _clean_number(target)
            else:
                return (
                    f"I don't have a phone number for {target}. "
                    f"Say 'call +91XXXXXXXXXX' with the full number, or add {target} to your contacts."
                )

        result = make_call(number, message)
        return result["message"]

    # ── Send SMS ──────────────────────────────────────────────────────────────
    m = re.search(
        r"(?:text|sms|message|send sms)\s+(.+?)\s+(?:saying?|:)\s+(.+)",
        cmd,
    )
    if m:
        target  = m.group(1).strip()
        message = m.group(2).strip()
        number  = _lookup_number(target) or (_clean_number(target) if re.search(r"\d{7,}", target) else None)
        if not number:
            return f"No number found for {target}. Use 'text +91XXXXXXXXXX saying [message]'."
        result = send_sms(number, message)
        return result["message"]

    return (
        "Phone commands:\n"
        "• 'call [name or number]'\n"
        "• 'call [number] saying [message]'\n"
        "• 'text [name or number] saying [message]'\n"
        "• 'twilio status'\n"
        "• 'call log'"
    )
