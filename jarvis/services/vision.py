"""
JARVIS Vision Service — Camera capture, OCR, QR scanning, and AI vision analysis.

Public API:
  capture_and_describe()   → str
  read_screen()            → str
  scan_qr_from_camera()    → str
  describe_image(path)     → str
  handle_vision_command(command) → str
  get_vision_capabilities() → str
"""

import base64
import io
import logging
import os
import time
from typing import Optional

logger = logging.getLogger(__name__)

_RAPIDOCR = None
_last_gemini_call = 0.0

# ── Optional dependencies ─────────────────────────────────────────────────────
try:
    import cv2
    _CV2_AVAILABLE = True
except ImportError:
    _CV2_AVAILABLE = False

try:
    from PIL import Image, ImageGrab
    _PIL_AVAILABLE = True
except ImportError:
    _PIL_AVAILABLE = False

try:
    import pytesseract
    _TESSERACT_AVAILABLE = True
except ImportError:
    _TESSERACT_AVAILABLE = False

try:
    from pyzbar import pyzbar
    _PYZBAR_AVAILABLE = True
except ImportError:
    _PYZBAR_AVAILABLE = False


def _get_rapidocr():
    global _RAPIDOCR
    if _RAPIDOCR is False:
        return None
    if _RAPIDOCR is not None:
        return _RAPIDOCR
    try:
        from rapidocr_onnxruntime import RapidOCR
        _RAPIDOCR = RapidOCR()
        return _RAPIDOCR
    except Exception:
        _RAPIDOCR = False
        return None


def _rapidocr_text(result) -> str:
    texts = []

    def _push(value):
        if isinstance(value, bytes):
            value = value.decode("utf-8", "ignore")
        if isinstance(value, str):
            value = value.strip()
            if value:
                texts.append(value)

    def _walk(node):
        if node is None:
            return
        if isinstance(node, (str, bytes)):
            _push(node)
            return
        if isinstance(node, (list, tuple)):
            if len(node) >= 2 and isinstance(node[1], (str, bytes)):
                _push(node[1])
                return
            for item in node:
                _walk(item)

    _walk(result)
    deduped, seen = [], set()
    for item in texts:
        if item not in seen:
            seen.add(item)
            deduped.append(item)
    return " ".join(deduped).strip()


# ── Camera / screen capture ───────────────────────────────────────────────────

def _capture_frame() -> Optional[bytes]:
    if not _CV2_AVAILABLE and not _PIL_AVAILABLE:
        return None
    if _CV2_AVAILABLE:
        try:
            cap = cv2.VideoCapture(0)
            if cap.isOpened():
                ret, frame = cap.read()
                cap.release()
                if ret:
                    _, buf = cv2.imencode(".jpg", frame)
                    return buf.tobytes()
            else:
                logger.warning("Camera not accessible via cv2")
        except Exception as e:
            logger.warning("cv2 camera error: %s", e)
    if _PIL_AVAILABLE:
        try:
            img = ImageGrab.grab()
            buf = io.BytesIO()
            img.save(buf, format="JPEG")
            return buf.getvalue()
        except Exception as e:
            logger.warning("Screen grab error: %s", e)
    return None


def _screen_capture(region=None) -> Optional[bytes]:
    if not _PIL_AVAILABLE:
        return None
    try:
        img = ImageGrab.grab(bbox=region)
        buf = io.BytesIO()
        img.save(buf, format="JPEG")
        return buf.getvalue()
    except Exception as e:
        logger.error("Screen capture error: %s", e)
        return None


# ── OCR ───────────────────────────────────────────────────────────────────────

def read_image_text(image_bytes: bytes) -> str:
    if not _PIL_AVAILABLE:
        return "PIL not available for image processing"
    try:
        img = Image.open(io.BytesIO(image_bytes)).convert("RGB")
    except Exception as e:
        return "Image processing error: %s" % e

    if _TESSERACT_AVAILABLE:
        try:
            text = pytesseract.image_to_string(img).strip()
            if text:
                return text
        except Exception as e:
            logger.warning("Tesseract OCR error: %s", e)

    rapidocr = _get_rapidocr()
    if rapidocr is not None:
        try:
            import numpy as np
            arr = np.array(img)
            result = rapidocr(arr)
            text = _rapidocr_text(result)
            if text:
                return text
        except Exception as e:
            logger.warning("RapidOCR error: %s", e)

    return "No text found in image. Install pytesseract+tesseract or rapidocr-onnxruntime for OCR."


def read_screen() -> str:
    data = _screen_capture()
    if not data:
        return "Screen capture failed. PIL package required."
    text = read_image_text(data)
    if len(text) > 500:
        text = text[:500] + "..."
    return "Screen text: %s" % text


def analyze_image_bytes(image_bytes: bytes, prompt: str = "", use_cloud: bool = False) -> str:
    if use_cloud:
        desc = _describe_with_gemini(image_bytes, prompt or "Describe what you see in this image concisely.")
        return desc or "Gemini couldn't describe the image. Check GEMINI_API_KEY."
    qr = _scan_qr_bytes(image_bytes)
    if qr:
        return "QR code: %s" % qr
    text = read_image_text(image_bytes)
    if text and "No text found" not in text:
        return "Text found: %s" % text[:300]
    return "No text or QR code found. Use 'analyze image' for AI description (requires GEMINI_API_KEY)."


# ── QR Code ───────────────────────────────────────────────────────────────────

def _scan_qr_bytes(image_bytes: bytes) -> str:
    if not _PYZBAR_AVAILABLE or not _PIL_AVAILABLE:
        return ""
    try:
        img = Image.open(io.BytesIO(image_bytes))
        codes = pyzbar.decode(img)
        return ", ".join(c.data.decode("utf-8") for c in codes) if codes else ""
    except Exception as e:
        logger.warning("QR decode error: %s", e)
        return ""


def scan_qr_from_camera() -> str:
    if not _PYZBAR_AVAILABLE:
        return "QR scanning unavailable. Install: pip install pyzbar"
    data = _capture_frame()
    if not data:
        return "Camera not available. Install opencv-python or ensure webcam is connected."
    qr = _scan_qr_bytes(data)
    return ("QR code: %s" % qr) if qr else "No QR code detected. Hold it closer to the camera."


def scan_qr_from_screen() -> str:
    if not _PYZBAR_AVAILABLE:
        return "QR scanning unavailable. Install: pip install pyzbar"
    data = _screen_capture()
    if not data:
        return "Screen capture failed."
    qr = _scan_qr_bytes(data)
    return ("QR code: %s" % qr) if qr else "No QR code found on screen."


# ── Gemini Vision ─────────────────────────────────────────────────────────────

def _describe_with_gemini(image_bytes: bytes, prompt: str = "Describe what you see in this image concisely.") -> Optional[str]:
    global _last_gemini_call
    try:
        from jarvis.core.rate_guard import can_call
        allowed, reason = can_call("gemini")
        if not allowed:
            logger.warning("Gemini vision blocked: %s", reason)
            return None
    except ImportError:
        pass

    cooldown = int(os.getenv("GEMINI_VISION_COOLDOWN", "10"))
    now = time.time()
    if now - _last_gemini_call < cooldown:
        return None

    try:
        import google.genai as genai
        key = os.getenv("GEMINI_API_KEY", "")
        if not key:
            return None
        _last_gemini_call = now
        client = genai.Client(api_key=key)
        b64 = base64.b64encode(image_bytes).decode()
        response = client.models.generate_content(
            model="gemini-1.5-flash",
            contents=[{"role": "user", "parts": [
                {"inline_data": {"mime_type": "image/jpeg", "data": b64}},
                {"text": prompt + " (Be concise - 1-2 sentences)"}
            ]}]
        )
        try:
            from jarvis.core.rate_guard import record_call
            record_call("gemini")
        except ImportError:
            pass
        return response.text.strip() if response.text else None
    except Exception as e:
        logger.warning("Gemini Vision error: %s", e)
        return None


# ── Public API ────────────────────────────────────────────────────────────────

def capture_and_describe(use_cloud: bool = False) -> str:
    data = _capture_frame()
    if not data:
        return "Camera not available. Make sure a webcam is connected or install opencv-python."
    return analyze_image_bytes(data, "What do you see? Be concise, 2-3 sentences.", use_cloud=use_cloud)


def describe_image(path: str, use_cloud: bool = False) -> str:
    if not os.path.exists(path):
        return "File not found: %s" % path
    try:
        with open(path, "rb") as f:
            data = f.read()
        return analyze_image_bytes(data, use_cloud=use_cloud)
    except Exception as e:
        return "Could not read image: %s" % e


def read_screen_and_describe(use_cloud: bool = False) -> str:
    data = _screen_capture()
    if not data:
        return "Screen capture failed. Install Pillow package."
    if use_cloud:
        desc = _describe_with_gemini(data, "What is on this screen? Summarize briefly.")
        if desc:
            return desc
    return read_image_text(data)


def handle_vision_command(command: str) -> str:
    cmd = command.lower().strip()
    explicit_cloud = any(w in cmd for w in ("analyze", "gemini", "detailed", "full detail"))

    if any(w in cmd for w in ("what's in front", "what do you see", "look", "camera", "see")):
        return capture_and_describe(use_cloud=explicit_cloud)
    if any(w in cmd for w in ("read screen", "what's on screen", "ocr screen", "screen text")):
        return read_screen_and_describe(use_cloud=explicit_cloud)
    if any(w in cmd for w in ("read text", "ocr", "extract text")):
        return read_screen() if "screen" in cmd else capture_and_describe(use_cloud=explicit_cloud)
    if "qr" in cmd:
        return scan_qr_from_screen() if "screen" in cmd else scan_qr_from_camera()
    if "describe" in cmd:
        import re
        m = re.search(r"describe (.+)", cmd)
        if m:
            return describe_image(m.group(1).strip(), use_cloud=explicit_cloud)
        return capture_and_describe(use_cloud=explicit_cloud)
    return "Vision commands: 'what do you see', 'read screen', 'scan QR', 'describe [image path]'"


def get_vision_capabilities() -> str:
    caps = []
    if _CV2_AVAILABLE:
        caps.append("📹 Camera capture (opencv)")
    elif _PIL_AVAILABLE:
        caps.append("📹 Screen capture (PIL)")
    if _TESSERACT_AVAILABLE:
        caps.append("📝 OCR (Tesseract)")
    elif _get_rapidocr():
        caps.append("📝 OCR (RapidOCR)")
    if _PYZBAR_AVAILABLE:
        caps.append("📱 QR scanning")
    if os.getenv("GEMINI_API_KEY"):
        caps.append("🤖 AI Vision (Gemini)")
    if not caps:
        return "Vision features unavailable. Install: pip install opencv-python pillow pytesseract pyzbar"
    return "Available vision capabilities:\n" + "\n".join("• %s" % c for c in caps)
