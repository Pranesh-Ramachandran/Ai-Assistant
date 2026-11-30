"""
JARVIS System Doctor & Telemetry Metrics Collector.
"""

from __future__ import annotations

import logging
import threading
import time
from typing import Any, Dict, List

logger = logging.getLogger(__name__)

_LOCK = threading.RLock()
_METRICS: Dict[str, List[Dict[str, Any]]] = {}


def record_metric(category: str, name: str, duration_ms: float) -> None:
    """Record a timing or telemetry metric."""
    with _LOCK:
        entry = {
            "name": name,
            "duration_ms": round(duration_ms, 2),
            "timestamp": time.time(),
        }
        _METRICS.setdefault(category, []).append(entry)
        # Cap historical metrics to prevent memory growth
        if len(_METRICS[category]) > 500:
            _METRICS[category] = _METRICS[category][-250:]


def get_metrics() -> Dict[str, List[Dict[str, Any]]]:
    """Retrieve recorded metrics summary."""
    with _LOCK:
        return {cat: list(entries) for cat, entries in _METRICS.items()}


def clear_metrics() -> None:
    """Clear all stored telemetry metrics."""
    with _LOCK:
        _METRICS.clear()
