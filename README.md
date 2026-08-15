# JARVIS AI Assistant

## Project Structure

```
jarvis/
├── core/
│   ├── brain.py        # Authoritative brain — intent + response routing
│   ├── nlp.py          # NLP engine — intent classification
│   ├── ai_brain.py     # Groq + Gemini hybrid LLM routing
│   ├── cache.py        # SQLite response cache with fuzzy matching
│   └── rate_guard.py   # API rate limit tracking
├── services/
│   ├── tts.py          # Text-to-speech (pyttsx3 → gTTS fallback)
│   ├── stt.py          # Speech-to-text (Azure → Google → Vosk fallback)
│   ├── data_collector.py  # Weather (wttr.in) + Wikipedia
│   ├── document_intelligence.py  # PDF parsing, OCR, content analysis
│   └── iot.py          # Local smart device control
├── ui/
│   └── app.py          # Flask web UI
├── tests/
│   └── test_jarvis.py  # Consolidated test suite
└── main.py             # Single entry point
data/                   # Runtime files (gitignored)
models/                 # Vosk STT model (gitignored)
.env                    # Secrets (gitignored — copy from .env.example)
.env.example            # Template — safe to commit
requirements.txt        # Single pinned requirements file
```

## Setup

```bash
# 1. Create virtual environment
python -m venv venv
venv\Scripts\activate        # Windows
source venv/bin/activate     # Linux/macOS

# 2. Install dependencies
pip install -r requirements.txt

# 3. Configure secrets
copy .env.example .env       # Windows
cp .env.example .env         # Linux/macOS
# Edit .env and fill in GROQ_API_KEY, GEMINI_API_KEY, FLASK_SECRET_KEY

# 4. Run
python -m jarvis.main              # Voice mode
python -m jarvis.main --text       # Text mode (no mic)
python -m jarvis.main --web        # Web UI at http://localhost:5000
waitress-serve --host=127.0.0.1 --port=5000 wsgi:app  # Production-style web server
```

## Running Tests

```bash
pytest jarvis/tests/ -v --cov=jarvis
```

## Environment Variables

| Variable | Description | Default |
|---|---|---|
| `GROQ_API_KEY` | Groq LLM API key | — |
| `GEMINI_API_KEY` | Google Gemini API key | — |
| `FLASK_SECRET_KEY` | Flask session secret | — |
| `JARVIS_AI_MODE` | `hybrid` / `groq` / `gemini` / `offline` | `hybrid` |
| `JARVIS_STT_ENGINE` | `auto` / `google` / `azure` / `vosk` | `google` |
| `JARVIS_TTS_MODE` | `fast` (pyttsx3) / `hq` (edge-tts) | `fast` |
| `VOSK_MODEL_PATH` | Path to Vosk model directory | `models/vosk-model-small-en-us-0.15` |

## Trusted Device Pairing

The Neural Grid server exposes a pairing registry for future emergency/lockdown agents.

1. Create a one-time pairing code from an already trusted/local Jarvis client:

```bash
curl -X POST http://127.0.0.1:7890/api/devices -H "Content-Type: application/json" -d "{\"action\":\"create_pairing_code\",\"name\":\"Laptop\",\"device_type\":\"windows\"}"
```

2. Claim that code from the new device:

```bash
curl -X POST http://127.0.0.1:7890/api/devices -H "Content-Type: application/json" -d "{\"action\":\"claim_pairing_code\",\"code\":\"ABCDE-23456\",\"name\":\"My phone\",\"platform\":\"android\"}"
```

3. Store the returned `device.id` and `device_token` on the device. The token is only shown once.

Useful actions: `list`, `register`, `revoke`, `heartbeat`. Pairing codes expire after 5 minutes by default and can only be used once.

## Emergency Protocol 01001011

Emergency state is separate from device pairing. Activate it from a trusted client after biometric approval, then paired device agents poll and enforce it locally.

Activate lock-only mode:

```bash
curl -X POST http://127.0.0.1:7890/api/emergency -H "Content-Type: application/json" -d "{\"action\":\"activate\",\"code\":\"01001011\",\"level\":1,\"actions\":[\"lock\"],\"triggered_by\":\"phone\"}"
```

Check status:

```bash
curl -X POST http://127.0.0.1:7890/api/emergency -H "Content-Type: application/json" -d "{\"action\":\"status\"}"
```

Deactivate with a recovery code:

```bash
set JARVIS_EMERGENCY_RECOVERY_CODE=your-long-recovery-code
curl -X POST http://127.0.0.1:7890/api/emergency -H "Content-Type: application/json" -d "{\"action\":\"deactivate\",\"recovery_code\":\"your-long-recovery-code\",\"actor\":\"phone\"}"
```

Run a paired device agent in dry-run mode:

```bash
python AI_Assistant\emergency_device_agent.py --device-id YOUR_DEVICE_ID --device-token YOUR_DEVICE_TOKEN --once --verbose
```

Enable real lock enforcement:

```bash
python AI_Assistant\emergency_device_agent.py --device-id YOUR_DEVICE_ID --device-token YOUR_DEVICE_TOKEN --enforce --verbose
```

Shutdown requires both a level/action that includes `shutdown` and the explicit agent flag `--allow-shutdown`.

## 🆕 Document Intelligence

JARVIS now includes advanced document processing capabilities:

### Features
- **📄 PDF Processing** — Extract text from PDF documents
- **🔍 OCR** — Extract text from images (JPG, PNG, TIFF, BMP)
- **📝 Text Analysis** — Process TXT, MD, RTF files
- **💬 Q&A** — Ask questions about document content
- **📊 Summarization** — Generate document summaries
- **🏗️ Structure Analysis** — Analyze document metadata and structure

### Usage

**Voice Commands:**
```
"analyze document C:/path/to/file.pdf"
"summarize document report.txt"
"extract text from image.jpg"
"what document formats do you support?"
```

**Web Interface:**
1. Click the 📄 document button in the web UI
2. Select a file (PDF, image, or text)
3. Optionally ask a question about the content
4. Get instant analysis or answers

**Supported Formats:**
- **PDF**: `.pdf`
- **Images**: `.jpg`, `.jpeg`, `.png`, `.bmp`, `.tiff`, `.tif`
- **Text**: `.txt`, `.md`, `.rtf`

### Installation

Document intelligence requires additional packages:

```bash
# For PDF processing
pip install PyPDF2

# For OCR (requires Tesseract)
pip install pytesseract pillow

# Install Tesseract OCR engine:
# Windows: Download from https://github.com/UB-Mannheim/tesseract/wiki
# Linux: sudo apt-get install tesseract-ocr
# macOS: brew install tesseract
```

### API Endpoints

- `POST /document_upload` — Upload and process documents
- `POST /document_analyze` — Analyze document structure
- `GET /document_formats` — List supported formats

### Testing

```bash
python test_document_intelligence.py
```
