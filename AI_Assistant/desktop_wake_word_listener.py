"""Desktop Continuous Wake-Word Listener for JARVIS.

Continuously listens on the system microphone for "Hey Jarvis" or "Jarvis".
When detected, records the user's speech and posts the transcript to the local
JARVIS Neural Grid Server (/api/chat).
"""

from __future__ import annotations

import json
import logging
import os
import sys
import threading
import time
import urllib.error
import urllib.request
from typing import Callable, Optional

logger = logging.getLogger("jarvis.desktop_wake_word")
logging.basicConfig(level=logging.INFO, format="%(asctime)s [%(levelname)s] %(name)s: %(message)s")


def _post_chat(server_url: str, message: str, timeout: int = 15) -> dict:
    url = server_url.rstrip("/") + "/api/chat"
    payload = json.dumps({"message": message}).encode("utf-8")
    req = urllib.request.Request(
        url,
        data=payload,
        headers={"Content-Type": "application/json"},
        method="POST",
    )
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        raw = resp.read().decode("utf-8")
    return json.loads(raw) if raw else {}


class DesktopWakeWordListener:
    """Continuous desktop microphone listener for JARVIS wake word."""

    def __init__(
        self,
        server_url: str = "http://127.0.0.1:7890",
        on_wake: Optional[Callable[[str], None]] = None,
    ) -> None:
        self.server_url = server_url
        self.on_wake = on_wake
        self._stop_event = threading.Event()
        self._thread: Optional[threading.Thread] = None

    def start(self) -> None:
        if self._thread and self._thread.is_alive():
            return
        self._stop_event.clear()
        self._thread = threading.Thread(target=self._listen_loop, daemon=True, name="jarvis-desktop-wakeword")
        self._thread.start()
        logger.info("Desktop Wake-Word Listener started (listening for 'Hey Jarvis')...")

    def stop(self) -> None:
        self._stop_event.set()
        if self._thread:
            self._thread.join(timeout=3)
        logger.info("Desktop Wake-Word Listener stopped")

    def _listen_loop(self) -> None:
        try:
            import speech_recognition as sr
        except ImportError:
            logger.warning("speech_recognition module not installed. Desktop wake-word listener disabled.")
            return

        recognizer = sr.Recognizer()
        recognizer.energy_threshold = 300
        recognizer.dynamic_energy_threshold = True

        try:
            mic = sr.Microphone()
            with mic as source:
                recognizer.adjust_for_ambient_noise(source, duration=1)
        except Exception as exc:
            logger.error("Could not access default microphone: %s", exc)
            return

        logger.info("Microphone calibrated. Listening for wake word...")

        last_interaction_time = 0.0
        ambient_window = 10.0  # Allow continuous conversation for 10 seconds without repeating wake word

        while not self._stop_event.is_set():
            try:
                with mic as source:
                    audio = recognizer.listen(source, timeout=3, phrase_time_limit=8)

                text = ""
                try:
                    text = recognizer.recognize_google(audio).strip()
                except sr.UnknownValueError:
                    continue
                except sr.RequestError as exc:
                    logger.debug("STT request error: %s", exc)
                    continue

                if not text:
                    continue

                lower_text = text.lower()
                now = time.time()
                in_ambient_conversation = (now - last_interaction_time) < ambient_window
                wake_triggered = any(w in lower_text for w in ["jarvis", "hey jarvis", "travis", "hey service"])

                if wake_triggered or in_ambient_conversation:
                    # Strip wake phrase if present
                    clean_query = text
                    for w in ["hey jarvis", "jarvis", "hey service", "travis"]:
                        if lower_text.startswith(w):
                            clean_query = text[len(w):].strip(", ").strip()
                            break

                    if not clean_query and wake_triggered:
                        clean_query = "hello"

                    # If starting a brand new conversation via wake word, verify voice signature
                    if wake_triggered and not in_ambient_conversation:
                        try:
                            import numpy as np
                            from voice_id import verify_owner_voice
                            raw_data = audio.get_raw_data(convert_rate=16000, convert_width=2)
                            audio_np = np.frombuffer(raw_data, dtype=np.int16).astype(np.float32) / 32768.0
                            auth, speaker, conf = verify_owner_voice(audio_np, sample_rate=16000)
                            if not auth:
                                logger.warning("🔒 REJECTED wake word: Speaker '%s' (conf: %.2f) does not match owner voice signature", speaker, conf)
                                continue
                            logger.info("⚡ VERIFIED WAKE WORD! Speaker: '%s' (conf: %.2f) Transcript: '%s'", speaker, conf, text)
                        except Exception as exc:
                            logger.debug("Voice signature check skipped: %s", exc)

                    if self.on_wake:
                        self.on_wake(text)

                    # Send query to JARVIS server
                    try:
                        logger.info("🎙️ Processing voice input: '%s' (ambient=%s)", clean_query, in_ambient_conversation)
                        resp = _post_chat(self.server_url, clean_query or text)
                        reply = resp.get("response", "")
                        logger.info("JARVIS Response: %s", reply)
                        last_interaction_time = time.time()
                    except Exception as exc:
                        logger.error("Failed to post chat to server: %s", exc)

            except sr.WaitTimeoutError:
                continue
            except Exception as exc:
                if not self._stop_event.is_set():
                    logger.debug("Listening loop exception: %s", exc)
                    time.sleep(1)


def main() -> None:
    server = os.getenv("JARVIS_SERVER_URL", "http://127.0.0.1:7890")
    listener = DesktopWakeWordListener(server_url=server)
    listener.start()
    try:
        while True:
            time.sleep(1)
    except KeyboardInterrupt:
        listener.stop()


if __name__ == "__main__":
    main()
