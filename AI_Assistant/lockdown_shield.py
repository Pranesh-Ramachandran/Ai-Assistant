"""
JARVIS Laptop Emergency Lockdown Shield
=======================================
Fullscreen, always-on-top security shield displayed on Windows during an
active JARVIS Emergency Lockdown.

Security Enforcement:
  - Anti-Tamper Watchdog: If focus is lost (e.g. Ctrl+Alt+Del, Alt+Tab, Win+D)
    or Task Manager (taskmgr.exe) is detected, immediately calls LockWorkStation()
    every 3 seconds so nobody can bypass the shield.
  - Idle Auto-Relock: If unlocked at Windows login without entering the recovery
    code within 15 seconds, automatically re-locks Windows. Typing in the code
    box resets the timer so the owner can unlock using only the laptop if needed.
  - Remote Biometric Unlock: Polls /api/emergency status every 600ms and unlocks
    the instant the owner verifies fingerprint on their Nothing Phone (2).
"""

from __future__ import annotations

import ctypes
import subprocess
import sys
import time
import tkinter as tk
from pathlib import Path

_APP_DIR = Path(__file__).resolve().parent


def _is_lockdown_active() -> bool:
    try:
        sys.path.insert(0, str(_APP_DIR))
        import emergency_protocol
        st = emergency_protocol.status()
        return bool(st.get("active"))
    except Exception:
        return False


def _deactivate_via_code(code: str) -> tuple[bool, str]:
    try:
        sys.path.insert(0, str(_APP_DIR))
        import emergency_protocol
        emergency_protocol.deactivate(recovery_code=code, actor="laptop_shield")
        return True, "Deactivated"
    except Exception as e:
        return False, str(e)


def _lock_windows_now() -> None:
    try:
        ctypes.windll.user32.LockWorkStation()
    except Exception:
        pass


def _is_taskmgr_running() -> bool:
    try:
        out = subprocess.check_output(
            ["tasklist", "/FI", "IMAGENAME eq Taskmgr.exe", "/NH"],
            stderr=subprocess.DEVNULL,
            creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0),
        ).decode("utf-8", errors="ignore")
        return "taskmgr.exe" in out.lower()
    except Exception:
        return False


def run_shield() -> None:
    if not _is_lockdown_active():
        return

    root = tk.Tk()
    root.title("JARVIS EMERGENCY LOCKDOWN")
    root.configure(bg="#140505")
    root.attributes("-fullscreen", True)
    root.attributes("-topmost", True)
    root.overrideredirect(True)
    root.protocol("WM_DELETE_WINDOW", lambda: None)

    last_activity = [time.time()]
    last_relock = [0.0]

    def reset_activity(_event=None):
        last_activity[0] = time.time()

    # Center card
    card = tk.Frame(root, bg="#1F0909", highlightbackground="#FF3B30", highlightthickness=2, padx=48, pady=40)
    card.place(relx=0.5, rely=0.5, anchor="center")

    tk.Label(
        card,
        text="🚨  JARVIS EMERGENCY LOCKDOWN",
        font=("Segoe UI", 24, "bold"),
        fg="#FF453A",
        bg="#1F0909",
    ).pack(pady=(0, 10))

    tk.Label(
        card,
        text="Workstation secured by JARVIS Protocol 01001011.\n"
             "Scan fingerprint on your Nothing Phone (2) OR enter recovery code below.\n"
             "Tampering or switching windows triggers immediate 3s OS re-lock.",
        font=("Segoe UI", 11),
        fg="#E5B8B8",
        bg="#1F0909",
        justify="center",
    ).pack(pady=(0, 22))

    code_var = tk.StringVar()
    entry = tk.Entry(
        card,
        textvariable=code_var,
        show="*",
        font=("Consolas", 16),
        width=26,
        bg="#2B0D0D",
        fg="#FFFFFF",
        insertbackground="#FF453A",
        relief="flat",
        justify="center",
    )
    entry.pack(ipady=8, pady=(0, 14))
    entry.focus_force()

    status_var = tk.StringVar(value="Awaiting owner biometric or recovery code...")
    tk.Label(
        card,
        textvariable=status_var,
        font=("Segoe UI", 11),
        fg="#FF9F9A",
        bg="#1F0909",
    ).pack(pady=(0, 18))

    def try_unlock(_event=None):
        reset_activity()
        entered = code_var.get().strip()
        if not entered:
            status_var.set("Enter recovery code (RECOVER-01001011)")
            return
        ok, msg = _deactivate_via_code(entered)
        if ok:
            status_var.set("✅ Authorized. Unlocking workstation...")
            try:
                root.grab_release()
            except Exception:
                pass
            root.after(200, root.destroy)
        else:
            code_var.set("")
            status_var.set(f"⛔ {msg}")

    def on_focus_loss(_event=None):
        if not _is_lockdown_active():
            return
        now = time.time()
        if now - last_relock[0] >= 2.0:
            last_relock[0] = now
            _lock_windows_now()
        try:
            root.attributes("-topmost", True)
            root.lift()
            entry.focus_force()
        except Exception:
            pass

    entry.bind("<Return>", try_unlock)
    entry.bind("<Key>", reset_activity)
    root.bind("<Key>", reset_activity)
    root.bind("<FocusOut>", on_focus_loss)
    root.bind("<Alt-F4>", lambda _e: "break")
    root.bind("<Escape>", lambda _e: "break")
    root.bind("<Control-Escape>", lambda _e: "break")

    try:
        root.grab_set_global()
    except Exception:
        pass

    tk.Button(
        card,
        text="AUTHORIZE & UNLOCK",
        command=try_unlock,
        font=("Segoe UI", 12, "bold"),
        bg="#FF3B30",
        fg="#FFFFFF",
        activebackground="#D70015",
        activeforeground="#FFFFFF",
        relief="flat",
        padx=24,
        pady=10,
        cursor="hand2",
    ).pack()

    def watchdog_loop():
        if not _is_lockdown_active():
            root.destroy()
            return

        now = time.time()
        try:
            root.attributes("-topmost", True)
            root.lift()
            has_focus = root.focus_displayof() is not None
        except Exception:
            has_focus = False

        # Anti-tamper: if focus lost (Ctrl+Alt+Del / Alt+Tab / TaskMgr) or idle > 15s, re-lock every 3s
        tamper = (not has_focus) or _is_taskmgr_running()
        idle_expired = (now - last_activity[0]) > 15.0

        if (tamper or idle_expired) and (now - last_relock[0] >= 3.0):
            last_relock[0] = now
            _lock_windows_now()
            try:
                entry.focus_force()
            except Exception:
                pass

        root.after(600, watchdog_loop)

    root.after(600, watchdog_loop)
    root.mainloop()


if __name__ == "__main__":
    run_shield()
