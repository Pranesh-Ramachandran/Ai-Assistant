"""
JARVIS Ollama Service — Local offline LLM integration via Ollama API.

Architecture:
  - Connects to Ollama OpenAI-compatible REST API (http://localhost:11434/v1 or http://localhost:11434/api/chat)
  - Uses thermal-aware configuration (JARVIS_OLLAMA_GPU_LAYERS) to avoid overheating GTX 1650
  - Fallback logic when Ollama is unreachable or model is not pulled

Public API:
  call_ollama(messages: list[dict], system_prompt: str = "") -> str | None
  is_ollama_running() -> bool
  get_ollama_status() -> dict
"""

from __future__ import annotations

import json
import logging
import os
import urllib.request
import urllib.error
from typing import Optional

logger = logging.getLogger(__name__)

# Config from environment / defaults
OLLAMA_HOST       = os.getenv("JARVIS_OLLAMA_URL", "http://localhost:11434").rstrip("/")
OLLAMA_MODEL      = os.getenv("JARVIS_OLLAMA_MODEL", "phi3.5:mini")
GPU_LAYERS        = int(os.getenv("JARVIS_OLLAMA_GPU_LAYERS", "20"))
REQUEST_TIMEOUT   = float(os.getenv("JARVIS_OLLAMA_TIMEOUT", "25"))
MAX_TOKENS        = int(os.getenv("JARVIS_OLLAMA_MAX_TOKENS", "300"))


def is_ollama_running() -> bool:
    """Check if local Ollama daemon is reachable on OLLAMA_HOST."""
    try:
        req = urllib.request.Request(f"{OLLAMA_HOST}/api/tags", headers={"User-Agent": "JARVIS/1.0"})
        with urllib.request.urlopen(req, timeout=2.0) as resp:
            return resp.status == 200
    except Exception:
        return False


def get_ollama_status() -> dict:
    """Get status summary of Ollama service and available models."""
    running = is_ollama_running()
    available_models = []
    has_target_model = False

    if running:
        try:
            req = urllib.request.Request(f"{OLLAMA_HOST}/api/tags", headers={"User-Agent": "JARVIS/1.0"})
            with urllib.request.urlopen(req, timeout=3.0) as resp:
                data = json.loads(resp.read().decode("utf-8"))
                models = data.get("models", [])
                available_models = [m.get("name", "") for m in models]
                # Check if target model or matching prefix exists
                target_base = OLLAMA_MODEL.split(":")[0]
                has_target_model = any(OLLAMA_MODEL in m or target_base in m for m in available_models)
        except Exception as e:
            logger.warning("Failed to fetch Ollama tags: %s", e)

    return {
        "running": running,
        "host": OLLAMA_HOST,
        "configured_model": OLLAMA_MODEL,
        "gpu_layers": GPU_LAYERS,
        "target_model_ready": has_target_model,
        "available_models": available_models,
    }


def call_ollama(messages: list[dict], system_prompt: str = "") -> Optional[str]:
    """
    Call Ollama local endpoint for text generation.
    Formats input messages for /v1/chat/completions or /api/chat.
    """
    if not is_ollama_running():
        logger.debug("Ollama service is not running")
        return None

    # Format messages list
    formatted_msgs = []
    if system_prompt:
        formatted_msgs.append({"role": "system", "content": system_prompt})
    
    for m in messages:
        role = m.get("role")
        content = m.get("content", "")
        if role in ("user", "assistant", "system") and content:
            formatted_msgs.append({"role": role, "content": content})

    # Prepare payload for OpenAI-compatible endpoint
    payload = {
        "model": OLLAMA_MODEL,
        "messages": formatted_msgs,
        "options": {
            "num_gpu": GPU_LAYERS,
            "num_predict": MAX_TOKENS,
            "temperature": 0.7,
        },
        "stream": False
    }

    url = f"{OLLAMA_HOST}/v1/chat/completions"
    data_bytes = json.dumps(payload).encode("utf-8")
    req = urllib.request.Request(
        url,
        data=data_bytes,
        headers={"Content-Type": "application/json", "User-Agent": "JARVIS/1.0"},
        method="POST",
    )

    try:
        with urllib.request.urlopen(req, timeout=REQUEST_TIMEOUT) as resp:
            if resp.status == 200:
                body = json.loads(resp.read().decode("utf-8"))
                choices = body.get("choices", [])
                if choices:
                    content = choices[0].get("message", {}).get("content", "")
                    if content:
                        logger.info("Ollama reply generated successfully (%s)", OLLAMA_MODEL)
                        return content.strip()
    except urllib.error.HTTPError as e:
        logger.warning("Ollama HTTP Error %d: %s", e.code, e.reason)
    except urllib.error.URLError as e:
        logger.warning("Ollama URL Error: %s", e.reason)
    except Exception as e:
        logger.error("Ollama API call failed: %s", e)

    # Fallback to direct /api/chat endpoint if /v1/ failed
    return _call_ollama_native(formatted_msgs)


def _call_ollama_native(formatted_msgs: list[dict]) -> Optional[str]:
    """Fallback using native Ollama /api/chat endpoint."""
    url = f"{OLLAMA_HOST}/api/chat"
    payload = {
        "model": OLLAMA_MODEL,
        "messages": formatted_msgs,
        "options": {
            "num_gpu": GPU_LAYERS,
            "num_predict": MAX_TOKENS,
            "temperature": 0.7,
        },
        "stream": False,
    }
    data_bytes = json.dumps(payload).encode("utf-8")
    req = urllib.request.Request(
        url,
        data=data_bytes,
        headers={"Content-Type": "application/json", "User-Agent": "JARVIS/1.0"},
        method="POST",
    )
    try:
        with urllib.request.urlopen(req, timeout=REQUEST_TIMEOUT) as resp:
            if resp.status == 200:
                body = json.loads(resp.read().decode("utf-8"))
                msg = body.get("message", {})
                content = msg.get("content", "")
                if content:
                    logger.info("Ollama native reply generated successfully (%s)", OLLAMA_MODEL)
                    return content.strip()
    except Exception as e:
        logger.warning("Ollama native /api/chat failed: %s", e)
    
    return None
