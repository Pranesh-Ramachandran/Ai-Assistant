"""
JARVIS Screen Controller — safe PyAutoGUI wrapper for mouse, keyboard,
and screen interaction. All actions require voice-gate clearance from
screen_auth.py before being called.

Public API:
    click(x, y, button="left")
    double_click(x, y)
    right_click(x, y)
    type_text(text, interval=0.05)
    press_key(key)
    hotkey(*keys)
    scroll(direction, amount=3)
    drag(x1, y1, x2, y2, duration=0.5)
    find_and_click(description) → str
    move_to(x, y)
    get_screen_size() → (w, h)
"""
from __future__ import annotations

import logging
import time
import threading
from typing import Optional, Tuple

logger = logging.getLogger(__name__)

# ── Safety config ─────────────────────────────────────────────────────────────
RATE_LIMIT_ACTIONS = 12        # max actions per window
RATE_LIMIT_WINDOW  = 30        # seconds
MOVE_DURATION      = 0.25      # seconds to animate mouse movement
TYPE_INTERVAL      = 0.04      # seconds between keystrokes (human-like)

_action_times: list = []
_rate_lock = threading.Lock()


def _check_rate_limit():
    """Raise RuntimeError if too many actions in the rate window."""
    now = time.monotonic()
    with _rate_lock:
        # Drop old entries
        _action_times[:] = [t for t in _action_times if now - t < RATE_LIMIT_WINDOW]
        if len(_action_times) >= RATE_LIMIT_ACTIONS:
            raise RuntimeError(
                f"Screen control rate limit: max {RATE_LIMIT_ACTIONS} actions "
                f"per {RATE_LIMIT_WINDOW}s. Please wait a moment."
            )
        _action_times.append(now)


def _bounds_check(x: int, y: int) -> Tuple[int, int]:
    """Clamp coordinates to screen bounds."""
    try:
        import pyautogui
        sw, sh = pyautogui.size()
    except Exception:
        sw, sh = 1920, 1080
    x = max(1, min(x, sw - 1))
    y = max(1, min(y, sh - 1))
    return x, y


def _init_pyautogui():
    import pyautogui
    pyautogui.FAILSAFE = True    # move mouse to top-left corner to abort
    pyautogui.PAUSE   = 0.05     # small pause between calls
    return pyautogui


# ── Mouse actions ─────────────────────────────────────────────────────────────

def click(x: int, y: int, button: str = "left") -> str:
    """Click at screen position (x, y)."""
    _check_rate_limit()
    x, y = _bounds_check(x, y)
    ag = _init_pyautogui()
    ag.moveTo(x, y, duration=MOVE_DURATION)
    ag.click(x, y, button=button)
    logger.info("click %s @ (%d, %d)", button, x, y)
    return f"Clicked at ({x}, {y})."


def double_click(x: int, y: int) -> str:
    """Double-click at screen position (x, y)."""
    _check_rate_limit()
    x, y = _bounds_check(x, y)
    ag = _init_pyautogui()
    ag.moveTo(x, y, duration=MOVE_DURATION)
    ag.doubleClick(x, y)
    logger.info("double_click @ (%d, %d)", x, y)
    return f"Double-clicked at ({x}, {y})."


def right_click(x: int, y: int) -> str:
    """Right-click at screen position (x, y)."""
    _check_rate_limit()
    x, y = _bounds_check(x, y)
    ag = _init_pyautogui()
    ag.moveTo(x, y, duration=MOVE_DURATION)
    ag.rightClick(x, y)
    logger.info("right_click @ (%d, %d)", x, y)
    return f"Right-clicked at ({x}, {y})."


def move_to(x: int, y: int) -> str:
    """Move mouse to position without clicking."""
    x, y = _bounds_check(x, y)
    ag = _init_pyautogui()
    ag.moveTo(x, y, duration=MOVE_DURATION)
    return f"Mouse moved to ({x}, {y})."


def drag(x1: int, y1: int, x2: int, y2: int, duration: float = 0.5) -> str:
    """Click and drag from (x1,y1) to (x2,y2)."""
    _check_rate_limit()
    x1, y1 = _bounds_check(x1, y1)
    x2, y2 = _bounds_check(x2, y2)
    ag = _init_pyautogui()
    ag.moveTo(x1, y1, duration=MOVE_DURATION)
    ag.dragTo(x2, y2, duration=duration, button="left")
    logger.info("drag (%d,%d) → (%d,%d)", x1, y1, x2, y2)
    return f"Dragged from ({x1}, {y1}) to ({x2}, {y2})."


# ── Keyboard actions ──────────────────────────────────────────────────────────

# Keys blocked from voice automation (too dangerous)
_BLOCKED_KEYS = {"delete", "f4", "alt+f4", "win", "win+d", "ctrl+alt+delete"}


def type_text(text: str, interval: float = TYPE_INTERVAL) -> str:
    """Type text with human-like keystroke intervals."""
    _check_rate_limit()
    if len(text) > 500:
        return "Text too long (max 500 chars for safety)."
    ag = _init_pyautogui()
    ag.typewrite(text, interval=interval)
    logger.info("type_text: %d chars", len(text))
    return f"Typed: '{text[:60]}{'...' if len(text) > 60 else ''}'."


def press_key(key: str) -> str:
    """Press a keyboard key or shortcut. e.g. 'enter', 'escape', 'ctrl+c'."""
    _check_rate_limit()
    key_lower = key.lower().strip()
    if key_lower in _BLOCKED_KEYS:
        return f"Key '{key}' is blocked for safety. Use the keyboard directly."
    ag = _init_pyautogui()
    if "+" in key:
        parts = [p.strip() for p in key.split("+")]
        ag.hotkey(*parts)
        logger.info("hotkey: %s", key)
        return f"Pressed hotkey: {key}."
    else:
        ag.press(key_lower)
        logger.info("press_key: %s", key)
        return f"Pressed key: {key}."


def hotkey(*keys: str) -> str:
    """Press a combination of keys simultaneously."""
    _check_rate_limit()
    combo = "+".join(keys)
    if combo.lower() in _BLOCKED_KEYS:
        return f"Hotkey '{combo}' is blocked for safety."
    ag = _init_pyautogui()
    ag.hotkey(*keys)
    logger.info("hotkey: %s", combo)
    return f"Pressed: {combo}."


# ── Scroll ────────────────────────────────────────────────────────────────────

def scroll(direction: str = "down", amount: int = 3) -> str:
    """Scroll the screen. direction: 'up' or 'down'. amount: 1-20."""
    _check_rate_limit()
    amount = max(1, min(amount, 20))
    clicks = amount if direction.lower() == "up" else -amount
    ag = _init_pyautogui()
    ag.scroll(clicks)
    logger.info("scroll %s %d", direction, amount)
    return f"Scrolled {direction} {amount} steps."


# ── Find and click ────────────────────────────────────────────────────────────

def find_and_click(description: str, button: str = "left") -> str:
    """
    Use Vision AI to locate a UI element by description, then click it.
    e.g. find_and_click("the OK button")
    """
    from screen_vision import find_element, describe_screen

    logger.info("find_and_click: '%s'", description)
    coords = find_element(description)

    if coords is None:
        # Give context: describe what IS on screen
        visible = describe_screen()
        return (
            f"Could not find '{description}' on screen. "
            f"Currently visible: {visible[:200]}"
        )

    x, y = coords
    return click(x, y, button=button)


# ── Utility ───────────────────────────────────────────────────────────────────

def get_screen_size() -> Tuple[int, int]:
    """Return (width, height) of the primary screen."""
    try:
        import pyautogui
        return pyautogui.size()
    except Exception:
        return 1920, 1080


def execute_plan(plan: dict) -> str:
    """
    Execute an action plan dict returned by screen_vision.plan_action_from_command().
    Returns a human-readable result string.
    """
    action = (plan.get("action") or "describe").lower()
    target = plan.get("target")
    coords = plan.get("coords")
    text   = plan.get("text")
    key    = plan.get("key")
    direction = plan.get("direction", "down")
    amount    = int(plan.get("amount") or 3)

    try:
        if action in ("click", "left_click"):
            if coords:
                return click(coords[0], coords[1])
            elif target:
                return find_and_click(target)
            return "No target or coordinates specified for click."

        elif action == "double_click":
            if coords:
                return double_click(coords[0], coords[1])
            elif target:
                coords = __import__("screen_vision").find_element(target)
                if coords:
                    return double_click(coords[0], coords[1])
            return "Could not find target for double-click."

        elif action == "right_click":
            if coords:
                return right_click(coords[0], coords[1])
            elif target:
                coords = __import__("screen_vision").find_element(target)
                if coords:
                    return right_click(coords[0], coords[1])
            return "Could not find target for right-click."

        elif action == "type":
            if text:
                return type_text(text)
            return "No text specified to type."

        elif action == "press_key":
            if key:
                return press_key(key)
            return "No key specified."

        elif action == "scroll":
            return scroll(direction or "down", amount)

        elif action == "describe":
            from screen_vision import describe_screen
            return describe_screen()

        elif action == "read":
            from screen_vision import read_screen_text
            return read_screen_text()

        else:
            return f"Unknown action '{action}'."

    except RuntimeError as e:
        return str(e)
    except Exception as e:
        logger.error("execute_plan failed: %s", e)
        return f"Action failed: {e}"
