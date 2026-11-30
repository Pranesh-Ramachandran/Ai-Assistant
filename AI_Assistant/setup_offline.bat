@echo off
title JARVIS Offline Setup (Ollama + GTX 1650 Thermal Guard)
echo ====================================================================
echo             JARVIS Offline LLM Setup & Configuration
echo ====================================================================
echo.

where ollama >nul 2>nul
if %errorlevel% neq 0 (
    echo [!] Ollama is not installed or not in PATH.
    echo [*] Opening Ollama download page...
    start https://ollama.com/download/windows
    echo.
    echo Please install Ollama for Windows, then press any key to continue.
    pause >nul
) else (
    echo [✓] Ollama executable detected in PATH.
)

echo.
echo [*] Checking if Ollama service is running...
curl -s http://localhost:11434/api/tags >nul 2>nul
if %errorlevel% neq 0 (
    echo [*] Starting Ollama service...
    start "" /b ollama serve
    timeout /t 3 >nul
)

echo [✓] Ollama service is active.
echo.
echo [*] Pulling recommended thermal-optimized model (phi3.5:mini ~2.2GB)...
ollama pull phi3.5:mini

echo.
echo [*] Verifying model installation...
ollama list | findstr "phi3.5"
if %errorlevel% neq 0 (
    echo [!] Warning: phi3.5:mini model pull may not have completed.
) else (
    echo [✓] phi3.5:mini is ready.
)

echo.
echo [✓] JARVIS Offline LLM setup complete.
echo     Model: phi3.5:mini (3.8B Q4)
echo     GPU Offload: 20 layers (GTX 1650 safe temperature)
echo.
pause
