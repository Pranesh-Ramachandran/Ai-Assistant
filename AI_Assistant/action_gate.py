"""Permissions & Confirmation Gate for Risky ASTRA Capabilities.

Protects IoT device control, screen-reader / UI automation, desktop
control, and emergency protocol actions behind Voice ID verification
and/or explicit short-lived confirmation tokens.
"""
from __future__ import annotations

import secrets
import time
from dataclasses import dataclass
from typing import Any, Dict, Optional

from config_manager import get_config, get_logger

logger = get_logger("ASTRA.ActionGate")

RISKY_CATEGORIES = frozenset({
    "iot",
    "smart_home",
    "screen_reader",
    "desktop_control",
    "system_command",
    "emergency",
})


@dataclass
class GateDecision:
    allowed: bool
    reason: str
    needs_confirm: bool = False
    confirm_token: Optional[str] = None
    speaker: str = "Unknown"


class ActionGate:
    """Evaluates Voice ID and confirmation state before risky tool execution."""

    def __init__(self, ttl_seconds: int = 90) -> None:
        self._ttl = ttl_seconds
        self._pending: Dict[str, Dict[str, Any]] = {}
        self._aborted: bool = False

    def request_abort(self) -> None:
        """Immediately halt pending/future risky pilot actions until cleared."""
        self._aborted = True
        self._pending.clear()
        logger.warning("Pilot abort activated — pending risky actions cleared.")

    def clear_abort(self) -> None:
        self._aborted = False

    def is_aborted(self) -> bool:
        return self._aborted

    def _prune(self) -> None:
        now = time.time()
        expired = [k for k, v in self._pending.items() if now > v["expires_at"]]
        for k in expired:
            self._pending.pop(k, None)

    def issue_confirmation(self, action_name: str, args: Dict[str, Any]) -> str:
        """Create a one-time confirmation token for a pending risky action."""
        self._prune()
        token = secrets.token_urlsafe(12)
        self._pending[token] = {
            "action": action_name,
            "args": args,
            "expires_at": time.time() + self._ttl,
        }
        return token

    def consume_confirmation(self, token: str, action_name: str) -> bool:
        """Validate and consume a one-time confirmation token."""
        self._prune()
        entry = self._pending.get(token)
        if not entry or entry.get("action") != action_name:
            return False
        self._pending.pop(token, None)
        return True

    def authorize(
        self,
        action_name: str,
        category: str,
        args: Dict[str, Any],
        *,
        is_owner_voice: Optional[bool] = None,
        speaker: str = "Unknown",
        confirm_token: Optional[str] = None,
        require_confirm: Optional[bool] = None,
    ) -> GateDecision:
        """Check whether `action_name` in `category` may execute."""
        if category not in RISKY_CATEGORIES:
            return GateDecision(allowed=True, reason="non-risky", speaker=speaker)

        if self._aborted:
            return GateDecision(
                allowed=False,
                reason="Pilot abort is active. Action halted.",
                needs_confirm=False,
                speaker=speaker,
            )

        # 1. Explicit confirmation token overrides prompt if valid
        if confirm_token and self.consume_confirmation(confirm_token, action_name):
            logger.info("Confirmed risky action=%s category=%s speaker=%s", action_name, category, speaker)
            return GateDecision(allowed=True, reason="confirmed_token", speaker=speaker)

        # 2. Voice ID gate (when voice authentication context is provided)
        enforce_voice = bool(get_config("ASTRA_ENFORCE_VOICE_GATE", True))
        if enforce_voice and is_owner_voice is False:
            logger.warning("Blocked risky action=%s category=%s speaker=%s (not owner)", action_name, category, speaker)
            return GateDecision(
                allowed=False,
                reason=f"Voice ID mismatch ({speaker}). Owner voice signature required for {category} actions.",
                needs_confirm=False,
                speaker=speaker,
            )

        # 3. Optional two-step confirmation for destructive/UI automation actions
        must_confirm = require_confirm if require_confirm is not None else (
            category in ("screen_reader", "emergency") and bool(get_config("ASTRA_CONFIRM_RISKY", False))
        )
        if must_confirm:
            token = self.issue_confirmation(action_name, args)
            logger.info("Issued confirmation token for action=%s category=%s", action_name, category)
            return GateDecision(
                allowed=False,
                reason=f"Confirmation required before executing {action_name}.",
                needs_confirm=True,
                confirm_token=token,
                speaker=speaker,
            )

        logger.info("Authorized risky action=%s category=%s speaker=%s", action_name, category, speaker)
        return GateDecision(allowed=True, reason="authorized", speaker=speaker)


ACTION_GATE = ActionGate()
