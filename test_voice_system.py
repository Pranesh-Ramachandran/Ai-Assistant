"""
JARVIS Voice System Setup & Test Script

This script helps you:
1. Verify environment configuration
2. Test each voice provider
3. Set up recommended combinations
4. Validate API keys
"""

import os
import sys
import json
from pathlib import Path

# Add AI_Assistant to path
sys.path.insert(0, os.path.join(os.path.dirname(__file__), "AI_Assistant"))


def print_header(title):
    """Print formatted header."""
    print("\n" + "="*70)
    print(f"  {title}")
    print("="*70)


def print_section(title):
    """Print formatted section."""
    print(f"\n{'─'*70}")
    print(f"  {title}")
    print(f"{'─'*70}")


def setup_env():
    """Setup .env file if it doesn't exist."""
    print_header("🔧 ENVIRONMENT SETUP")
    
    env_path = Path(".env")
    env_example_path = Path(".env.example.friday")
    
    if env_path.exists():
        print("✓ .env already exists")
        return
    
    if env_example_path.exists():
        print(f"📝 Creating .env from .env.example.friday...")
        import shutil
        shutil.copy(env_example_path, env_path)
        print("✓ .env created successfully")
        print(f"\n⚠️  Please edit .env and add your API keys:")
        print("   - GOOGLE_API_KEY (for Google STT)")
        print("   - AZURE_SPEECH_KEY (for Azure TTS)")
        print("   - Additional keys for other providers (optional)")
    else:
        print("⚠️  .env.example.friday not found")
        print("   Creating basic .env...")
        with open(env_path, "w") as f:
            f.write("STT_PROVIDER=google\n")
            f.write("LLM_PROVIDER=internal\n")
            f.write("TTS_PROVIDER=azure\n")
            f.write("VOICE_NAME=Aria\n")
            f.write("VOICE_SPEED=1.0\n")
            f.write("JARVIS_STT_LANG=en-US\n")
        print("✓ Basic .env created")
        print("   Edit it and add API keys")


def load_env():
    """Load environment variables from .env file."""
    try:
        from dotenv import load_dotenv
        load_dotenv()
    except ImportError:
        print("⚠️  python-dotenv not installed, using system env vars")


def test_voice_system():
    """Test the voice provider system."""
    print_header("🎙️ VOICE SYSTEM TEST")
    
    try:
        from voice_provider import get_voice_provider, VoiceConfig
        from voice_provider_integration import (
            get_voice_info,
            print_voice_status,
            is_voice_ready,
            speak,
            listen,
        )
        
        print_section("1. Voice Provider Initialization")
        try:
            manager = get_voice_provider()
            print("✓ Voice provider manager initialized")
        except Exception as e:
            print(f"✗ Failed to initialize: {e}")
            return False
        
        print_section("2. Configuration Status")
        try:
            config = manager.config
            print(f"✓ STT Provider:  {config.stt_provider}")
            print(f"✓ LLM Provider:  {config.lm_provider}")
            print(f"✓ TTS Provider:  {config.tts_provider}")
            print(f"✓ Voice:         {config.voice_name}")
            print(f"✓ Speed:         {config.voice_speed}x")
            print(f"✓ Cache:         {'Enabled' if config.cache_enabled else 'Disabled'}")
        except Exception as e:
            print(f"✗ Configuration error: {e}")
            return False
        
        print_section("3. Provider Validation")
        try:
            info = get_voice_info()
            
            # Check STT
            stt_status = info.get("stt", {})
            stt_symbol = "✓" if stt_status.get("available") else "✗"
            print(f"{stt_symbol} STT ({stt_status.get('provider', 'unknown')}): ", end="")
            if stt_status.get("api_key_required") and not stt_status.get("api_key_present"):
                print("⚠️  API key required")
            else:
                print("OK")
            
            # Check LM
            lm_status = info.get("lm", {})
            lm_symbol = "✓" if lm_status.get("available") else "✗"
            print(f"{lm_symbol} LLM ({lm_status.get('provider', 'unknown')}): ", end="")
            if lm_status.get("api_key_required") and not lm_status.get("api_key_present"):
                print("⚠️  API key required")
            else:
                print("OK")
            
            # Check TTS
            tts_status = info.get("tts", {})
            tts_symbol = "✓" if tts_status.get("available") else "✗"
            print(f"{tts_symbol} TTS ({tts_status.get('provider', 'unknown')}): ", end="")
            if tts_status.get("api_key_required") and not tts_status.get("api_key_present"):
                print("⚠️  API key required")
            else:
                print("OK")
        
        except Exception as e:
            print(f"✗ Validation error: {e}")
            return False
        
        print_section("4. System Readiness")
        try:
            ready = is_voice_ready()
            if ready:
                print("✓ Voice system is ready!")
            else:
                print("✗ Voice system not ready")
                print("  Likely issue: Missing API keys")
        except Exception as e:
            print(f"✗ Readiness check error: {e}")
        
        print_section("5. Full Status Report")
        try:
            print_voice_status()
        except Exception as e:
            print(f"⚠️  Could not generate status report: {e}")
        
        return True
    
    except ImportError as e:
        print(f"✗ Import error: {e}")
        print("  Make sure voice_provider.py and voice_provider_integration.py exist")
        return False


def test_stt():
    """Test STT functionality."""
    print_header("🎤 SPEECH-TO-TEXT TEST")
    
    try:
        from voice_provider_integration import listen, get_voice_info
        
        info = get_voice_info()
        provider = info.get("active", {}).get("stt", "unknown")
        
        print(f"Using STT Provider: {provider.upper()}")
        print("\n⏰ Listening for 5 seconds...")
        print("(Speak something now)")
        
        try:
            text = listen(timeout=5)
            if text:
                print(f"\n✓ Recognized: \"{text}\"")
                return True
            else:
                print("\n⚠️  No speech detected")
                return False
        except Exception as e:
            print(f"\n✗ STT error: {e}")
            return False
    
    except ImportError as e:
        print(f"✗ Import error: {e}")
        return False


def test_tts():
    """Test TTS functionality."""
    print_header("🔊 TEXT-TO-SPEECH TEST")
    
    try:
        from voice_provider_integration import speak, get_voice_info
        
        info = get_voice_info()
        provider = info.get("active", {}).get("tts", "unknown")
        
        print(f"Using TTS Provider: {provider.upper()}")
        print("\n🔊 Speaking test message...")
        
        try:
            result = speak("Hello! I am JARVIS with Friday's voice system. This test message is being spoken using the configured text-to-speech provider.")
            if result:
                print("✓ TTS test successful")
                return True
            else:
                print("✗ TTS test failed")
                return False
        except Exception as e:
            print(f"✗ TTS error: {e}")
            return False
    
    except ImportError as e:
        print(f"✗ Import error: {e}")
        return False


def show_provider_info():
    """Show information about available providers."""
    print_header("📊 AVAILABLE PROVIDERS")
    
    try:
        # Load config
        config_path = Path("voice_pack_config.friday.json")
        if config_path.exists():
            with open(config_path, "r") as f:
                config = json.load(f)
            
            print_section("STT Providers")
            for provider in config.get("available_stt_providers", []):
                print(f"\n  • {provider['name'].upper()}")
                print(f"    {provider['description']}")
                print(f"    API: {'Required' if provider['api_required'] else 'Not required'} | "
                      f"Offline: {'Yes' if provider['offline'] else 'No'} | "
                      f"Cost: {provider['cost']}")
            
            print_section("LLM Providers")
            for provider in config.get("available_lm_providers", []):
                print(f"\n  • {provider['name'].upper()}")
                print(f"    {provider['description']}")
                print(f"    API: {'Required' if provider['api_required'] else 'Not required'} | "
                      f"Offline: {'Yes' if provider['offline'] else 'No'} | "
                      f"Cost: {provider['cost']}")
            
            print_section("TTS Providers")
            for provider in config.get("available_tts_providers", []):
                print(f"\n  • {provider['name'].upper()}")
                print(f"    {provider['description']}")
                print(f"    API: {'Required' if provider['api_required'] else 'Not required'} | "
                      f"Offline: {'Yes' if provider['offline'] else 'No'} | "
                      f"Cost: {provider['cost']}")
            
            print_section("Recommended Combinations")
            for combo in config.get("recommended_combinations", []):
                print(f"\n  • {combo['name']}")
                print(f"    {combo['description']}")
                print(f"    STT: {combo['stt']} | LLM: {combo['lm']} | TTS: {combo['tts']}")
                print(f"    Note: {combo['note']}")
        else:
            print("⚠️  voice_pack_config.friday.json not found")
    
    except Exception as e:
        print(f"✗ Error: {e}")


def setup_offline_mode():
    """Setup offline mode configuration."""
    print_header("🔌 OFFLINE MODE SETUP")
    
    print("""
Offline mode uses providers that don't require internet:
  • STT:  Vosk (offline speech recognition)
  • LLM:  Internal JARVIS NLP
  • TTS:  pyttsx3 (offline synthesis)

Prerequisites:
  1. Download Vosk model (if not already present)
  2. Set environment variables
  3. Test offline functionality

Steps:
""")
    
    print("1️⃣  Downloading Vosk model...")
    print("   Run: python -m vosk.cli")
    print("   Or download from: https://alphacephei.com/vosk/models")
    
    print("\n2️⃣  Setting environment variables...")
    print("   Add to .env:")
    print("   OFFLINE_MODE=true")
    print("   STT_PROVIDER=vosk")
    print("   TTS_PROVIDER=pyttsx3")
    
    print("\n3️⃣  Testing...")
    print("   Run: python test_voice_system.py")
    print("   Select 'test' to verify offline setup")


def main():
    """Main menu."""
    while True:
        print_header("🤖 JARVIS VOICE SYSTEM - SETUP & TEST")
        print("""
Options:
  1. Setup environment (.env file)
  2. Test voice system
  3. Test STT (Speech-to-Text)
  4. Test TTS (Text-to-Speech)
  5. Show available providers
  6. Setup offline mode
  7. View full documentation
  8. Exit

Enter your choice (1-8):
""")
        
        choice = input().strip()
        
        if choice == "1":
            setup_env()
            load_env()
        elif choice == "2":
            load_env()
            test_voice_system()
        elif choice == "3":
            load_env()
            test_stt()
        elif choice == "4":
            load_env()
            test_tts()
        elif choice == "5":
            show_provider_info()
        elif choice == "6":
            setup_offline_mode()
        elif choice == "7":
            doc_path = Path("VOICE_SYSTEM_UPGRADE.md")
            if doc_path.exists():
                print("\n" + doc_path.read_text())
            else:
                print("⚠️  VOICE_SYSTEM_UPGRADE.md not found")
            input("\nPress Enter to continue...")
        elif choice == "8":
            print("\n👋 Goodbye!")
            break
        else:
            print("❌ Invalid choice. Try again.")


if __name__ == "__main__":
    main()
