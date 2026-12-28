"""Unified Voice Pipeline Facade for ASTRA.

Routes STT, TTS, Wake Word, and Voice ID through a single module so
UIs (`jarvis_grid_server.py`, `jarvis_desktop.py`, `jarvis_web_app.py`)
do not couple directly to four separate audio subsystems, and feeds
verified transcripts cleanly into the AI Brain.

Note on Wake-Word Split:
- Desktop (`wake_word_detector.py`): Listens on the PC microphone via SoundDevice
  when the Python server runs standalone on Windows.
- Android (`FreeWakeWordManager.kt` / `WakeWordService.kt`): Runs on-device
  Vosk streaming KWS on the phone so wake detection works with zero server
  dependency, then forwards captured commands to `/api/voice/command`.
"""
from __future__ import annotations

from typing import Any, Callable, Dict, Optional, Tuple

from config_manager import get_logger

logger = get_logger("ASTRA.VoicePipeline")


class VoicePipeline:
    """Single entry-point orchestrating Voice ID -> STT -> Brain -> TTS."""

    def __init__(self) -> None:
        self._wake_system = None
        self._is_speaking = False

    # ── TTS ───────────────────────────────────────────────────────────────────
    def prewarm_tts(self) -> bool:
        try:
            from fast_tts import prewarm
            prewarm()
            return True
        except Exception as e:
            logger.warning("TTS prewarm skipped: %s", e)
            return False

    def speak(self, text: str) -> None:
        if not text:
            return
        self._is_speaking = True
        try:
            from fast_tts import speak
            speak(text)
        finally:
            self._is_speaking = False

    def stop_speaking(self) -> None:
        try:
            from fast_tts import stop_speaking
            stop_speaking()
        finally:
            self._is_speaking = False

    def is_speaking(self) -> bool:
        return self._is_speaking

    # ── Desktop Wake Word ─────────────────────────────────────────────────────
    def start_desktop_wake(self, callback: Callable[[], Any], phrase: str = "hey astra") -> bool:
        try:
            from wake_word_detector import EfficientWakeWordSystem
            self._wake_system = EfficientWakeWordSystem(wake_phrase=phrase)
            self._wake_system.start(wake_callback=callback)
            return True
        except Exception as e:
            logger.warning("Desktop wake word failed to start: %s", e)
            return False

    def stop_desktop_wake(self) -> None:
        if self._wake_system is not None:
            try:
                self._wake_system.stop()
            except Exception:
                pass

    def is_desktop_wake_active(self) -> bool:
        return bool(self._wake_system and self._wake_system.is_active())

    # ── Voice ID + STT ────────────────────────────────────────────────────────
    def verify_speaker(self, audio_float, sample_rate: int = 16000, min_confidence: float = 0.25) -> Tuple[bool, str, float]:
        try:
            import voice_id
            auth, speaker, conf = voice_id.verify_owner_voice(
                audio_float, sample_rate=sample_rate, min_confidence=min_confidence
            )
            is_owner = bool(auth and "Owner" in (speaker or ""))
            return is_owner, str(speaker or "Guest"), float(conf)
        except Exception as e:
            logger.warning("Voice ID error: %s", e)
            return False, "Guest", 0.0

    def transcribe_pcm(self, raw_bytes: bytes, sample_rate: int = 16000) -> str:
        import speech_recognition as sr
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
        return transcript.strip()

    # ── End-to-End Voice -> Brain ─────────────────────────────────────────────
    def process_audio_command(
        self,
        raw_bytes: bytes,
        sample_rate: int,
        brain: Any,
        *,
        require_owner_voice: bool = False,
        speak_reply: bool = False,
    ) -> Dict[str, Any]:
        """Normalize PCM, optionally gate by Voice ID, transcribe, and invoke Brain."""
        import numpy as np

        audio_float = np.frombuffer(raw_bytes, dtype=np.int16).astype(np.float32) / 32768.0
        peak = float(np.max(np.abs(audio_float))) if len(audio_float) > 0 else 0.0
        if 0.003 < peak < 0.45:
            gain = min(6.0, 0.75 / peak)
            audio_float = np.clip(audio_float * gain, -1.0, 1.0)
            raw_bytes = (audio_float * 32767.0).astype(np.int16).tobytes()

        is_owner, speaker, conf = True, "Owner", 1.0
        if require_owner_voice:
            is_owner, speaker, conf = self.verify_speaker(audio_float, sample_rate=sample_rate)
            if not is_owner:
                logger.warning("Voice gate rejected speaker=%s conf=%.2f", speaker, conf)
                return {
                    "success": True,
                    "transcript": "",
                    "reply": "Voice signature not recognized. Unlock your phone to continue.",
                    "rejected_voice": True,
                    "speaker": speaker,
                    "confidence": round(conf, 2),
                }

        transcript = self.transcribe_pcm(raw_bytes, sample_rate=sample_rate)
        if not transcript:
            return {"success": False, "transcript": "", "reply": ""}

        reply = "AI brain not available."
        intent = "unknown"
        if brain is not None:
            intent = brain.analyze_intent(transcript)
            reply = brain.generate_response(intent, transcript)

        if speak_reply and reply:
            self.speak(reply)

        return {
            "success": True,
            "transcript": transcript,
            "reply": reply,
            "intent": intent,
            "speaker": speaker,
            "confidence": round(conf, 2),
        }


VOICE_PIPELINE = VoicePipeline()
