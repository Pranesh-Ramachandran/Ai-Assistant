"""
JARVIS AI Assistant — Unified Entry Point.

Runs the system in voice mode, text mode, web server, or background Neural Grid API server.

Usage:
  python run_jarvis.py              # Launch interactive voice assistant
  python run_jarvis.py --text       # Launch CLI text mode
  python run_jarvis.py --web        # Launch Flask Web Interface (Port 5000)
  python run_jarvis.py --grid       # Launch Neural Grid Server (Port 7890)
  python run_jarvis.py --doctor     # Run environment and API health check
"""

from __future__ import annotations

import argparse
import os
import sys
from pathlib import Path

# Set up module paths
ROOT = Path(__file__).resolve().parent
AI_ASSISTANT = ROOT / "AI_Assistant"

if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))
if str(AI_ASSISTANT) not in sys.path:
    sys.path.insert(0, str(AI_ASSISTANT))

# Load .env configuration
def _bootstrap_env():
    env_paths = [ROOT / ".env", AI_ASSISTANT / "jarvis.env"]
    try:
        from dotenv import load_dotenv
        for ep in env_paths:
            if ep.exists():
                load_dotenv(str(ep), override=False)
    except ImportError:
        for ep in env_paths:
            if ep.exists():
                with open(ep, encoding="utf-8", errors="ignore") as f:
                    for line in f:
                        line = line.strip()
                        if line and not line.startswith("#") and "=" in line:
                            k, v = line.split("=", 1)
                            os.environ.setdefault(k.strip(), v.strip().strip("'\""))

_bootstrap_env()


def run_doctor() -> int:
    print("=" * 60)
    print("JARVIS System Doctor & Environment Check")
    print("=" * 60)
    
    # Check Python version
    print(f"Python Version: {sys.version.split()[0]}")
    
    # Check environment variables
    groq_key = os.getenv("GROQ_API_KEY", "").strip()
    gemini_key = (os.getenv("GEMINI_API_KEY", "") or os.getenv("GOOGLE_API_KEY", "")).strip()
    openrouter_key = os.getenv("OPENROUTER_API_KEY", "").strip()
    print(f"GROQ_API_KEY:       {'Configured' if groq_key else 'Missing'}")
    print(f"GEMINI/GOOGLE_KEY:  {'Configured' if gemini_key else 'Missing'}")
    print(f"OPENROUTER_API_KEY: {'Configured' if openrouter_key else 'Missing'}")

    # Check key dependencies
    dependencies = [
        ("requests", "HTTP Client"),
        ("speech_recognition", "Speech Recognition"),
        ("pyttsx3", "Offline TTS"),
        ("edge_tts", "HQ Edge TTS"),
        ("PyPDF2", "PDF Processing"),
        ("pytesseract", "OCR Engine"),
        ("librosa", "Audio Processing"),
        ("cryptography", "Secure Encryption"),
    ]
    
    print("\nDependency Check:")
    for mod_name, label in dependencies:
        try:
            __import__(mod_name)
            print(f"  [✓] {label} ({mod_name})")
        except ImportError:
            print(f"  [✗] {label} ({mod_name}) — Not installed")
            
    print("=" * 60)
    return 0


def main():
    parser = argparse.ArgumentParser(description="JARVIS AI Assistant Unified Runner")
    parser.add_argument("--text", action="store_true", help="Start in CLI text mode")
    parser.add_argument("--web", action="store_true", help="Start Flask Web Interface (Port 5000)")
    parser.add_argument("--grid", action="store_true", help="Start Neural Grid API Server (Port 7890)")
    parser.add_argument("--all", "--dashboard", dest="all", action="store_true", help="Launch Neural Grid API + Web Dashboard & auto-open browser")
    parser.add_argument("--wake-word", action="store_true", help="Start continuous desktop 'Hey Jarvis' wake word listener")
    parser.add_argument("--ipc", "--standalone", dest="ipc", action="store_true", help="Start secure zero-network local Named Pipe IPC server (\\\\.\\pipe\\jarvis_ipc)")
    parser.add_argument("--doctor", action="store_true", help="Run system doctor health check")
    args = parser.parse_args()

    if args.doctor:
        sys.exit(run_doctor())

    if args.ipc:
        import time
        print("=" * 60)
        print("  JARVIS AI Assistant — Secure Local Desktop Standalone Mode")
        print("=" * 60)
        print("[JARVIS] Starting Windows Named Pipe IPC at \\\\.\\pipe\\jarvis_ipc...")
        from jarvis.core.ipc import start_ipc_server
        ipc_server = start_ipc_server()
        print("[JARVIS] Standalone local engine running. Zero network ports opened.")
        try:
            while True:
                time.sleep(1)
        except KeyboardInterrupt:
            print("\n[JARVIS] Stopping IPC server...")
            ipc_server.stop()
        sys.exit(0)

    if args.wake_word:
        print("[JARVIS] Starting Continuous Desktop 'Hey Jarvis' Wake-Word Listener...")
        try:
            from desktop_wake_word_listener import DesktopWakeWordListener
            listener = DesktopWakeWordListener()
            listener.start()
        except Exception as exc:
            print(f"[JARVIS] Wake-word listener failed to start: {exc}")

    if args.all:
        import threading
        import time
        import webbrowser

        print("=" * 60)
        print("  JARVIS AI Assistant — Launching Complete Dashboard")
        print("=" * 60)
        print("[JARVIS] Starting Neural Grid Server on http://127.0.0.1:7890...")

        try:
            from desktop_wake_word_listener import DesktopWakeWordListener
            listener = DesktopWakeWordListener()
            listener.start()
        except Exception as exc:
            print(f"[JARVIS] Wake-word listener notice: {exc}")

        import jarvis_grid_server as server
        BoundedThreadingHTTPServer = getattr(server, "BoundedThreadingHTTPServer", server.ThreadedHTTPServer)
        METRICS = getattr(server, "METRICS", {})

        workers = getattr(getattr(server, "CONFIG", None), "max_workers", getattr(server, "MAX_WORKERS", 16))
        httpd = BoundedThreadingHTTPServer(
            (server.HOST, server.PORT),
            server.JarvisHandler,
            max_workers=workers,
            metrics=METRICS,
        )

        def _open_browser():
            time.sleep(1.2)
            print("[JARVIS] Opening Dashboard in browser: http://127.0.0.1:7890...")
            webbrowser.open("http://127.0.0.1:7890")

        threading.Thread(target=_open_browser, daemon=True).start()

        try:
            httpd.serve_forever()
        except KeyboardInterrupt:
            print("\n[JARVIS] Shutting down server...")
            httpd.shutdown()
        sys.exit(0)

    if args.grid:
        print("[JARVIS] Launching Neural Grid API Server on port 7890...")
        import jarvis_grid_server as server
        BoundedThreadingHTTPServer = getattr(server, "BoundedThreadingHTTPServer", server.ThreadedHTTPServer)
        METRICS = getattr(server, "METRICS", {})
        
        workers = getattr(getattr(server, "CONFIG", None), "max_workers", getattr(server, "MAX_WORKERS", 16))
        httpd = BoundedThreadingHTTPServer(
            (server.HOST, server.PORT),
            server.JarvisHandler,
            max_workers=workers,
            metrics=METRICS,
        )
        print(f"[JARVIS] Server listening at http://{server.HOST}:{server.PORT}")
        try:
            httpd.serve_forever()
        except KeyboardInterrupt:
            print("\n[JARVIS] Shutting down server...")
            httpd.shutdown()
        sys.exit(0)

    if args.web or args.text:
        from jarvis.main import main as jarvis_main
        sys.exit(jarvis_main())

    # Default: launch modular voice assistant
    from jarvis.main import main as jarvis_main
    sys.exit(jarvis_main())


if __name__ == "__main__":
    main()
