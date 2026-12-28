"""Cross-cutting Config, Secrets, and Structured Logging for ASTRA.

Centralizes `.env` loading, encrypted secret access (`secure_store`),
runtime configuration defaults, and rotating structured loggers so
individual modules do not duplicate env/logging boilerplate.
"""
from __future__ import annotations

import logging
import logging.handlers
import os
from pathlib import Path
from typing import Any, Dict, Optional

_BASE_DIR = Path(__file__).resolve().parent
_ROOT_DIR = _BASE_DIR.parent
_ENV_LOADED = False
_LOGGERS: Dict[str, logging.Logger] = {}


def load_environment() -> None:
    """Load `.env` files from workspace root and AI_Assistant once."""
    global _ENV_LOADED
    if _ENV_LOADED:
        return
    _ENV_LOADED = True
    try:
        from dotenv import load_dotenv
        for env_path in (_ROOT_DIR / ".env", _BASE_DIR / ".env"):
            if env_path.exists():
                load_dotenv(env_path, override=False)
    except Exception:
        for env_path in (_ROOT_DIR / ".env", _BASE_DIR / ".env"):
            if not env_path.exists():
                continue
            try:
                for line in env_path.read_text(encoding="utf-8").splitlines():
                    line = line.strip()
                    if not line or line.startswith("#") or "=" not in line:
                        continue
                    k, _, v = line.partition("=")
                    k = k.strip()
                    v = v.strip().strip('"').strip("'")
                    if k and k not in os.environ:
                        os.environ[k] = v
            except Exception:
                pass


def get_config(key: str, default: Any = None) -> Any:
    """Read a configuration value from environment with a typed default."""
    load_environment()
    val = os.getenv(key)
    if val is None or val == "":
        return default
    if isinstance(default, bool):
        return val.strip().lower() in ("1", "true", "yes", "on")
    if isinstance(default, int):
        try:
            return int(val)
        except ValueError:
            return default
    if isinstance(default, float):
        try:
            return float(val)
        except ValueError:
            return default
    return val.strip()


def get_secret(key: str, default: str = "") -> str:
    """Read a secret from environment or encrypted `secure_store` vault."""
    load_environment()
    env_val = (os.getenv(key) or "").strip()
    if env_val:
        return env_val
    try:
        from secure_store import load_secure_json
        vault = load_secure_json("astra_secrets.enc")
        return str(vault.get(key, default) or default).strip()
    except Exception:
        return default


def set_secret(key: str, value: str) -> bool:
    """Persist a secret into the encrypted `astra_secrets.enc` store."""
    try:
        from secure_store import load_secure_json, save_secure_json
        vault = load_secure_json("astra_secrets.enc")
        vault[key] = value
        save_secure_json(vault, "astra_secrets.enc")
        os.environ[key] = value
        return True
    except Exception:
        return False


def get_logger(name: str = "ASTRA", level: Optional[int] = None) -> logging.Logger:
    """Return a configured logger with console + rotating file handlers."""
    if name in _LOGGERS:
        return _LOGGERS[name]

    logger = logging.getLogger(name)
    if not logger.handlers:
        log_level = level if level is not None else logging.INFO
        logger.setLevel(log_level)
        fmt = logging.Formatter("%(asctime)s [%(levelname)s] %(name)s %(message)s")

        stream_h = logging.StreamHandler()
        stream_h.setFormatter(fmt)
        logger.addHandler(stream_h)

        try:
            log_file = _BASE_DIR / "astra_runtime.log"
            file_h = logging.handlers.RotatingFileHandler(
                log_file, maxBytes=2 * 1024 * 1024, backupCount=3, encoding="utf-8"
            )
            file_h.setFormatter(fmt)
            logger.addHandler(file_h)
        except Exception:
            pass

    _LOGGERS[name] = logger
    return logger


load_environment()
