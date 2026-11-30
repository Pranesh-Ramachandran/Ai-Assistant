# JARVIS Voice System Upgrade — Friday-Inspired Architecture

**Version 2.0** — Modern provider-based voice system while keeping JARVIS's original UI and features intact.

## 🎙️ What's New?

### Before (v1.0)
- Limited to pre-configured local voice sources
- Hard-coded fallback chains
- Static voice packs
- Limited provider flexibility

### After (v2.0)
- **Multiple STT providers**: Google, Sarvam, Vosk, Whisper
- **Multiple LLM providers**: Internal NLP, Gemini, OpenAI, Groq
- **Multiple TTS providers**: Azure, OpenAI, Edge-TTS, pyttsx3
- **Runtime provider switching**: Change providers without restart
- **Environment-based configuration**: Easy setup via `.env` file
- **Automatic fallback chains**: Graceful degradation if provider unavailable
- **API key validation**: Built-in checks for required credentials
- **Backward compatible**: Existing code continues to work

## 🚀 Quick Start

### 1. Set Up Environment Variables

Copy `.env.example.friday` to your project root `.env`:

```bash
# Copy the template
cp .env.example.friday .env

# Or merge with existing .env
cat .env.example.friday >> .env
```

### 2. Configure Your Providers

Edit `.env` and set your preferred providers:

```env
# Choose ONE for each category:
STT_PROVIDER=google          # or: sarvam | vosk | whisper
LLM_PROVIDER=internal        # or: gemini | openai | groq
TTS_PROVIDER=azure           # or: openai | edge-tts | pyttsx3

# Add API keys for your chosen providers
GOOGLE_API_KEY=your_key_here
AZURE_SPEECH_KEY=your_key_here
# ... etc
```

### 3. Use in JARVIS

Everything works the same:

```python
from voice_provider_integration import speak, listen, get_voice_info

# Speak (uses configured TTS provider)
speak("Hello, I'm JARVIS with Friday's voice system!")

# Listen (uses configured STT provider)
user_input = listen()

# Get status
info = get_voice_info()
```

## 📊 Provider Comparison

### STT Providers

| Provider | Quality | Latency | Cost | Offline | Best For |
|----------|---------|---------|------|---------|----------|
| **Google** | ⭐⭐⭐⭐⭐ | Fast | Free | No | General use, high accuracy |
| **Sarvam** | ⭐⭐⭐⭐⭐ | Fast | Paid | No | Indian English speakers |
| **Vosk** | ⭐⭐⭐⭐ | Medium | Free | Yes | Privacy, offline operation |
| **Whisper** | ⭐⭐⭐⭐⭐ | Medium | Paid | No | Multilingual support |

### LLM Providers

| Provider | Speed | Cost | Quality | Offline | Best For |
|----------|-------|------|---------|---------|----------|
| **Internal** | ⭐⭐⭐⭐⭐ | Free | ⭐⭐⭐⭐ | Yes | Fast local reasoning |
| **Gemini** | ⭐⭐⭐⭐⭐ | Free* | ⭐⭐⭐⭐⭐ | No | Best free tier option |
| **OpenAI** | ⭐⭐⭐ | $$$ | ⭐⭐⭐⭐⭐ | No | Most powerful reasoning |
| **Groq** | ⭐⭐⭐⭐⭐ | Free* | ⭐⭐⭐⭐ | No | Lightning-fast inference |

### TTS Providers

| Provider | Quality | Speed | Cost | Offline | Best For |
|----------|---------|-------|------|---------|----------|
| **Azure** | ⭐⭐⭐⭐⭐ | Fast | Paid | No | Professional voice (Aria) |
| **OpenAI** | ⭐⭐⭐⭐⭐ | Fast | Paid | No | High-quality Nova voice |
| **Edge-TTS** | ⭐⭐⭐⭐ | Fast | Free | Yes | Free natural voice |
| **pyttsx3** | ⭐⭐ | Instant | Free | Yes | Instant, offline, basic |

## 🎯 Recommended Combinations

### 1. **Production (High Quality)**
```env
STT_PROVIDER=google
LLM_PROVIDER=gemini
TTS_PROVIDER=azure
GOOGLE_API_KEY=...
AZURE_SPEECH_KEY=...
```
Best for: Professional deployments, natural voice quality

### 2. **Production (Fast)**
```env
STT_PROVIDER=google
LLM_PROVIDER=groq
TTS_PROVIDER=openai
GOOGLE_API_KEY=...
GROQ_API_KEY=...
OPENAI_API_KEY=...
```
Best for: Speed-critical applications, low latency

### 3. **Budget (Free Tier)**
```env
STT_PROVIDER=google
LLM_PROVIDER=gemini
TTS_PROVIDER=edge-tts
GOOGLE_API_KEY=...
```
Best for: Cost-conscious deployments, good quality free

### 4. **Offline (No Internet)**
```env
STT_PROVIDER=vosk
LLM_PROVIDER=internal
TTS_PROVIDER=pyttsx3
# No API keys needed!
```
Best for: Privacy, offline operation, edge devices
*Note: Download Vosk model first*

### 5. **Indian English Optimized**
```env
STT_PROVIDER=sarvam
LLM_PROVIDER=gemini
TTS_PROVIDER=azure
SARVAM_API_KEY=...
GOOGLE_API_KEY=...
AZURE_SPEECH_KEY=...
```
Best for: Indian English speakers

## 🔄 Runtime Provider Switching

Change providers without restarting:

```python
from voice_provider_integration import set_voice_provider, get_voice_info

# Switch to OpenAI TTS
set_voice_provider('tts', 'openai')

# Switch to Sarvam STT
set_voice_provider('stt', 'sarvam')

# Switch to Groq LLM
set_voice_provider('lm', 'groq')

# Check status
info = get_voice_info()
print(info['active'])
```

## 🔧 Advanced Configuration

### Voice Customization

```python
from voice_provider import VoiceConfig, init_voice_provider

config = VoiceConfig(
    stt_provider="google",
    lm_provider="gemini",
    tts_provider="azure",
    voice_name="Aria",          # Available: Aria, Guy, Jenny
    voice_speed=1.2,            # 0.5x to 2.0x
    language="en-US",           # Language code
    cache_enabled=True,         # Cache TTS responses
    offline_mode=False          # Allow offline providers
)

# Initialize with custom config
manager = init_voice_provider(config)

# Speak with custom speed
from voice_provider_integration import speak
speak("Hello with custom voice!", provider_hint="azure")
```

### Saving Configuration

```python
from voice_provider import get_voice_config

config = get_voice_config()
config.save("my_voice_config.json")

# Load later
from voice_provider import VoiceConfig
config = VoiceConfig.load("my_voice_config.json")
```

## 📋 API Key Setup Guide

### Google (STT & Gemini LLM)
1. Go to https://aistudio.google.com
2. Create a new API key
3. Set `GOOGLE_API_KEY=your_key`

### Azure (TTS - Aria Voice)
1. Create Azure account
2. Create Speech Services resource
3. Copy API key and region
4. Set:
   ```env
   AZURE_SPEECH_KEY=your_key
   AZURE_SPEECH_REGION=eastus
   ```

### OpenAI (TTS & Whisper STT & GPT-4 LLM)
1. Go to https://platform.openai.com/api-keys
2. Create API key
3. Set `OPENAI_API_KEY=your_key`

### Sarvam (Indian English STT)
1. Go to https://dashboard.sarvam.ai
2. Create project
3. Copy API key
4. Set `SARVAM_API_KEY=your_key`

### Groq (Fast LLM)
1. Go to https://console.groq.com
2. Create API key
3. Set `GROQ_API_KEY=your_key`

## 📡 Voice System Status

Check current configuration and validation:

```python
from voice_provider_integration import print_voice_status

print_voice_status()
```

Output:
```
============================================================
🎙️  JARVIS VOICE SYSTEM STATUS
============================================================

📡 Active Providers:
  • STT:  GOOGLE
  • LLM:  GEMINI
  • TTS:  AZURE

⚙️  Configuration:
  • Voice:  Aria
  • Speed:  1.0x
  • Lang:   en-US
  • Cache:  ✓
  • Offline: No

✅ Validation Status:
  • STT: ✓ (API: ✓)
  • LM: ✓ (API: ✓)
  • TTS: ✓ (API: ✓)
============================================================
```

## 🔄 Migration from v1.0

### What Stays the Same
- ✅ All JARVIS UI components
- ✅ Grid app interface
- ✅ All existing features (smart home, calendar, etc.)
- ✅ Existing code using `speak()` and `listen()`
- ✅ Voice caching and optimization

### What's New
- ✅ Multi-provider support
- ✅ Runtime provider switching
- ✅ Better fallback handling
- ✅ Cleaner configuration
- ✅ Status monitoring

### Migration Steps
1. Update `.env` with new provider variables
2. No code changes needed! (fully backward compatible)
3. Test with `print_voice_status()`
4. Optionally use new switching APIs for advanced scenarios

## 🎓 Usage Examples

### Example 1: Basic Setup
```python
# Works exactly like before
from voice_provider_integration import speak, listen

speak("Hello!")
text = listen()
```

### Example 2: Check System Health
```python
from voice_provider_integration import get_voice_status, is_voice_ready

if is_voice_ready():
    status = get_voice_status()
    print(f"Using {status['active']['tts']} for TTS")
```

### Example 3: Switch Providers Mid-Session
```python
from voice_provider_integration import set_voice_provider, speak

# Initially using Azure
speak("Using Azure voice")

# Switch to OpenAI
set_voice_provider('tts', 'openai')
speak("Now using OpenAI voice")
```

### Example 4: Offline Mode
```python
from voice_provider import VoiceConfig, init_voice_provider

config = VoiceConfig(
    offline_mode=True  # Force offline-capable providers
)
manager = init_voice_provider(config)
# Will use: vosk STT, internal LLM, pyttsx3 TTS
```

## ⚙️ Integration with JARVIS Components

### With Jarvis AI Brain
```python
from jarvis_ai_brain import JarvisAI
from voice_provider_integration import speak, listen

jarvis = JarvisAI()

# Speak using configured provider
speak("Processing your request...")
response = jarvis.process_query(listen())
speak(response)
```

### With Jarvis Grid App
```python
# Grid app automatically uses voice_provider_integration
# No changes needed - it works with new provider system
# Check voice status in app settings
```

### With Custom Modules
```python
# Any module can use the new voice system
from voice_provider_integration import speak, set_voice_provider

def my_custom_module():
    # Use default configured provider
    speak("Using current provider")
    
    # Or specify a hint
    speak("Using specific provider", provider_hint="openai")
    
    # Or switch globally
    set_voice_provider('tts', 'azure')
```

## 🐛 Troubleshooting

### "API key not found" error
1. Check `.env` file has the key set
2. Verify key format is correct
3. Use `print_voice_status()` to see which key is missing

### Provider not activating
1. Run `print_voice_status()` to see validation results
2. Check if required API key is missing
3. System will automatically fall back to next available provider

### Voice not working
1. Check internet connection (for cloud providers)
2. Run `is_voice_ready()` to verify initialization
3. Check `.env` provider selection
4. Try `speak_fast()` as immediate fallback

### Offline operation
1. Set `OFFLINE_MODE=true` in `.env`
2. Download Vosk model: `python -m vosk.cli`
3. System will automatically use offline providers

## 📚 Full API Reference

### Main Functions
- `speak(text, interrupt=False, provider_hint=None)` - Speak using configured TTS
- `speak_fast(text)` - Instant offline speech (pyttsx3)
- `stop_speaking()` - Stop ongoing speech
- `listen(timeout=None)` - Listen using configured STT
- `get_voice_info()` - Get detailed provider status
- `set_voice_provider(provider_type, provider_name)` - Switch providers
- `get_supported_providers()` - List all supported providers
- `is_voice_ready()` - Check system readiness
- `print_voice_status()` - Pretty-print system status

### Configuration Classes
- `VoiceConfig` - Voice configuration dataclass
- `VoiceProviderManager` - Provider management
- `ProviderStatus` - Individual provider status

### Enums
- `STTProvider` - Available STT providers
- `LLMProvider` - Available LLM providers
- `TTSProvider` - Available TTS providers

## 🎉 Conclusion

JARVIS now has Friday's modern provider-based voice system with:
- ✅ Original UI preserved
- ✅ All existing features intact
- ✅ Easy provider switching
- ✅ Better fallback handling
- ✅ Clean configuration system
- ✅ Automatic validation

Start using it immediately - no breaking changes!
