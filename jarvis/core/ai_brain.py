"""
JARVIS AI Brain — Groq + OpenRouter + Ollama.
Architecture:
  1. Rule-based fast path  (free, instant)
  2. Fuzzy cache           (free, instant)
  3. Groq LLM + tools      (primary,  ~500ms)
  4. OpenRouter LLM        (fallback, free models)
  5. Ollama                (local only fallback)
  6. Offline reply         (always works)

Conversation memory:
  - Voice/desktop mode: single global _MEMORY (one user, persisted to JSON)
  - Web mode: per-session memory via ask(..., session_id=<str>)
    Sessions are kept in-process (dict); evicted after 30 min idle.
"""

from __future__ import annotations

import json
import logging
import os
import threading
import time
from datetime import datetime
from pathlib import Path
from typing import Optional

from jarvis.core.cache import get as cache_get, put as cache_put
from jarvis.core.rate_guard import can_call, record_call, get_mode, status_report
from jarvis.core.doctor import record_metric
from jarvis.services.data_collector import get_weather, get_information

logger = logging.getLogger(__name__)

GROQ_KEY         = os.getenv("GROQ_API_KEY", "")
OPENROUTER_KEY   = os.getenv("OPENROUTER_API_KEY", "")
OPENROUTER_MODEL = os.getenv("OPENROUTER_MODEL", "openai/gpt-oss-120b:free")
_OPENROUTER_FALLBACK_MODEL = "google/gemma-4-26b-a4b-it:free"
AI_MODE          = os.getenv("JARVIS_AI_MODE", "hybrid")

# ── Optional LLM libraries ────────────────────────────────────────────────────
try:
    from groq import Groq as _Groq
    _GROQ_LIB = True
except ImportError:
    _Groq = None
    _GROQ_LIB = False

# ── System prompt ─────────────────────────────────────────────────────────────
_SYSTEM_PROMPT = (
    "You are JARVIS, a smart, concise AI assistant. "
    "Be direct. No filler like 'Certainly!' or 'Of course!'. "
    "Keep answers SHORT — 1-3 sentences unless asked to elaborate. "
    "Use tools when relevant. Never mention Groq/Gemini. You are JARVIS."
)
_STRICT_ADDENDUM = " Answer in 1-2 sentences maximum."


def _clean_response(text: str | None) -> str:
    """Clean function tags, raw JSON calls, and redundant prefixes from LLM response."""
    if not text:
        return ""
    text = str(text)
    import re
    text = re.sub(r'```(?:json)?\s*\{.*?\}\s*```', '', text, flags=re.DOTALL | re.IGNORECASE)
    text = re.sub(r'```[a-zA-Z]*\n?', '', text)
    text = re.sub(r'<function[^>]*>.*?</function>', '', text, flags=re.DOTALL | re.IGNORECASE)
    text = re.sub(r'<function=[^>]*/?>', '', text, flags=re.IGNORECASE)
    text = re.sub(r'</function>', '', text, flags=re.IGNORECASE)
    text = re.sub(r'<function[^>]*>', '', text, flags=re.IGNORECASE)
    if '<function' in text.lower():
        match = re.search(r'<function', text, flags=re.IGNORECASE)
        if match:
            text = text[:match.start()]
    text = re.sub(r'(?:get_weather|get_information|get_news|get_time|set_alarm|control_light|call_sms|play_game)\s*>\s*\{[^}]*\}', '', text, flags=re.IGNORECASE)
    text = re.sub(r'(?:get_weather|get_information|get_news|get_time|set_alarm|control_light|call_sms|play_game)\s*>\s*', '', text, flags=re.IGNORECASE)
    text = re.sub(r'\{[\s\n]*"name"[\s\n]*:[\s\n]*"([^"]+)"[^{}]*\}', '', text, flags=re.DOTALL | re.IGNORECASE)
    text = re.sub(r'\{[\s\n]*"(?:name|function)"[\s\n]*:[^{}]*\}', '', text, flags=re.DOTALL | re.IGNORECASE)
    text = re.sub(r'\{[^{}]*"(?:location|query|category|room|action|type|time_str|message|command)"[^{}]*\}', '', text, flags=re.DOTALL | re.IGNORECASE)
    text = re.sub(r'^\s*\{[^}]*\}\s*$', '', text, flags=re.DOTALL)
    text = re.sub(r'^(?:JARVIS|Assistant|System)\s*:\s*', '', text, flags=re.IGNORECASE)
    text = re.sub(r'\s+', ' ', text)
    return text.strip()

# ── Tool definitions (Groq format) ────────────────────────────────────────────
_TOOLS_GROQ = [
    {"type": "function", "function": {
        "name": "get_weather",
        "description": "Get current weather for a city",
        "parameters": {"type": "object", "properties": {"location": {"type": "string"}}, "required": ["location"]},
    }},
    {"type": "function", "function": {
        "name": "get_information",
        "description": "Get factual information or Wikipedia summary",
        "parameters": {"type": "object", "properties": {"query": {"type": "string"}}, "required": ["query"]},
    }},
    {"type": "function", "function": {
        "name": "get_time",
        "description": "Get the current date and time",
        "parameters": {"type": "object", "properties": {}},
    }},
]


def _execute_tool(name: str, args: dict) -> str:
    try:
        if name == "get_weather":
            return get_weather(f"weather in {args.get('location', '')}")
        if name == "get_information":
            return get_information(args.get("query", ""))
        if name == "get_time":
            now = datetime.now()
            return f"It is {now.strftime('%I:%M %p')} on {now.strftime('%A, %B %d, %Y')}."
        return f"Tool '{name}' not implemented."
    except Exception as e:
        logger.warning("Tool '%s' error: %s", name, e)
        return f"Tool error: {e}"


# ── Conversation memory (persisted across restarts) ──────────────────────────
_HISTORY_FILE = str(Path(__file__).resolve().parent.parent.parent / "data" / "conversation_history.json")


class _ConversationMemory:
    MAX_TURNS = 8

    def __init__(self, persist_path: str | None = None):
        self._persist_path = persist_path
        self._history: list[dict] = self._load() if persist_path else []

    def add_user(self, text: str) -> None:
        self._history.append({"role": "user", "content": text})
        self._trim()
        self._save()

    def add_assistant(self, text: str) -> None:
        self._history.append({"role": "assistant", "content": text})
        self._trim()
        self._save()

    def _trim(self) -> None:
        max_msgs = self.MAX_TURNS * 2
        if len(self._history) > max_msgs:
            self._history = self._history[-max_msgs:]

    def get_messages(self, system: str) -> list[dict]:
        return [{"role": "system", "content": system}] + self._history

    def clear(self) -> None:
        self._history.clear()
        self._save()

    def _load(self) -> list[dict]:
        if self._persist_path and os.path.exists(self._persist_path):
            try:
                with open(self._persist_path, "r", encoding="utf-8") as f:
                    data = json.load(f)
                if isinstance(data, list):
                    return data[-(self.MAX_TURNS * 2):]
            except (json.JSONDecodeError, OSError) as e:
                logger.warning("Could not load conversation history: %s", e)
        return []

    def _save(self) -> None:
        self._trim()  # always trim before writing to prevent unbounded file growth
        if self._persist_path is None:
            return
        try:
            os.makedirs(os.path.dirname(self._persist_path), exist_ok=True)
            with open(self._persist_path, "w", encoding="utf-8") as f:
                json.dump(self._history, f)
        except OSError as e:
            logger.warning("Could not save conversation history: %s", e)


# ── Global memory (voice / desktop — single user, persisted) ─────────────────
_MEMORY = _ConversationMemory(persist_path=_HISTORY_FILE)

# ── Per-session memory pool (web mode — multi-user, in-process) ──────────────
_SESSION_TTL = 1800  # 30 minutes idle eviction
_session_pool: dict[str, tuple[_ConversationMemory, float]] = {}
_session_lock = threading.Lock()


def _get_session_memory(session_id: str) -> _ConversationMemory:
    """Return (creating if needed) a per-session memory object."""
    now = time.time()
    with _session_lock:
        # Evict idle sessions
        expired = [k for k, (_, ts) in _session_pool.items() if now - ts > _SESSION_TTL]
        for k in expired:
            del _session_pool[k]
        if session_id not in _session_pool:
            _session_pool[session_id] = (_ConversationMemory(persist_path=None), now)
        else:
            mem, _ = _session_pool[session_id]
            _session_pool[session_id] = (mem, now)  # refresh timestamp
        return _session_pool[session_id][0]


def clear_session_memory(session_id: str) -> None:
    with _session_lock:
        if session_id in _session_pool:
            _session_pool[session_id][0].clear()
            del _session_pool[session_id]

# ── Fast rule-based path ──────────────────────────────────────────────────────
_SIMPLE_RULES = {
    ("hello", "hi", "hey", "vanakkam", "good morning", "good evening"):
        lambda: f"Hello! It's {datetime.now().strftime('%I:%M %p')}. What do you need?",
    ("what time", "current time", "time now"):
        lambda: f"It's {datetime.now().strftime('%I:%M %p')} on {datetime.now().strftime('%A')}.",
    ("what date", "today's date", "what day"):
        lambda: f"Today is {datetime.now().strftime('%A, %B %d, %Y')}.",
    ("thank you", "thanks", "nandri"):
        lambda: "You're welcome.",
    ("bye", "goodbye", "exit"):
        lambda: "Goodbye. I'll be here when you need me.",
    ("who are you", "what are you", "your name"):
        lambda: "I'm JARVIS — your AI assistant.",
}


def _try_rule(text: str) -> Optional[str]:
    t = text.lower().strip()
    for triggers, handler in _SIMPLE_RULES.items():
        if any(t.startswith(kw) or kw in t for kw in triggers):
            return handler()
    return None


# ── Groq client ───────────────────────────────────────────────────────────────
_groq_client = None


def _get_groq():
    global _groq_client
    if _groq_client is None and _GROQ_LIB and GROQ_KEY:
        _groq_client = _Groq(api_key=GROQ_KEY)
    return _groq_client


def _call_groq(messages: list[dict], strict: bool = False) -> Optional[str]:
    client = _get_groq()
    if not client:
        return None

    system = _SYSTEM_PROMPT + (_STRICT_ADDENDUM if strict else "")
    msgs = [m if m["role"] != "system" else {"role": "system", "content": system} for m in messages]
    max_tokens = 120 if strict else 400

    try:
        resp = client.chat.completions.create(
            model="llama-3.3-70b-versatile",
            messages=msgs,
            tools=_TOOLS_GROQ,
            tool_choice="auto",
            max_tokens=max_tokens,
            temperature=0.7,
        )
        record_call("groq")
        msg = resp.choices[0].message

        if msg.tool_calls:
            tool_results = []
            for tc in msg.tool_calls:
                args = json.loads(tc.function.arguments)
                result = _execute_tool(tc.function.name, args)
                tool_results.append({"role": "tool", "tool_call_id": tc.id, "content": result})

            assistant_msg = {
                "role": "assistant",
                "content": msg.content or "",
                "tool_calls": [
                    {"id": tc.id, "type": "function",
                     "function": {"name": tc.function.name, "arguments": tc.function.arguments}}
                    for tc in msg.tool_calls
                ],
            }
            resp2 = client.chat.completions.create(
                model="llama-3.3-70b-versatile",
                messages=msgs + [assistant_msg] + tool_results,
                max_tokens=max_tokens,
                temperature=0.7,
            )
            record_call("groq")
            return resp2.choices[0].message.content or ""

        return msg.content or ""

    except Exception as exc:
        err = str(exc)
        if "rate_limit" in err.lower() or "429" in err:
            return None
        logger.warning("Groq error: %s", exc)
        return None


# ── OpenRouter client ──────────────────────────────────────────────────────────

def _call_openrouter(messages: list[dict], strict: bool = False) -> Optional[str]:
    if not OPENROUTER_KEY:
        return None
    for model in (OPENROUTER_MODEL, _OPENROUTER_FALLBACK_MODEL):
        try:
            import urllib.request, json as _json
            payload = _json.dumps({
                "model": model,
                "messages": messages,
                "max_tokens": 120 if strict else 400,
            }).encode()
            req = urllib.request.Request(
                "https://openrouter.ai/api/v1/chat/completions",
                data=payload,
                headers={
                    "Content-Type": "application/json",
                    "Authorization": f"Bearer {OPENROUTER_KEY}",
                    "HTTP-Referer": "https://jarvis.local",
                    "X-Title": "JARVIS",
                },
                method="POST",
            )
            with urllib.request.urlopen(req, timeout=30) as resp:
                data = _json.loads(resp.read())
                content = (data["choices"][0]["message"]["content"] or "").strip()
                if content:
                    return content
        except Exception as exc:
            logger.warning("OpenRouter error (%s): %s", model, exc)
    return None


# ── Ollama local fallback ────────────────────────────────────────────────────
_OLLAMA_URL  = os.getenv("OLLAMA_URL", "http://localhost:11434")
_OLLAMA_MODEL = os.getenv("OLLAMA_MODEL", "qwen2.5:7b-instruct")


def _call_ollama(messages: list[dict], strict: bool = False) -> Optional[str]:
    try:
        import urllib.request, json as _json
        payload = _json.dumps({
            "model": _OLLAMA_MODEL,
            "messages": [m for m in messages if m["role"] != "system"],
            "stream": False,
            "options": {"num_predict": 120 if strict else 400},
        }).encode()
        req = urllib.request.Request(
            f"{_OLLAMA_URL}/api/chat",
            data=payload,
            headers={"Content-Type": "application/json"},
            method="POST",
        )
        with urllib.request.urlopen(req, timeout=60) as resp:
            data = _json.loads(resp.read())
            return (data.get("message") or {}).get("content", "").strip() or None
    except Exception as exc:
        logger.warning("Ollama error: %s", exc)
        return None


# ── Offline fallback ──────────────────────────────────────────────────────────
_OFFLINE_RESPONSES = [
    "I'm currently offline. I can still help with time, alarms, and device control.",
    "No internet connection. Basic commands still work — try asking the time or setting an alarm.",
    "I'm in offline mode. For AI responses I need a connection.",
]
_offline_idx = 0


def _offline_reply(query: str) -> str:
    global _offline_idx
    q = query.lower()
    if any(w in q for w in ("time", "clock")):
        return _execute_tool("get_time", {})
    resp = _OFFLINE_RESPONSES[_offline_idx % len(_OFFLINE_RESPONSES)]
    _offline_idx += 1
    return resp


# ── Public API ────────────────────────────────────────────────────────────────

def ask(user_input: str, personality: str = "default", session_id: str | None = None) -> str:
    text = (user_input or "").strip()
    if not text:
        return "I didn't catch that."

    mem = _get_session_memory(session_id) if session_id else _MEMORY
    t0 = time.time()

    rule_result = _try_rule(text)
    if rule_result:
        mem.add_user(text)
        mem.add_assistant(rule_result)
        record_metric("llm", "rule", (time.time() - t0) * 1000)
        return rule_result

    cached = cache_get(text)
    if cached:
        mem.add_user(text)
        mem.add_assistant(cached)
        record_metric("llm", "cache", (time.time() - t0) * 1000)
        return cached

    mem.add_user(text)
    messages = mem.get_messages(_SYSTEM_PROMPT)

    groq_mode = get_mode("groq")
    strict = personality == "strict" or groq_mode in ("strict", "warn")
    response: Optional[str] = None

    if AI_MODE in ("hybrid", "groq") and GROQ_KEY and _GROQ_LIB and groq_mode != "blocked":
        allowed, reason = can_call("groq")
        if allowed:
            response = _call_groq(messages, strict=strict)
            if response is not None:
                record_metric("llm", "groq", (time.time() - t0) * 1000)
        else:
            logger.info("Groq skipped: %s", reason)

    # ── OpenRouter (free models, works on mobile/cloud) ────────────────────
    if response is None and OPENROUTER_KEY:
        response = _call_openrouter(messages, strict=strict)
        if response is not None:
            record_metric("llm", "openrouter", (time.time() - t0) * 1000)
            logger.info("Response from OpenRouter (%s)", OPENROUTER_MODEL)

    # ── Ollama local fallback (only when running on localhost) ────────────
    _is_local = os.getenv("FLASK_HOST", "127.0.0.1") in ("127.0.0.1", "localhost", "::1")
    if response is None and AI_MODE != "offline" and _is_local:
        response = _call_ollama(messages, strict=strict)
        if response is not None:
            record_metric("llm", "ollama", (time.time() - t0) * 1000)
            logger.info("Response from Ollama (%s)", _OLLAMA_MODEL)

    response = _clean_response(response)
    if not response:
        response = _clean_response(_offline_reply(text))

    if response:
        mem.add_assistant(response)
        if len(response) > 20:
            cache_put(text, response)

    return response


def clear_memory() -> None:
    _MEMORY.clear()


def get_status() -> dict:
    return {
        "ai_mode": AI_MODE,
        "groq_available": bool(_GROQ_LIB and GROQ_KEY),
        "openrouter_available": bool(OPENROUTER_KEY),
        "openrouter_model": OPENROUTER_MODEL,
        "ollama_model": _OLLAMA_MODEL,
        "api_usage": status_report(),
    }
