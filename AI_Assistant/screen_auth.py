"""
JARVIS Screen Auth — voice-signature gate for screen control.

Uses the existing voice_id.py (MFCC+DTW biometric) to verify that the
person giving screen-control commands is the enrolled owner.

Session cache: once verified, actions are allowed for AUTH_SESSION_TTL
seconds without re-authenticating (configurable via JARVIS_SCREEN_AUTH_TTL).

Public API:
    verify_for_control(require_fresh=False)  → (bool, str, float)
        Returns (authorized, speaker_name, confidence)

    clear_session()          → None   (force re-auth on next command)
    session_remaining()      → float  (seconds left in session, or 0)
    is_session_active()      → bool
    verify_from_audio(audio_data, sample_rate) → (bool, str, float)
        For pre-recorded audio (e.g. the same clip that triggered the command)
"""
from __future__ import annotations

import logging
import os
import threading
import time
from typing import Tuple

logger = logging.getLogger(__name__)

# ── Config ────────────────────────────────────────────────────────────────────
AUTH_SESSION_TTL      = float(os.getenv("JARVIS_SCREEN_AUTH_TTL", "300"))   # 5 min
MIN_CONFIDENCE        = float(os.getenv("JARVIS_SCREEN_AUTH_MIN_CONF", "0.72"))
RECORD_DURATION       = float(os.getenv("JARVIS_SCREEN_AUTH_RECORD_S", "2.5"))
PIN_FALLBACK          = os.getenv("JARVIS_SCREEN_AUTH_PIN", "")   # empty = no PIN fallback

# ── Session state ─────────────────────────────────────────────────────────────
_session_lock      = threading.Lock()
_session_verified  = False
_session_speaker   = ""
_session_conf      = 0.0
_session_expires   = 0.0   # monotonic timestamp


def _renew_session(speaker: str, conf: float) -> None:
    global _session_verified, _session_speaker, _session_conf, _session_expires
    with _session_lock:
        _session_verified = True
        _session_speaker  = speaker
        _session_conf     = conf
        _session_expires  = time.monotonic() + AUTH_SESSION_TTL
    logger.info(
        "Screen auth session granted: speaker=%s conf=%.2f ttl=%.0fs",
        speaker, conf, AUTH_SESSION_TTL,
    )


def clear_session() -> None:
    """Force re-authentication on the next screen control command."""
    global _session_verified, _session_speaker, _session_conf, _session_expires
    with _session_lock:
        _session_verified = False
        _session_speaker  = ""
        _session_conf     = 0.0
        _session_expires  = 0.0
    logger.info("Screen auth session cleared.")


def is_session_active() -> bool:
    with _session_lock:
        return _session_verified and time.monotonic() < _session_expires


def session_remaining() -> float:
    with _session_lock:
        if not _session_verified:
            return 0.0
        remaining = _session_expires - time.monotonic()
        return max(0.0, remaining)


def session_info() -> dict:
    with _session_lock:
        return {
            "active":    _session_verified and time.monotonic() < _session_expires,
            "speaker":   _session_speaker,
            "confidence": round(_session_conf, 3),
            "remaining_seconds": round(max(0.0, _session_expires - time.monotonic()), 1),
        }


# ── Core verification ─────────────────────────────────────────────────────────

def verify_from_audio(audio_data, sample_rate: int = 16000) -> Tuple[bool, str, float]:
    """
    Verify identity from a pre-recorded numpy audio array.
    Returns (authorized, speaker_name, confidence).
    """
    try:
        from voice_id import identify  # type: ignore
        speaker, conf = identify(audio_data, sample_rate=sample_rate)
        logger.info("voice verify: speaker=%s conf=%.3f threshold=%.2f", speaker, conf, MIN_CONFIDENCE)

        if conf >= MIN_CONFIDENCE and speaker and speaker.lower() not in ("unknown", "guest", ""):
            _renew_session(speaker, conf)
            return True, speaker, conf
        return False, speaker or "Unknown", conf

    except ImportError:
        logger.error("voice_id module not available")
        return False, "Unknown", 0.0
    except Exception as e:
        logger.error("verify_from_audio error: %s", e)
        return False, "Error", 0.0


def verify_for_control(require_fresh: bool = False) -> Tuple[bool, str, float]:
    """
    Gate function for all screen-control actions.

    1. If a valid session is active (and require_fresh=False) → immediately authorize.
    2. Otherwise → record audio from microphone and run voice biometric.
    3. If voice fails and PIN_FALLBACK is set → cannot check PIN here (no UI),
       caller should handle PIN separately.

    Returns (authorized, speaker_name, confidence).
    """
    # Check cached session first
    if not require_fresh and is_session_active():
        with _session_lock:
            logger.debug("Screen auth: session reuse (%.0fs remaining)", session_remaining())
            return True, _session_speaker, _session_conf

    # Record a fresh voice sample
    try:
        import numpy as np  # type: ignore
        import sounddevice as sd  # type: ignore

        logger.info("Screen auth: recording %.1fs voice sample...", RECORD_DURATION)
        audio = sd.rec(
            int(RECORD_DURATION * 16000),
            samplerate=16000,
            channels=1,
            dtype="float32",
        )
        sd.wait()
        audio_data = audio.flatten()
        return verify_from_audio(audio_data, sample_rate=16000)

    except ImportError:
        # sounddevice not available — try via stt module's raw audio path
        logger.warning("sounddevice not available; trying stt fallback")
        return _verify_via_stt_module()
    except Exception as e:
        logger.error("verify_for_control recording error: %s", e)
        return False, "Error", 0.0


def _verify_via_stt_module() -> Tuple[bool, str, float]:
    """
    Fallback: use speech_recognition to capture audio, then run voice ID.
    """
    try:
        import speech_recognition as sr  # type: ignore
        import numpy as np

        recognizer = sr.Recognizer()
        with sr.Microphone(sample_rate=16000) as source:
            recognizer.adjust_for_ambient_noise(source, duration=0.3)
            audio = recognizer.listen(source, timeout=3, phrase_time_limit=int(RECORD_DURATION))

        raw = audio.get_raw_data(convert_rate=16000, convert_width=2)
        audio_data = np.frombuffer(raw, dtype=np.int16).astype(np.float32) / 32768.0
        return verify_from_audio(audio_data, sample_rate=16000)

    except Exception as e:
        logger.error("_verify_via_stt_module error: %s", e)
        return False, "Unknown", 0.0


def verify_pin(pin: str) -> Tuple[bool, str, float]:
    """
    PIN-based fallback authentication.
    Only available if JARVIS_SCREEN_AUTH_PIN env var is set.
    Returns (authorized, "PIN", 1.0) on success.
    """
    if not PIN_FALLBACK:
        return False, "PIN fallback not configured", 0.0
    if pin == PIN_FALLBACK:
        _renew_session("PIN_user", 1.0)
        logger.info("Screen auth: PIN verified")
        return True, "PIN_user", 1.0
    logger.warning("Screen auth: wrong PIN attempt")
    return False, "PIN mismatch", 0.0


# ── Decorator ─────────────────────────────────────────────────────────────────

def require_voice_auth(func):
    """
    Decorator: wraps any screen-control function with voice auth.
    Usage:
        @require_voice_auth
        def delete_file(path): ...
    """
    from functools import wraps

    @wraps(func)
    def wrapper(*args, **kwargs):
        ok, speaker, conf = verify_for_control()
        if not ok:
            return (
                f"Screen control denied — voice not recognized "
                f"(speaker='{speaker}', confidence={conf:.2f}). "
                f"Please enroll your voice via JARVIS > Settings > Voice ID."
            )
        return func(*args, **kwargs)
    return wrapper
