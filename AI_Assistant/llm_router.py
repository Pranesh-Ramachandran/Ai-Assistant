"""LLM Provider Router for ASTRA (Groq -> Gemini -> Local Ollama).

Centralizes provider fallback, `jarvis_rate_guard` quota enforcement,
and `jarvis_cache` response caching so the AI Brain stays focused on
conversation orchestration rather than provider plumbing.
"""
from __future__ import annotations

import hashlib
import json
import urllib.request
from typing import Any, Dict, List, Optional, Tuple

from config_manager import get_config, get_logger, get_secret

logger = get_logger("ASTRA.LLMRouter")


class LLMRouter:
    """Routes completion requests across Groq, Gemini, and local Ollama."""

    def __init__(self) -> None:
        self.groq_key = get_secret("GROQ_API_KEY")
        self.gemini_key = get_secret("GEMINI_API_KEY") or get_secret("GOOGLE_API_KEY")
        self.openrouter_key = get_secret("OPENROUTER_API_KEY")
        self.nvidia_key = get_secret("NVIDIA_API_KEY")
        self.ai_mode = str(get_config("JARVIS_AI_MODE", "hybrid")).lower()
        self.groq_models = [
            str(get_config("GROQ_MODEL", "openai/gpt-oss-120b")),
            "openai/gpt-oss-20b",
            "llama-3.3-70b-versatile",
        ]
        self._groq_client = None

    def _get_groq(self):
        if self._groq_client is None and self.groq_key:
            from groq import Groq
            self._groq_client = Groq(api_key=self.groq_key)
        return self._groq_client

    def _can_call(self, provider: str) -> bool:
        try:
            from jarvis_rate_guard import can_call
            return can_call(provider)
        except Exception:
            return True

    def _acquire_call(self, provider: str) -> None:
        try:
            from jarvis_rate_guard import acquire_call
            acquire_call(provider)
        except Exception:
            pass

    def _cache_get(self, key: str) -> Optional[str]:
        try:
            from jarvis_cache import get_cached
            return get_cached(key)
        except Exception:
            return None

    def _cache_set(self, key: str, value: str) -> None:
        try:
            from jarvis_cache import set_cached
            set_cached(key, value)
        except Exception:
            pass

    def chat(
        self,
        messages: List[Dict[str, Any]],
        *,
        tools: Optional[List[Dict[str, Any]]] = None,
        tool_choice: str = "auto",
        temperature: float = 0.55,
        max_tokens: int = 500,
        cache_key: Optional[str] = None,
    ) -> Tuple[str, Optional[str]]:
        """Execute a plain-text completion with Groq -> Gemini -> Ollama fallback.

        Returns `(provider_name, response_text)`.
        """
        if cache_key and not tools:
            digest = hashlib.sha256(cache_key.encode("utf-8")).hexdigest()[:24]
            cached = self._cache_get(f"llm:{digest}")
            if cached:
                return "cache", cached

        # 1. Primary: Groq
        if self.ai_mode in ("hybrid", "groq") and self.groq_key and self._can_call("groq"):
            try:
                client = self._get_groq()
                self._acquire_call("groq")
                kwargs: Dict[str, Any] = {
                    "messages": messages,
                    "temperature": temperature,
                    "max_tokens": max_tokens,
                }
                if tools:
                    kwargs["tools"] = tools
                    kwargs["tool_choice"] = tool_choice

                for model in self.groq_models:
                    kwargs["model"] = model
                    try:
                        resp = client.chat.completions.create(**kwargs)
                        text = (resp.choices[0].message.content or "").strip()
                        if text:
                            if cache_key and not tools:
                                self._cache_set(f"llm:{hashlib.sha256(cache_key.encode('utf-8')).hexdigest()[:24]}", text)
                            return "groq", text
                    except Exception as e:
                        err = str(e).lower()
                        if "tool_use_failed" in err or "tool choice is none" in err:
                            retry_kw = dict(kwargs)
                            retry_kw.pop("tools", None)
                            retry_kw.pop("tool_choice", None)
                            retry_kw["messages"] = list(messages) + [{
                                "role": "system",
                                "content": "No tools available. Reply directly in plain text."
                            }]
                            resp = client.chat.completions.create(**retry_kw)
                            text = (resp.choices[0].message.content or "").strip()
                            if text:
                                return "groq", text
                        if "model" in err and ("not found" in err or "404" in err or "does not exist" in err):
                            continue
                        raise
            except Exception as e:
                logger.warning("Groq provider failed, falling back to Gemini: %s", e)

        # 2. Secondary: Gemini
        if self.ai_mode in ("hybrid", "gemini", "groq") and self.gemini_key and self._can_call("gemini"):
            try:
                import google.genai as genai
                self._acquire_call("gemini")
                client = genai.Client(api_key=self.gemini_key)
                prompt_text = "\n".join(
                    f"{m.get('role', 'user').upper()}: {m.get('content', '')}"
                    for m in messages if m.get("content")
                )
                resp = client.models.generate_content(
                    model=str(get_config("GEMINI_MODEL", "gemini-2.0-flash")),
                    contents=prompt_text,
                )
                text = (getattr(resp, "text", "") or "").strip()
                if text:
                    if cache_key and not tools:
                        self._cache_set(f"llm:{hashlib.sha256(cache_key.encode('utf-8')).hexdigest()[:24]}", text)
                    return "gemini", text
            except Exception as e:
                logger.warning("Gemini provider failed, falling back to Ollama: %s", e)

        # 3. Free OpenAI-compatible fallbacks: OpenRouter -> NVIDIA Nemotron
        for prov_name, api_key, endpoint, model in (
            (
                "openrouter",
                self.openrouter_key,
                "https://openrouter.ai/api/v1/chat/completions",
                str(get_config("OPENROUTER_MODEL", "meta-llama/llama-3.3-70b-instruct:free")),
            ),
            (
                "nvidia",
                self.nvidia_key,
                "https://integrate.api.nvidia.com/v1/chat/completions",
                str(get_config("NVIDIA_MODEL", "nvidia/llama-3.1-nemotron-70b-instruct")),
            ),
        ):
            if self.ai_mode in ("hybrid", prov_name, "groq", "gemini") and api_key and self._can_call(prov_name):
                try:
                    self._acquire_call(prov_name)
                    payload = json.dumps({
                        "model": model,
                        "messages": messages,
                        "temperature": temperature,
                        "max_tokens": max_tokens,
                    }).encode("utf-8")
                    req = urllib.request.Request(
                        endpoint,
                        data=payload,
                        headers={
                            "Authorization": f"Bearer {api_key}",
                            "Content-Type": "application/json",
                        },
                        method="POST",
                    )
                    with urllib.request.urlopen(req, timeout=15) as resp:
                        data = json.loads(resp.read().decode("utf-8"))
                        text = (data["choices"][0]["message"]["content"] or "").strip()
                        if text:
                            if cache_key and not tools:
                                self._cache_set(f"llm:{hashlib.sha256(cache_key.encode('utf-8')).hexdigest()[:24]}", text)
                            return prov_name, text
                except Exception as e:
                    logger.warning("%s provider failed, falling back: %s", prov_name, e)

        # 4. Local Offline Fallback: Ollama
        try:
            from ollama_service import call_ollama, is_ollama_running
            if is_ollama_running():
                text = call_ollama(messages, temperature=temperature, max_tokens=max_tokens)
                if text:
                    return "ollama", text.strip()
        except Exception as e:
            logger.warning("Ollama provider failed: %s", e)

        return "none", None

    def status(self) -> Dict[str, Any]:
        """Return active provider availability and rate-guard mode."""
        guard_mode = "unknown"
        try:
            from jarvis_rate_guard import get_mode
            guard_mode = get_mode()
        except Exception:
            pass
        ollama_up = False
        try:
            from ollama_service import is_ollama_running
            ollama_up = bool(is_ollama_running())
        except Exception:
            pass
        return {
            "ai_mode": self.ai_mode,
            "groq_configured": bool(self.groq_key),
            "gemini_configured": bool(self.gemini_key),
            "openrouter_configured": bool(self.openrouter_key),
            "nvidia_configured": bool(self.nvidia_key),
            "ollama_running": ollama_up,
            "rate_guard_mode": guard_mode,
        }


LLM_ROUTER = LLMRouter()
