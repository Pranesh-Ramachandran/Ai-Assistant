"""
JARVIS Screen Vision — captures the screen and uses Gemini Vision AI
to understand what's visible and locate UI elements by description.

Public API:
    capture_screen()                     → (PIL.Image, str)  image + base64
    describe_screen()                    → str
    find_element(description)            → (x, y) | None
    read_screen_text()                   → str  (OCR fallback)
    screenshot_base64()                  → str  (for API responses)
"""
from __future__ import annotations

import base64
import io
import json
import logging
import os
import re
import time
from typing import Optional, Tuple

logger = logging.getLogger(__name__)

# ── Screenshot ────────────────────────────────────────────────────────────────

def capture_screen(region: Optional[Tuple[int, int, int, int]] = None):
    """
    Take a screenshot.
    region = (x, y, width, height) or None for full screen.
    Returns (PIL.Image, base64_str).
    """
    try:
        import pyautogui
        from PIL import Image  # type: ignore

        if region:
            img = pyautogui.screenshot(region=region)
        else:
            img = pyautogui.screenshot()

        buf = io.BytesIO()
        img.save(buf, format="PNG")
        b64 = base64.b64encode(buf.getvalue()).decode()
        return img, b64
    except Exception as e:
        logger.error("capture_screen failed: %s", e)
        return None, ""


def screenshot_base64() -> str:
    """Return a base64-encoded PNG of the current screen."""
    _, b64 = capture_screen()
    return b64


# ── Gemini Vision helpers ─────────────────────────────────────────────────────

def _gemini_vision_request(prompt: str, image_b64: str) -> str:
    """Send an image + prompt to Gemini Vision and return the text response."""
    import google.generativeai as genai  # type: ignore

    api_key = os.getenv("GEMINI_API_KEY") or os.getenv("GOOGLE_API_KEY", "")
    if not api_key:
        return ""

    genai.configure(api_key=api_key)
    model = genai.GenerativeModel("gemini-1.5-flash")

    import PIL.Image  # type: ignore
    img_bytes = base64.b64decode(image_b64)
    img = PIL.Image.open(io.BytesIO(img_bytes))

    response = model.generate_content([prompt, img])
    return response.text.strip()


# ── Screen description ────────────────────────────────────────────────────────

def describe_screen() -> str:
    """
    Capture the screen and ask Gemini to describe what's visible.
    Falls back to OCR if Gemini is unavailable.
    """
    _, b64 = capture_screen()
    if not b64:
        return "Could not capture screen."

    prompt = (
        "You are JARVIS, an AI assistant. Describe what is currently visible on this screen "
        "in 2-3 sentences. Include: the active application, any prominent buttons or menus, "
        "and any important text content. Be concise and factual."
    )

    try:
        desc = _gemini_vision_request(prompt, b64)
        if desc:
            return desc
    except Exception as e:
        logger.warning("Gemini vision failed, falling back to OCR: %s", e)

    return read_screen_text()


# ── Element location ──────────────────────────────────────────────────────────

_COORD_PATTERNS = [
    # "at coordinates (450, 320)"
    r"\((\d+)\s*,\s*(\d+)\)",
    # "at x=450, y=320"
    r"x\s*[=:]\s*(\d+)[,\s]+y\s*[=:]\s*(\d+)",
    # "450, 320" standalone
    r"\b(\d{2,4})\s*,\s*(\d{2,4})\b",
]


def _parse_coords(text: str) -> Optional[Tuple[int, int]]:
    """Extract (x, y) from Gemini's textual response."""
    for pattern in _COORD_PATTERNS:
        m = re.search(pattern, text, re.IGNORECASE)
        if m:
            x, y = int(m.group(1)), int(m.group(2))
            # Sanity: must be plausible screen coords
            if 0 < x < 7680 and 0 < y < 4320:
                return x, y
    return None


def find_element(description: str) -> Optional[Tuple[int, int]]:
    """
    Find the screen coordinates of a UI element described in natural language.
    e.g. find_element("the Submit button") → (450, 320)
    Returns None if not found.
    """
    img, b64 = capture_screen()
    if not b64:
        return None

    try:
        import pyautogui
        sw, sh = pyautogui.size()
    except Exception:
        sw, sh = 1920, 1080

    prompt = (
        f"This is a screenshot of a computer screen at resolution {sw}x{sh}. "
        f"Locate this UI element: '{description}'. "
        f"Reply with ONLY the pixel coordinates of its center, like: (x, y). "
        f"If you cannot find the element, reply with: NOT_FOUND. "
        f"Do not include any other text."
    )

    try:
        response = _gemini_vision_request(prompt, b64)
        logger.debug("find_element vision response: %s", response)

        if "NOT_FOUND" in response.upper() or not response:
            # Try a second pass with more context
            prompt2 = (
                f"Look at this screenshot carefully. I need to find: '{description}'. "
                f"It could be a button, link, icon, menu item, or text field. "
                f"What are the approximate pixel coordinates (x, y) of its center? "
                f"Screen resolution: {sw}x{sh}. Reply only with coordinates like (x, y) "
                f"or NOT_FOUND."
            )
            response = _gemini_vision_request(prompt2, b64)

        coords = _parse_coords(response)
        if coords:
            logger.info("find_element '%s' → %s", description, coords)
        else:
            logger.info("find_element '%s' → not found (response: %s)", description, response)
        return coords

    except Exception as e:
        logger.error("find_element failed: %s", e)
        return None


# ── OCR fallback ──────────────────────────────────────────────────────────────

def read_screen_text() -> str:
    """OCR the current screen using pytesseract or RapidOCR."""
    _, b64 = capture_screen()
    if not b64:
        return "Could not capture screen."

    img_bytes = base64.b64decode(b64)

    # Try pytesseract first
    try:
        import pytesseract  # type: ignore
        from PIL import Image
        img = Image.open(io.BytesIO(img_bytes))
        text = pytesseract.image_to_string(img).strip()
        if text:
            return f"Screen text: {text[:600]}{'...' if len(text) > 600 else ''}"
    except ImportError:
        pass
    except Exception as e:
        logger.warning("pytesseract failed: %s", e)

    # Try RapidOCR
    try:
        from rapidocr_onnxruntime import RapidOCR  # type: ignore
        import numpy as np
        from PIL import Image
        img = Image.open(io.BytesIO(img_bytes)).convert("RGB")
        ocr = RapidOCR()
        result, _ = ocr(np.array(img))
        if result:
            texts = [r[1] for r in result if r and len(r) > 1]
            return "Screen text: " + " ".join(texts)[:600]
    except ImportError:
        pass
    except Exception as e:
        logger.warning("RapidOCR failed: %s", e)

    return "Screen text extraction unavailable. Install pytesseract or rapidocr-onnxruntime."


# ── Context-aware action planning ─────────────────────────────────────────────

def plan_action_from_command(command: str) -> dict:
    """
    Given a natural-language screen command, use Gemini Vision to decide
    what action to take and where.

    Returns:
        {
          "action": "click" | "type" | "scroll" | "press_key" | "describe" | "read",
          "target": str | None,       # element description for click
          "text": str | None,         # text for type action
          "key": str | None,          # key for press_key
          "direction": str | None,    # "up"/"down" for scroll
          "amount": int | None,       # scroll amount
          "coords": (x, y) | None,   # pre-resolved if possible
          "explanation": str,
        }
    """
    _, b64 = capture_screen()
    if not b64:
        return {"action": "describe", "explanation": "Could not capture screen.", "target": None,
                "text": None, "key": None, "direction": None, "amount": None, "coords": None}

    prompt = (
        f"You are JARVIS controlling a computer screen. The user said: '{command}'\n\n"
        f"Look at this screenshot and determine what action to take. "
        f"Reply with ONLY a JSON object (no markdown) like:\n"
        f'{{"action": "click", "target": "Submit button", "coords": [450, 320], '
        f'"text": null, "key": null, "direction": null, "amount": null, '
        f'"explanation": "Clicking the Submit button at bottom of form"}}\n\n'
        f"Actions: click, double_click, right_click, type, press_key, scroll, describe, read\n"
        f"For click actions, include approximate pixel coords if visible.\n"
        f"For type: set text field. For press_key: set key (enter, escape, ctrl+c, etc).\n"
        f"For scroll: set direction (up/down) and amount (1-10)."
    )

    try:
        response = _gemini_vision_request(prompt, b64)
        # Strip markdown code fences if present
        clean = re.sub(r"```(?:json)?", "", response).strip().strip("`").strip()
        data = json.loads(clean)

        # Normalize coords
        if "coords" in data and isinstance(data["coords"], list) and len(data["coords"]) == 2:
            data["coords"] = tuple(data["coords"])
        else:
            data["coords"] = None

        # Fill missing keys
        for k in ("target", "text", "key", "direction", "amount", "explanation"):
            data.setdefault(k, None)

        return data
    except Exception as e:
        logger.error("plan_action_from_command failed: %s", e)
        return {
            "action": "describe",
            "target": None,
            "text": None,
            "key": None,
            "direction": None,
            "amount": None,
            "coords": None,
            "explanation": f"Could not parse action plan: {e}",
        }
