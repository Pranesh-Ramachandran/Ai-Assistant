# 🚀 JARVIS Voice System Upgrade — Quick Start

**Your JARVIS now has Friday's modern voice system!**

## What You Just Got

✅ Multi-provider voice system (like Friday)  
✅ Easy provider switching at runtime  
✅ Original JARVIS UI fully intact  
✅ All existing features working  
✅ Backward 100% compatible  

## 5-Minute Setup

### Step 1: Create Environment File
```bash
cd d:\ai
copy .env.example.friday .env
```

### Step 2: Add Your API Keys to `.env`
Minimum (free):
```env
STT_PROVIDER=google
LLM_PROVIDER=internal
TTS_PROVIDER=edge-tts
GOOGLE_API_KEY=your_key_here
```

Or premium (best quality):
```env
STT_PROVIDER=google
LLM_PROVIDER=gemini
TTS_PROVIDER=azure
GOOGLE_API_KEY=your_key_here
AZURE_SPEECH_KEY=your_key_here
```

### Step 3: Test It
```bash
python test_voice_system.py
```

Choose option 2 to validate everything.

## How to Use

### In Your Code
```python
from voice_provider_integration import speak, listen

# Speak (uses your configured provider)
speak("Hello JARVIS!")

# Listen (uses your configured provider)
user_input = listen()
```

### Switch Providers Anytime
```python
from voice_provider_integration import set_voice_provider

# Try a different voice
set_voice_provider('tts', 'openai')
speak("Now using OpenAI!")

# Back to Azure
set_voice_provider('tts', 'azure')
speak("Back to Azure voice!")
```

### Check Status
```python
from voice_provider_integration import print_voice_status

print_voice_status()
```

## Provider Options

### Speech-to-Text (STT)
- **Google** (free) - Best all-rounder
- **Sarvam** (paid) - Indian English optimized
- **Vosk** (free) - Offline, no internet needed
- **Whisper** (paid) - Most accurate

### Language Model (LLM)
- **Internal** (free) - Built-in JARVIS NLP
- **Gemini** (free tier) - Google's fast AI
- **OpenAI** (paid) - Most powerful
- **Groq** (free tier) - Ultra-fast

### Text-to-Speech (TTS)
- **Azure** (paid) - Best quality voice (Aria)
- **OpenAI** (paid) - High quality (Nova)
- **Edge-TTS** (free) - Good quality, offline
- **pyttsx3** (free) - Offline, instant

## Recommended Setups

### 🎯 Best Overall (requires $)
```env
STT_PROVIDER=google
LLM_PROVIDER=gemini
TTS_PROVIDER=azure
```

### 💰 Free with Good Quality
```env
STT_PROVIDER=google
LLM_PROVIDER=gemini
TTS_PROVIDER=edge-tts
```

### ⚡ Fastest
```env
STT_PROVIDER=google
LLM_PROVIDER=groq
TTS_PROVIDER=openai
```

### 🔌 Offline (No Internet)
```env
STT_PROVIDER=vosk
LLM_PROVIDER=internal
TTS_PROVIDER=pyttsx3
```

### 🇮🇳 Indian English Optimized
```env
STT_PROVIDER=sarvam
LLM_PROVIDER=gemini
TTS_PROVIDER=azure
```

## Testing

### Test Everything
```bash
python test_voice_system.py
# Choose option 2
```

### Test Just TTS
```bash
python test_voice_system.py
# Choose option 4
# Should hear: "Hello! I am JARVIS..."
```

### Test Just STT
```bash
python test_voice_system.py
# Choose option 3
# Speak when prompted
```

## API Key Guide

### Google (Free for most services)
1. Go to https://aistudio.google.com
2. Click "Get API Key"
3. Copy the key
4. Add to .env: `GOOGLE_API_KEY=your_key`

### Azure (Text-to-Speech)
1. Create Azure account
2. Create "Speech Services" resource
3. Copy API key
4. Add to .env: `AZURE_SPEECH_KEY=your_key`

### OpenAI (Optional - for better TTS/LLM)
1. Go to https://platform.openai.com
2. Create API key
3. Add to .env: `OPENAI_API_KEY=your_key`

### Sarvam (Optional - Indian English)
1. Go to https://dashboard.sarvam.ai
2. Create project, get API key
3. Add to .env: `SARVAM_API_KEY=your_key`

### Groq (Optional - Ultra-fast LLM)
1. Go to https://console.groq.com
2. Create API key
3. Add to .env: `GROQ_API_KEY=your_key`

## Troubleshooting

### "API key not found"
- Check your `.env` file
- Make sure you're using correct key names
- Run `python test_voice_system.py` (option 2) to see what's missing

### "Provider not working"
- Run status check: `python test_voice_system.py` (option 2)
- System will automatically fallback to next available provider
- Check if you have internet (for cloud providers)

### No sound / voice not working
- Run: `python test_voice_system.py` (option 4)
- Try switching provider: `set_voice_provider('tts', 'edge-tts')`
- Check Windows volume settings

### Want offline operation
- Edit `.env` and set: `OFFLINE_MODE=true`
- Download Vosk model: `python -m vosk.cli`
- System will use only offline providers

## What Didn't Change

✅ JARVIS Grid UI - Same beautiful interface  
✅ Smart home features - All working  
✅ Calendar & email - Unchanged  
✅ Music control - Unchanged  
✅ All existing code - Compatible  
✅ Database & cache - Same structure  

## Files You Need to Know

| File | Purpose |
|------|---------|
| `.env` | Configuration (create from `.env.example.friday`) |
| `AI_Assistant/voice_provider.py` | Provider system (core) |
| `AI_Assistant/voice_provider_integration.py` | Voice API (use this) |
| `test_voice_system.py` | Setup & testing tool |
| `VOICE_SYSTEM_UPGRADE.md` | Full documentation |
| `voice_pack_config.friday.json` | Provider reference |

## Next Steps

1. ✅ Copy `.env.example.friday` → `.env`
2. ✅ Add API keys to `.env`
3. ✅ Run `python test_voice_system.py`
4. ✅ Test with option 2, 3, 4
5. ✅ Start using: `from voice_provider_integration import speak, listen`
6. ✅ Try switching providers: `set_voice_provider('tts', 'openai')`

## Example: Full Workflow

```python
from voice_provider_integration import (
    speak, listen, set_voice_provider, print_voice_status
)

# Show current status
print_voice_status()

# Listen to user
speak("Hello! What can I help you with?")
user_request = listen()

# Process
if user_request:
    speak(f"You said: {user_request}")
    
    # Try a different voice if needed
    set_voice_provider('tts', 'openai')
    speak("Switching to OpenAI voice!")
```

## Questions?

1. Check `VOICE_SYSTEM_UPGRADE.md` for detailed docs
2. Run `test_voice_system.py` option 7 to view docs
3. Check logs: `python test_voice_system.py` option 2

## Summary

You now have:
- ✅ Modern Friday-style voice system
- ✅ Easy provider switching
- ✅ All your original JARVIS features
- ✅ Full backward compatibility
- ✅ Professional status reporting

**Enjoy your upgraded JARVIS! 🎉**
