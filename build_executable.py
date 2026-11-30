"""
Automated PyInstaller Build Script for JARVIS Local Desktop Executable.
Compiles run_jarvis.py into a standalone JARVIS.exe binary.

Usage:
  python build_executable.py
"""

import os
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent

def build():
    print("=" * 60)
    print("JARVIS Local Standalone Executable Builder (PyInstaller)")
    print("=" * 60)

    try:
        import PyInstaller
    except ImportError:
        print("[Build] Installing PyInstaller...")
        subprocess.check_call([sys.executable, "-m", "pip", "install", "pyinstaller"])

    cmd = [
        sys.executable, "-m", "PyInstaller",
        "--name=JARVIS",
        "--onefile",
        "--clean",
        f"--paths={ROOT}",
        f"--paths={ROOT / 'AI_Assistant'}",
        f"--paths={ROOT / 'jarvis'}",
        "--add-data", f"{ROOT / 'data'};data",
        "run_jarvis.py"
    ]

    print(f"[Build] Executing: {' '.join(cmd)}")
    subprocess.check_call(cmd, cwd=str(ROOT))
    print("=" * 60)
    print("Build complete! Executable located at: dist/JARVIS.exe")
    print("=" * 60)

if __name__ == "__main__":
    build()
