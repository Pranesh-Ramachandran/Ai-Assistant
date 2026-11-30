@echo off
title JARVIS AI - Local Desktop Standalone Engine
echo ============================================================
echo   JARVIS AI Assistant - Starting Local Desktop Standalone Mode
echo   (Named Pipe IPC: \\.\pipe\jarvis_ipc - Zero Network Ports)
echo ============================================================
python run_jarvis.py --ipc
pause
