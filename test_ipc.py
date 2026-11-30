"""
Unit tests for JARVIS Named Pipe IPC module (jarvis/core/ipc.py).
"""

import time
import pytest
from jarvis.core.ipc import NamedPipeIPCServer, NamedPipeIPCClient


def test_ipc_communication():
    pipe_name = r"\\.\pipe\jarvis_test_ipc_pipe_123"
    
    def custom_handler(payload):
        if payload.get("action") == "ping":
            return {"status": "pong", "echo": payload.get("msg")}
        return {"error": "unknown action"}

    server = NamedPipeIPCServer(pipe_address=pipe_name, handler=custom_handler)
    server.start()
    time.sleep(0.3)

    try:
        client = NamedPipeIPCClient(pipe_address=pipe_name)
        res = client.send({"action": "ping", "msg": "hello pipe"})
        assert res.get("status") == "pong"
        assert res.get("echo") == "hello pipe"
    finally:
        server.stop()
