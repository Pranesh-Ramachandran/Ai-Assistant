"""
JARVIS Voice Provider System — Friday-inspired modular voice architecture.

Supports multiple providers for STT, LLM, and TTS with easy switching.
Keeps the original JARVIS UI and features intact while upgrading voice capabilities.

Environment Variables:
  - STT_PROVIDER: "google" | "sarvam" | "vosk" | "whisper" (default: "google")
  - LLM_PROVIDER: "internal" | "gemini" | "openai" | "groq" (default: "internal")
  - TTS_PROVIDER: "azure" | "openai" | "edge-tts" | "pyttsx3" (default: "azure")
  - SARVAM_API_KEY: For Sarvam STT
  - OPENAI_API_KEY: For OpenAI TTS or LLM
  - GOOGLE_API_KEY: For Google Gemini LLM
  - GROQ_API_KEY: For Groq LLM
  - AZURE_SPEECH_KEY: For Azure TTS
"""

import os
import json
import logging
from enum import Enum
from typing import Optional, Dict, Any
from dataclasses import dataclass, asdict

LOGGER = logging.getLogger("JARVIS.VoiceProvider")


class STTProvider(str, Enum):
    """Speech-to-Text providers."""
    GOOGLE = "google"
    SARVAM = "sarvam"
    VOSK = "vosk"
    WHISPER = "whisper"


class LLMProvider(str, Enum):
    """Language Model providers for extended reasoning."""
    INTERNAL = "internal"
    GEMINI = "gemini"
    OPENAI = "openai"
    GROQ = "groq"


class TTSProvider(str, Enum):
    """Text-to-Speech providers."""
    AZURE = "azure"
    OPENAI = "openai"
    EDGE_TTS = "edge-tts"
    PYTTSX3 = "pyttsx3"


@dataclass
class VoiceConfig:
    """Voice provider configuration."""
    stt_provider: str = "google"
    lm_provider: str = "internal"
    tts_provider: str = "azure"
    voice_name: str = "Aria"
    voice_speed: float = 1.0
    language: str = "en-US"
    cache_enabled: bool = True
    offline_mode: bool = False

    @classmethod
    def from_env(cls) -> "VoiceConfig":
        return cls(
            stt_provider=os.getenv("STT_PROVIDER", "google").lower(),
            lm_provider=os.getenv("LLM_PROVIDER", "internal").lower(),
            tts_provider=os.getenv("TTS_PROVIDER", "azure").lower(),
            voice_name=os.getenv("JARVIS_VOICE", "Aria"),
            voice_speed=float(os.getenv("VOICE_SPEED", "1.0")),
            language=os.getenv("VOICE_LANGUAGE", "en-US"),
            cache_enabled=os.getenv("VOICE_CACHE", "true").lower() in ("true", "1", "yes"),
            offline_mode=os.getenv("OFFLINE_MODE", "false").lower() in ("true", "1", "yes"),
        )


@dataclass
class ProviderStatus:
    """Status of a voice provider."""
    provider: str
    available: bool
    api_key_required: bool
    api_key_present: bool
    error: Optional[str] = None

    def is_usable(self) -> bool:
        if not self.available:
            return False
        if self.api_key_required and not self.api_key_present:
            return False
        return True


class VoiceProviderManager:
    """Manages voice provider selection, validation, and fallbacks."""

    def __init__(self, config: Optional[VoiceConfig] = None):
        self.config = config or VoiceConfig.from_env()
        self._validation_results: Dict[str, ProviderStatus] = {}
        self._validate_providers()

    def _validate_stt(self, provider: str) -> ProviderStatus:
        provider = provider.lower()
        if provider == STTProvider.GOOGLE.value:
            return ProviderStatus(
                provider=provider,
                available=True,
                api_key_required=False,
                api_key_present=True,
                error=None,
            )
        elif provider == STTProvider.SARVAM.value:
            api_key = os.getenv("SARVAM_API_KEY")
            return ProviderStatus(
                provider=provider,
                available=True,
                api_key_required=True,
                api_key_present=bool(api_key),
                error=None if api_key else "SARVAM_API_KEY not set",
            )
        elif provider == STTProvider.VOSK.value:
            return ProviderStatus(
                provider=provider,
                available=True,
                api_key_required=False,
                api_key_present=True,
                error=None,
            )
        elif provider == STTProvider.WHISPER.value:
            api_key = os.getenv("OPENAI_API_KEY")
            return ProviderStatus(
                provider=provider,
                available=True,
                api_key_required=True,
                api_key_present=bool(api_key),
                error=None if api_key else "OPENAI_API_KEY not set",
            )
        else:
            return ProviderStatus(
                provider=provider,
                available=False,
                api_key_required=False,
                api_key_present=False,
                error=f"Unknown STT provider: {provider}",
            )

    def _validate_lm(self, provider: str) -> ProviderStatus:
        provider = provider.lower()
        if provider == LLMProvider.INTERNAL.value:
            return ProviderStatus(
                provider=provider,
                available=True,
                api_key_required=False,
                api_key_present=True,
                error=None,
            )
        elif provider == LLMProvider.GEMINI.value:
            api_key = os.getenv("GOOGLE_API_KEY")
            return ProviderStatus(
                provider=provider,
                available=True,
                api_key_required=True,
                api_key_present=bool(api_key),
                error=None if api_key else "GOOGLE_API_KEY not set",
            )
        elif provider == LLMProvider.OPENAI.value:
            api_key = os.getenv("OPENAI_API_KEY")
            return ProviderStatus(
                provider=provider,
                available=True,
                api_key_required=True,
                api_key_present=bool(api_key),
                error=None if api_key else "OPENAI_API_KEY not set",
            )
        elif provider == LLMProvider.GROQ.value:
            api_key = os.getenv("GROQ_API_KEY")
            return ProviderStatus(
                provider=provider,
                available=True,
                api_key_required=True,
                api_key_present=bool(api_key),
                error=None if api_key else "GROQ_API_KEY not set",
            )
        else:
            return ProviderStatus(
                provider=provider,
                available=False,
                api_key_required=False,
                api_key_present=False,
                error=f"Unknown LM provider: {provider}",
            )

    def _validate_tts(self, provider: str) -> ProviderStatus:
        provider = provider.lower()
        if provider == TTSProvider.AZURE.value:
            api_key = os.getenv("AZURE_SPEECH_KEY")
            return ProviderStatus(
                provider=provider,
                available=True,
                api_key_required=True,
                api_key_present=bool(api_key),
                error=None if api_key else "AZURE_SPEECH_KEY not set",
            )
        elif provider == TTSProvider.OPENAI.value:
            api_key = os.getenv("OPENAI_API_KEY")
            return ProviderStatus(
                provider=provider,
                available=True,
                api_key_required=True,
                api_key_present=bool(api_key),
                error=None if api_key else "OPENAI_API_KEY not set",
            )
        elif provider == TTSProvider.EDGE_TTS.value:
            return ProviderStatus(
                provider=provider,
                available=True,
                api_key_required=False,
                api_key_present=True,
                error=None,
            )
        elif provider == TTSProvider.PYTTSX3.value:
            return ProviderStatus(
                provider=provider,
                available=True,
                api_key_required=False,
                api_key_present=True,
                error=None,
            )
        else:
            return ProviderStatus(
                provider=provider,
                available=False,
                api_key_required=False,
                api_key_present=False,
                error=f"Unknown TTS provider: {provider}",
            )

    def _validate_providers(self) -> None:
        self._validation_results["stt"] = self._validate_stt(self.config.stt_provider)
        self._validation_results["lm"] = self._validate_lm(self.config.lm_provider)
        self._validation_results["tts"] = self._validate_tts(self.config.tts_provider)

    def get_stt_provider(self) -> str:
        status = self._validation_results.get("stt")
        if status and status.is_usable():
            return self.config.stt_provider
        fallback_chain = ["google", "vosk"]
        for provider in fallback_chain:
            if provider != self.config.stt_provider:
                val = self._validate_stt(provider)
                if val.is_usable():
                    return provider
        return "google"

    def get_lm_provider(self) -> str:
        status = self._validation_results.get("lm")
        if status and status.is_usable():
            return self.config.lm_provider
        return "internal"

    def get_tts_provider(self) -> str:
        status = self._validation_results.get("tts")
        if status and status.is_usable():
            return self.config.tts_provider
        fallback_chain = ["edge-tts", "pyttsx3"]
        for provider in fallback_chain:
            if provider != self.config.tts_provider:
                val = self._validate_tts(provider)
                if val.is_usable():
                    return provider
        return "pyttsx3"

    def get_validation_report(self) -> Dict[str, Any]:
        return {
            "config": asdict(self.config),
            "stt": asdict(self._validation_results.get("stt", self._validate_stt(self.config.stt_provider))),
            "lm": asdict(self._validation_results.get("lm", self._validate_lm(self.config.lm_provider))),
            "tts": asdict(self._validation_results.get("tts", self._validate_tts(self.config.tts_provider))),
            "active": {
                "stt": self.get_stt_provider(),
                "lm": self.get_lm_provider(),
                "tts": self.get_tts_provider(),
            },
        }

    def switch_provider(self, provider_type: str, provider_name: str) -> bool:
        provider_type = provider_type.lower()
        if provider_type == "stt":
            try:
                STTProvider(provider_name)
                self.config.stt_provider = provider_name
                self._validate_providers()
                return self._validation_results["stt"].is_usable()
            except ValueError:
                LOGGER.error(f"Unknown STT provider: {provider_name}")
                return False
        elif provider_type == "lm":
            try:
                LLMProvider(provider_name)
                self.config.lm_provider = provider_name
                self._validate_providers()
                return self._validation_results["lm"].is_usable()
            except ValueError:
                LOGGER.error(f"Unknown LM provider: {provider_name}")
                return False
        elif provider_type == "tts":
            try:
                TTSProvider(provider_name)
                self.config.tts_provider = provider_name
                self._validate_providers()
                return self._validation_results["tts"].is_usable()
            except ValueError:
                LOGGER.error(f"Unknown TTS provider: {provider_name}")
                return False
        else:
            LOGGER.error(f"Unknown provider type: {provider_type}")
            return False


_global_manager: Optional[VoiceProviderManager] = None


def init_voice_provider(config: Optional[VoiceConfig] = None) -> VoiceProviderManager:
    """Initialize the global voice provider manager."""
    global _global_manager
    _global_manager = VoiceProviderManager(config)
    return _global_manager


def get_voice_provider() -> VoiceProviderManager:
    """Get the global voice provider manager (auto-initializes if needed)."""
    global _global_manager
    if _global_manager is None:
        _global_manager = VoiceProviderManager()
    return _global_manager


def get_voice_config() -> VoiceConfig:
    """Get the current voice configuration."""
    return get_voice_provider().config


def get_voice_status() -> Dict[str, Any]:
    """Get current voice provider status and validation report."""
    return get_voice_provider().get_validation_report()


def switch_voice_provider(provider_type: str, provider_name: str) -> bool:
    """Switch to a different voice provider."""
    return get_voice_provider().switch_provider(provider_type, provider_name)


__all__ = [
    "STTProvider",
    "LLMProvider",
    "TTSProvider",
    "VoiceConfig",
    "ProviderStatus",
    "VoiceProviderManager",
    "init_voice_provider",
    "get_voice_provider",
    "get_voice_config",
    "get_voice_status",
    "switch_voice_provider",
]
