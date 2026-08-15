"""
JARVIS Named Pipe IPC Module — Secure Local Inter-Process Communication.

Allows desktop applications and local client GUIs to communicate with the JARVIS AI Engine
over local OS kernel memory (Windows Named Pipes: \\\\.\\pipe\\jarvis_ipc) without opening network ports.
"""

from __future__ import annotations

import json
import logging
import os
import platform
import threading
import time
from multiprocessing.connection import Listener, Client
from pathlib import Path
from typing import Any, Callable, Optional

logger = logging.getLogger("jarvis.ipc")

PIPE_NAME = os.getenv("JARVIS_IPC_PIPE", r"\\.\pipe\jarvis_ipc")
_IS_WINDOWS = platform.system() == "Windows"


class NamedPipeIPCServer:
    """Thread-safe Windows Named Pipe IPC Server for JARVIS."""

    def __init__(self, pipe_address: str = PIPE_NAME, handler: Optional[Callable[[dict], dict]] = None):
        self.pipe_address = pipe_address
        self.handler = handler or self._default_handler
        self._running = False
        self._listener: Optional[Listener] = None
        self._thread: Optional[threading.Thread] = None

    def start(self) -> None:
        """Start the Named Pipe IPC server background thread."""
        if self._running:
            return
        self._running = True
        self._thread = threading.Thread(target=self._listen_loop, daemon=True, name="JarvisIPCListener")
        self._thread.start()
        logger.info("Named Pipe IPC Server started at %s", self.pipe_address)

    def stop(self) -> None:
        """Stop the IPC server."""
        self._running = False
        if self._listener:
            try:
                self._listener.close()
            except Exception:
                pass
        logger.info("Named Pipe IPC Server stopped")

    def _listen_loop(self) -> None:
        family = "AF_PIPE" if _IS_WINDOWS else "AF_UNIX"
        addr = self.pipe_address if _IS_WINDOWS else "/tmp/jarvis_ipc.sock"

        if not _IS_WINDOWS and os.path.exists(addr):
            try:
                os.unlink(addr)
            except OSError:
                pass

        try:
            self._listener = Listener(addr, family=family)
        except Exception as e:
            logger.error("Failed to create IPC Listener on %s: %s", addr, e)
            self._running = False
            return

        while self._running:
            try:
                conn = self._listener.accept()
                threading.Thread(target=self._handle_client, args=(conn,), daemon=True).start()
            except Exception as e:
                if not self._running:
                    break
                logger.debug("IPC Listener accept error: %s", e)
                time.sleep(0.1)

    def _handle_client(self, conn) -> None:
        try:
            while self._running:
                try:
                    payload = conn.recv()
                except (EOFError, ConnectionResetError, OSError):
                    break

                if not isinstance(payload, dict):
                    conn.send({"error": "invalid payload, expected json object"})
                    continue

                response = self.handler(payload)
                conn.send(response)
        except Exception as e:
            logger.debug("IPC client handler error: %s", e)
        finally:
            try:
                conn.close()
            except Exception:
                pass

    def _default_handler(self, payload: dict) -> dict:
        """Default route dispatcher to JARVIS AI Brain."""
        action = payload.get("action", "chat")
        
        if action == "chat":
            message = (payload.get("message") or "").strip()
            if not message:
                return {"error": "empty message"}
            
            try:
                from jarvis.core.ai_brain import ask
                reply = ask(message)
                return {"success": True, "reply": reply}
            except Exception as e:
                return {"error": f"Brain processing error: {e}"}

        elif action == "status":
            try:
                from jarvis.core.ai_brain import get_status
                return {"success": True, "status": get_status()}
            except Exception as e:
                return {"error": str(e)}

        elif action == "clear":
            try:
                from jarvis.core.ai_brain import clear_memory
                clear_memory()
                return {"success": True, "message": "Memory cleared"}
            except Exception as e:
                return {"error": str(e)}

        return {"error": f"Unknown IPC action '{action}'"}


class NamedPipeIPCClient:
    """Client helper for communicating with the local JARVIS Named Pipe IPC server."""

    def __init__(self, pipe_address: str = PIPE_NAME):
        self.pipe_address = pipe_address
        self.family = "AF_PIPE" if _IS_WINDOWS else "AF_UNIX"
        if not _IS_WINDOWS:
            self.pipe_address = "/tmp/jarvis_ipc.sock"

    def send(self, payload: dict, timeout: float = 10.0) -> dict:
        """Send a single payload and receive the response."""
        try:
            client = Client(self.pipe_address, family=self.family)
            client.send(payload)
            response = client.recv()
            client.close()
            return response
        except Exception as e:
            return {"error": f"IPC Connection failed: {e}"}


def start_ipc_server() -> NamedPipeIPCServer:
    server = NamedPipeIPCServer()
    server.start()
    return server
