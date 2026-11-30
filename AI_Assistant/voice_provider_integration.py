"""
JARVIS Voice Provider Integration Layer

Provides seamless integration between the modular voice provider architecture
and JARVIS execution components, ensuring full backward compatibility.
"""

import sys
import logging
from typing import Dict, Any, Optional

from voice_provider import (
    get_voice_provider,
    get_voice_config,
    get_voice_status,
    switch_voice_provider,
    STTProvider,
    LLMProvider,
    TTSProvider,
)

LOGGER = logging.getLogger("JARVIS.VoiceIntegration")


def get_voice_info() -> Dict[str, Any]:
    """Retrieve the current voice configuration and provider status."""
    return get_voice_status()


def is_voice_ready() -> bool:
    """Check if the active voice providers are ready and usable."""
    info = get_voice_info()
    stt_ok = info.get("stt", {}).get("available", False)
    tts_ok = info.get("tts", {}).get("available", False)
    return bool(stt_ok and tts_ok)


def print_voice_status() -> None:
    """Print a clean, formatted report of the voice subsystem."""
    info = get_voice_info()
    cfg = info.get("config", {})
    active = info.get("active", {})

    print("\n" + "=" * 60)
    print("  🎙️  JARVIS Voice System Status")
    print("=" * 60)
    print(f"  STT Provider : {active.get('stt', 'unknown')} (configured: {cfg.get('stt_provider')})")
    print(f"  LLM Provider : {active.get('lm', 'unknown')} (configured: {cfg.get('lm_provider')})")
    print(f"  TTS Provider : {active.get('tts', 'unknown')} (configured: {cfg.get('tts_provider')})")
    print(f"  Voice Name   : {cfg.get('voice_name', 'Aria')}")
    print(f"  Language     : {cfg.get('language', 'en-US')}")
    print("=" * 60 + "\n")


def speak(text: str, **kwargs) -> bool:
    """Speak text using the active TTS provider."""
    mgr = get_voice_provider()
    active_tts = mgr.get_tts_provider()
    try:
        if active_tts == TTSProvider.EDGE_TTS.value:
            try:
                import edge_tts_engine
                return edge_tts_engine.speak(text)
            except Exception:
                pass

        # Default fallback to core TTS
        import tts
        tts.speak(text)
        return True
    except Exception as e:
        LOGGER.error(f"TTS speak failed ({active_tts}): {e}")
        try:
            import pyttsx3
            engine = pyttsx3.init()
            engine.say(text)
            engine.runAndWait()
            return True
        except Exception:
            return False


def listen(timeout: float = 8.0, phrase_limit: float = 7.0) -> str:
    """Listen for speech using the active STT provider."""
    mgr = get_voice_provider()
    active_stt = mgr.get_stt_provider()
    try:
        import stt
        return stt.listen(timeout=timeout, phrase_limit=phrase_limit)
    except Exception as e:
        LOGGER.error(f"STT listen failed ({active_stt}): {e}")
        return ""


def stop_speaking() -> None:
    """Stop currently active speech synthesis."""
    try:
        import tts
        if hasattr(tts, "stop"):
            tts.stop()
    except Exception:
        pass


def switch_provider(provider_type: str, provider_name: str) -> bool:
    """Switch an active provider at runtime."""
    return switch_voice_provider(provider_type, provider_name)


def set_voice_provider(provider_type: str, provider_name: str) -> bool:
    """Alias for switch_provider."""
    return switch_voice_provider(provider_type, provider_name)


def get_supported_providers() -> Dict[str, list]:
    """Return all supported provider names by category."""
    return {
        "stt": [e.value for e in STTProvider],
        "lm": [e.value for e in LLMProvider],
        "tts": [e.value for e in TTSProvider],
    }


__all__ = [
    "get_voice_info",
    "is_voice_ready",
    "print_voice_status",
    "speak",
    "listen",
    "stop_speaking",
    "switch_provider",
    "set_voice_provider",
    "get_supported_providers",
    "get_voice_config",
]
