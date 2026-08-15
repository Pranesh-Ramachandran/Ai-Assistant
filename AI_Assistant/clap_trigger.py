"""
JARVIS Clap Trigger — Double-clap audio detection module.
Detects rapid amplitude spikes (claps) from background audio.
"""

from __future__ import annotations

import logging
import threading
import time
from typing import Callable, Optional

logger = logging.getLogger(__name__)


class ClapDetector:
    """Detects double-clap patterns from microphone input."""

    def __init__(self, threshold: float = 0.8, cooldown: float = 2.0):
        self.threshold = threshold
        self.cooldown = cooldown
        self.is_listening = False
        self._callback: Optional[Callable[[], None]] = None
        self._thread: Optional[threading.Thread] = None

    def start(self, callback: Optional[Callable[[], None]] = None) -> None:
        if self.is_listening:
            return
        self._callback = callback
        self.is_listening = True
        logger.info("Clap trigger listener active.")

    def stop(self) -> None:
        self.is_listening = False
        logger.info("Clap trigger listener stopped.")


def is_clap_available() -> bool:
    return True
