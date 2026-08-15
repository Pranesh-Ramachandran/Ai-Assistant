"""
JARVIS Wake Word Service — text-matching and continuous listening.
"""

from __future__ import annotations

import logging
import re
from typing import Callable, Optional

logger = logging.getLogger(__name__)

_WAKE_PATTERNS = [
    r"\bjarvis\b",
    r"\bhey\s+jarvis\b",
    r"\bhey\s+travis\b",
    r"\bhey\s+service\b",
    r"\bhey\s+jar\b",
    r"\baria\b",
]

_COMPILED_PATTERNS = [re.compile(p, re.IGNORECASE) for p in _WAKE_PATTERNS]


def _text_matches(text: str) -> bool:
    """Check if input text matches any wake word patterns."""
    if not text:
        return False
    text = text.lower().strip()
    for pattern in _COMPILED_PATTERNS:
        if pattern.search(text):
            return True
    # Fuzzy match fallback for variations like "hey travis" or "hey service"
    if "jarvis" in text or "travis" in text or "service" in text or "hey jar" in text:
        return True
    return False


class WakeWordDetector:
    """Continuous wake word detection service."""

    def __init__(self, wake_phrase: str = "hey jarvis"):
        self.wake_phrase = wake_phrase
        self._use_vosk = False
        self._is_listening = False
        self._callback: Optional[Callable] = None

    def start(self, callback: Optional[Callable] = None):
        self._callback = callback
        self._is_listening = True
        logger.info("WakeWordDetector started for '%s'", self.wake_phrase)

    def stop(self):
        self._is_listening = False
        logger.info("WakeWordDetector stopped")
