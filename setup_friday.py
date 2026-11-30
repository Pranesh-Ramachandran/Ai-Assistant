#!/usr/bin/env python3
"""
JARVIS Friday Interactive Setup

Complete wizard for setting up Friday integration.
"""

import os
import sys
from pathlib import Path

# Add AI_Assistant to path so we can import modules
sys.path.insert(0, str(Path(__file__).parent / "AI_Assistant"))

def print_header():
    """Print Friday banner."""
    print("\n" + "="*70)
    print("  ⚡ JARVIS FRIDAY INTEGRATION — Setup Wizard")
    print("="*70 + "\n")


def check_prerequisites():
    """Check if all prerequisites are met."""
    print("📋 Checking prerequisites...\n")
    
    issues = []
    
    # Check Python version
    if sys.version_info < (3, 8):
        issues.append("Python 3.8+ required (you have {}.{})".format(
            sys.version_info.major, sys.version_info.minor))
    else:
        print("✓ Python {}.{}".format(sys.version_info.major, sys.version_info.minor))
    
    # Check required packages
    packages = ['requests', 'beautifulsoup4', 'psutil']
    for pkg in packages:
        try:
            __import__(pkg.replace('-', '_'))
            print(f"✓ {pkg}")
        except ImportError:
            issues.append(f"Install {pkg}: pip install {pkg}")
    
    # Check Friday modules exist
    friday_modules = [
        'voice_provider_integration.py',
        'mcp_server.py',
        'mcp_web_tools.py',
        'mcp_system_tools.py',
        'tool_calling.py',
        'prompt_templates.py',
        'livekit_integration.py',
        'friday_integration.py',
    ]
    
    for module in friday_modules:
        path = Path(f"AI_Assistant/{module}")
        if path.exists():
            print(f"✓ {module}")
        else:
            issues.append(f"Missing {module} in AI_Assistant/")
    
    if issues:
        print("\n⚠️  Issues found:")
        for issue in issues:
            print(f"  - {issue}")
        return False
    
    print("\n✓ All prerequisites met!\n")
    return True


def setup_env_file():
    """Set up .env file for Friday."""
    print("🔧 Environment Configuration\n")
    
    env_path = Path(".env")
    example_path = Path(".env.example.friday-full")
    
    if env_path.exists():
        response = input("  .env already exists. Overwrite? (y/N): ").lower()
        if response != 'y':
            print("  → Skipping .env setup")
            return
    
    if example_path.exists():
        # Copy example
        example_content = example_path.read_text()
        env_path.write_text(example_content)
        print("  ✓ Created .env from example\n")
    else:
        print("  ⚠️  .env.example.friday-full not found")
        print("  → You'll need to manually set environment variables\n")
    
    # Ask for key API keys
    print("  📝 Adding API keys...\n")
    
    api_keys = {
        'GOOGLE_API_KEY': 'Google (Voice & Search)',
        'AZURE_SPEECH_KEY': 'Azure Speech (optional)',
        'OPENAI_API_KEY': 'OpenAI (optional)',
        'NEWS_API_KEY': 'NewsAPI (optional)',
    }
    
    env_content = env_path.read_text() if env_path.exists() else ""
    
    for key, description in api_keys.items():
        value = input(f"    {description} ({key}): ").strip()
        if value:
            # Update .env
            if f"{key}=" in env_content:
                env_content = env_content.replace(
                    f"{key}=",
                    f"{key}={value}"
                )
            else:
                env_content += f"\n{key}={value}"
            print(f"    ✓ Set {key}")
    
    if env_content:
        env_path.write_text(env_content)


def test_voice():
    """Test voice system."""
    print("\n🎙️  Voice System Test\n")
    
    try:
        from voice_provider_integration import print_voice_status
        print_voice_status()
        return True
    except Exception as e:
        print(f"  ✗ Voice test failed: {e}")
        return False


def test_friday():
    """Test Friday system."""
    print("\n⚡ Friday System Test\n")
    
    try:
        from friday_integration import get_friday, print_friday_status
        
        print("  Initializing Friday...")
        friday = get_friday()
        
        if friday.is_ready():
            print("  ✓ Friday initialized\n")
            print_friday_status()
            return True
        else:
            print("  ✗ Friday initialization failed")
            return False
    except Exception as e:
        print(f"  ✗ Friday test failed: {e}")
        import traceback
        traceback.print_exc()
        return False


def test_tools():
    """Test tool system."""
    print("\n🛠️  Tools Test\n")
    
    try:
        from friday_integration import get_friday
        
        friday = get_friday()
        
        # Get available tools
        tools = friday.get_available_tools()
        print(f"  Available tools: {len(tools)}")
        
        for tool in tools[:5]:
            print(f"    - {tool}")
        
        if len(tools) > 5:
            print(f"    ... and {len(tools) - 5} more")
        
        # Test a simple tool
        print("\n  Testing web_search tool...")
        result = friday.execute_tool("web_search", query="test")
        
        if result.get('success'):
            print(f"  ✓ Tools working\n")
            return True
        else:
            print(f"  ⚠️  Tool execution failed: {result.get('error')}")
            return False
    
    except Exception as e:
        print(f"  ✗ Tools test failed: {e}")
        return False


def test_livekit():
    """Test LiveKit configuration."""
    print("\n🎙️  LiveKit Test\n")
    
    try:
        from livekit_integration import validate_livekit_setup
        
        validation = validate_livekit_setup()
        
        if validation['livekit_configured']:
            print("  ✓ LiveKit configured\n")
            return True
        else:
            print("  ⚠️  LiveKit not configured")
            print("\n  Setup steps:")
            for step in validation['setup_steps'][:3]:
                print(f"    {step}")
            return False
    
    except Exception as e:
        print(f"  ✗ LiveKit test failed: {e}")
        return False


def main_menu():
    """Show main setup menu."""
    print("\n" + "="*70)
    print("  Friday Setup Menu")
    print("="*70)
    print("""
  1. Check prerequisites
  2. Setup .env file
  3. Test voice system
  4. Test Friday system
  5. Test tools
  6. Test LiveKit
  7. Run all tests
  8. View documentation
  9. Exit
    """)
    
    choice = input("Choose option (1-9): ").strip()
    return choice


def main():
    """Main setup wizard."""
    print_header()
    
    while True:
        choice = main_menu()
        
        if choice == '1':
            check_prerequisites()
        elif choice == '2':
            setup_env_file()
        elif choice == '3':
            test_voice()
        elif choice == '4':
            test_friday()
        elif choice == '5':
            test_tools()
        elif choice == '6':
            test_livekit()
        elif choice == '7':
            print("\n🧪 Running all tests...\n")
            check_prerequisites()
            test_voice()
            test_friday()
            test_tools()
            test_livekit()
        elif choice == '8':
            print("""
  📚 Documentation:
  
  - FRIDAY_COMPLETE_GUIDE.md      Complete setup & usage guide
  - VOICE_SYSTEM_UPGRADE.md       Voice provider details
  - VOICE_UPGRADE_QUICK_START.md  Quick start guide
            """)
        elif choice == '9':
            print("\n✓ Friday setup wizard closed\n")
            break
        else:
            print("  Invalid choice")
        
        input("\nPress Enter to continue...")


if __name__ == "__main__":
    try:
        main()
    except KeyboardInterrupt:
        print("\n\n✓ Setup interrupted by user")
        sys.exit(0)
