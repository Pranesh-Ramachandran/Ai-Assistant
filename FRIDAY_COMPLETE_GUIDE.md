# 🚀 JARVIS FRIDAY INTEGRATION — Complete Setup & Usage Guide

**Status**: ✅ Complete - Full Friday Architecture Integrated into JARVIS

---

## Table of Contents

1. [Quick Start](#quick-start)
2. [Architecture Overview](#architecture-overview)
3. [Component Setup](#component-setup)
4. [Features](#features)
5. [Usage Examples](#usage-examples)
6. [Configuration](#configuration)
7. [Troubleshooting](#troubleshooting)
8. [API Reference](#api-reference)

---

## Quick Start

### Installation (1 minute)

```bash
cd d:\ai
pip install -r requirements.txt          # Make sure all deps are installed
pip install requests beautifulsoup4      # For web tools
pip install psutil                        # For system tools
```

### Configuration (2 minutes)

```bash
# Copy Friday configuration
copy .env.example.friday-full .env

# Edit .env and add your API keys (minimum):
# - GOOGLE_API_KEY (for voice & tools)
# - LIVEKIT_URL, LIVEKIT_API_KEY, LIVEKIT_API_SECRET (if using voice rooms)
# - NEWS_API_KEY (optional, for news tools)
```

### First Run

```python
from friday_integration import get_friday, print_friday_status

# Initialize Friday
friday = get_friday()

# Check status
print_friday_status()

# Speak
friday.speak("JARVIS is now powered by Friday!")

# Get available tools
tools = friday.get_available_tools()
print(f"Available tools: {', '.join(tools)}")
```

---

## Architecture Overview

### System Stack

```
┌─────────────────────────────────────────────────────────┐
│  JARVIS Application                                      │
│  (Grid UI, Features, Integrations)                      │
└──────────────┬──────────────────────────────────────────┘
               │
┌──────────────▼──────────────────────────────────────────┐
│  Friday Integration                                      │
│  - Voice System                                          │
│  - Tool Calling                                          │
│  - MCP Server                                            │
│  - LiveKit Rooms                                         │
└──────────────┬──────────────────────────────────────────┘
               │
    ┌──────────┼──────────┬──────────┬──────────┐
    │          │          │          │          │
    ▼          ▼          ▼          ▼          ▼
┌────────┐ ┌────────┐ ┌────────┐ ┌────────┐ ┌────────┐
│ Voice  │ │ Tools  │ │ Prompts│ │ MCP    │ │LiveKit │
│ System │ │Calling │ │  &     │ │ Server │ │Rooms   │
│        │ │        │ │Templates │        │ │        │
└────────┘ └────────┘ └────────┘ └────────┘ └────────┘
    │          │          │          │          │
    └──────────┴──────────┴──────────┴──────────┘
               │
    ┌──────────┼──────────┬──────────┬──────────┐
    │          │          │          │          │
    ▼          ▼          ▼          ▼          ▼
┌────────┐ ┌────────┐ ┌────────┐ ┌────────┐ ┌────────┐
│Google  │ │Azure   │ │OpenAI  │ │Groq    │ │Sarvam  │
│Gemini  │ │Speech  │ │GPT/TTS │ │        │ │STT     │
└────────┘ └────────┘ └────────┘ └────────┘ └────────┘
```

### Components

| Component | Purpose | Status |
|-----------|---------|--------|
| **Voice System** | Multi-provider STT/LLM/TTS | ✅ Ready |
| **MCP Server** | Tool registry and management | ✅ Ready |
| **Web Tools** | Search, news, URL fetching | ✅ Ready |
| **System Tools** | System info, disk, processes | ✅ Ready |
| **Tool Calling** | LLM invokes tools dynamically | ✅ Ready |
| **Prompt Templates** | Reasoning and response prompts | ✅ Ready |
| **LiveKit Integration** | Real-time voice rooms | ✅ Ready |

---

## Component Setup

### 1. Voice System Setup

Already configured from previous upgrade. Verify:

```python
from voice_provider_integration import print_voice_status

print_voice_status()  # Should show all providers configured
```

### 2. MCP Server Setup

Automatically initialized when Friday starts:

```python
from friday_integration import get_friday

friday = get_friday()

# Get available tools
tools = friday.get_available_tools()
print(f"Tools: {tools}")
# Output: ['web_search', 'fetch_url', 'get_world_news', 'get_system_info', ...]
```

### 3. Web Tools Setup

Requires NewsAPI key for news:

```bash
# Set in .env:
NEWS_API_KEY=your_key_from_newsapi.org
```

Test:

```python
friday = get_friday()

# Web search
result = friday.execute_tool("web_search", query="latest AI news")
print(result)

# Get news
result = friday.execute_tool("get_world_news", category="technology")
print(result)
```

### 4. System Tools Setup

No additional setup needed:

```python
friday = get_friday()

# Get system info
result = friday.execute_tool("get_system_info")
print(result)

# Get current time
result = friday.execute_tool("get_current_time")
print(result)
```

### 5. LiveKit Setup (Optional - for voice rooms)

For real-time multi-user voice:

```bash
# 1. Create LiveKit Cloud account
#    https://cloud.livekit.io/

# 2. Create project (free tier available)

# 3. Get credentials and set in .env:
LIVEKIT_URL=https://your-project.livekit.cloud
LIVEKIT_API_KEY=...
LIVEKIT_API_SECRET=...
```

Test:

```python
from friday_integration import get_friday

friday = get_friday()

# Create voice room
friday.create_room("jarvis-room")

# Start session
session = friday.start_session("jarvis-room", "User")
print(session)

# List active rooms
rooms = friday.list_rooms()
print(f"Active rooms: {rooms}")
```

---

## Features

### 🎙️ Voice Features

```python
from friday_integration import get_friday

friday = get_friday()

# Speak with current provider
friday.speak("Hello JARVIS!")

# Switch voice provider
friday.switch_voice_provider('tts', 'openai')
friday.speak("Now using OpenAI!")

# Listen to user
text = friday.listen(timeout=10)
```

### 🛠️ Tool Features

```python
friday = get_friday()

# See all tools
tools = friday.get_available_tools()

# Get tool info
info = friday.get_tool_info("web_search")
print(info)

# Execute tool
result = friday.execute_tool("web_search", query="Python tutorials")
```

### 🤖 Intelligent Tool Calling

```python
# LLM generates tool calls automatically
llm_response = """
I'll search for the latest news for you.
```json
{
  "tool_call": {
    "tool_name": "get_world_news",
    "parameters": {"category": "technology", "max_results": 5},
    "call_id": "call_123"
  }
}
```
"""

# Friday executes the tool
result = friday.handle_llm_response(llm_response)
print(result)  # {"success": True, "articles": [...]}
```

### 💬 Prompt Templates

```python
friday = get_friday()

# Get system prompt
system = friday.get_system_prompt()

# Get reasoning prompt
reasoning = friday.get_prompt("extended_reasoning", 
                               user_query="What are the latest AI advancements?")

# Get summarization prompt
summary = friday.get_prompt("summarization", 
                            content="Long article text...")
```

### 🎙️ Voice Rooms (LiveKit)

```python
friday = get_friday()

# Start session
session = friday.start_session("dev-room", "Alice")

# Other users join
friday.join_room("dev-room", "Bob")
friday.join_room("dev-room", "Charlie")

# Get room info
rooms = friday.list_rooms()

# End session
friday.end_session("dev-room")
```

---

## Usage Examples

### Example 1: Extended Reasoning with Tools

```python
from friday_integration import get_friday

friday = get_friday()

# Start reasoning task
query = "What are the latest Python frameworks?"

# Get reasoning prompt
prompt = friday.get_prompt("extended_reasoning", user_query=query)

# LLM gets prompt and can call tools
# (In your LLM integration)
llm_response = call_llm(prompt)

# Execute any tools the LLM requested
tool_result = friday.handle_llm_response(llm_response)

# LLM incorporates result into final answer
final_response = call_llm_with_context(llm_response, tool_result)
print(final_response)
```

### Example 2: Web Search Integration

```python
from friday_integration import get_friday

friday = get_friday()

# Search the web
result = friday.execute_tool("web_search", 
                             query="JARVIS AI news",
                             max_results=5)

print(f"Found {result['result']['results_count']} results:")
for item in result['result']['results']:
    print(f"  - {item['title']}")
```

### Example 3: System Monitoring

```python
from friday_integration import get_friday

friday = get_friday()

# Check system health
info = friday.execute_tool("get_system_info")
print(f"CPU cores: {info['result']['cpu']['cores']}")
print(f"RAM: {info['result']['memory']['total_gb']}GB")

# Get disk usage
disk = friday.execute_tool("get_disk_usage")
for drive, info in disk['result']['drives'].items():
    print(f"{drive}: {info['used_gb']}GB / {info['total_gb']}GB")

# List processes
procs = friday.execute_tool("list_running_processes", limit=5)
for proc in procs['result']['top_processes']:
    print(f"{proc['name']}: {proc['memory_percent']}% RAM")
```

### Example 4: News Updates

```python
from friday_integration import get_friday

friday = get_friday()

# Get latest news
news = friday.execute_tool("get_world_news", 
                          category="technology",
                          max_results=3)

for article in news['result']['articles']:
    print(f"\n{article['title']}")
    print(f"Source: {article['source']}")
    print(f"Link: {article['url']}")
```

### Example 5: Multi-User Voice Session

```python
from friday_integration import get_friday

friday = get_friday()

# Start conference room
friday.create_room("conference", metadata={"purpose": "team-meeting"})

# Participants join
friday.join_room("conference", "Alice")
friday.join_room("conference", "Bob")
friday.join_room("conference", "JARVIS")

# Get session info
rooms = friday.list_rooms()
print(f"Active participants: {rooms[0]['participants']}")

# Use voice
friday.speak("Welcome to the conference!")

# Get news for discussion
news = friday.execute_tool("get_world_news", category="business")

# End session
friday.end_session("conference")
```

---

## Configuration

### Environment Variables

```env
# Voice (already configured)
STT_PROVIDER=google
LLM_PROVIDER=internal
TTS_PROVIDER=azure

# Friday-specific
FRIDAY_ENABLED=true
FRIDAY_VERSION=2.0

# Tools
TOOL_CALLING_ENABLED=true
AUTO_RETRY_FAILED_TOOLS=true

# LiveKit (optional)
LIVEKIT_URL=...
LIVEKIT_API_KEY=...
LIVEKIT_API_SECRET=...

# API Keys
NEWS_API_KEY=...
GOOGLE_API_KEY=...
```

### Recommended Setups

**Development:**
```env
STT_PROVIDER=google
LLM_PROVIDER=gemini
TTS_PROVIDER=edge-tts
TOOL_CALLING_ENABLED=true
```

**Production:**
```env
STT_PROVIDER=google
LLM_PROVIDER=gemini
TTS_PROVIDER=azure
TOOL_CALLING_ENABLED=true
AUTO_RETRY_FAILED_TOOLS=true
TOOL_CACHE_RESULTS=true
```

**Offline:**
```env
STT_PROVIDER=vosk
LLM_PROVIDER=internal
TTS_PROVIDER=pyttsx3
TOOL_CALLING_ENABLED=false
```

---

## Troubleshooting

### Tools Not Available

```python
friday = get_friday()

# Check initialization
if not friday.is_ready():
    print("Friday not ready!")

# Verify tools
tools = friday.get_available_tools()
print(f"Available: {tools}")

# Check MCP server
status = friday.get_status()
print(status['components']['mcp_server'])
```

### Tool Execution Fails

```python
# Get tool info first
info = friday.get_tool_info("web_search")
print(info)  # See required parameters

# Check API key
import os
print(f"NEWS_API_KEY: {os.getenv('NEWS_API_KEY', 'NOT SET')}")

# Try simpler tool
result = friday.execute_tool("get_current_time")
print(result)  # Should work (no API key needed)
```

### Voice Not Working

```python
friday = get_friday()

# Check voice status
status = friday.get_voice_status()
print(status)

# Test TTS
result = friday.speak("Hello")
print(f"Speak result: {result}")

# Check provider
print(f"TTS Provider: {status['active']['tts']}")
```

### LiveKit Connection Issues

```python
from livekit_integration import validate_livekit_setup

validation = validate_livekit_setup()
print(validation)

# Check config
if not validation['livekit_configured']:
    print("LiveKit not configured")
    print("Setup steps:")
    for step in validation['setup_steps']:
        print(f"  {step}")
```

---

## API Reference

### Main Class: Friday

```python
class Friday:
    # Voice
    def speak(text, provider_hint=None) -> bool
    def listen(timeout=None) -> str
    def switch_voice_provider(type, name) -> bool
    def get_voice_status() -> Dict
    
    # Tools
    def get_available_tools() -> List[str]
    def execute_tool(name, **parameters) -> Dict
    def handle_llm_response(response) -> Dict
    def get_tool_info(name) -> Dict
    
    # Rooms
    def create_room(name, metadata=None) -> Dict
    def join_room(name, participant) -> Dict
    def leave_room(name, participant) -> Dict
    def list_rooms() -> List[Dict]
    def start_session(room_name, participant) -> Dict
    def end_session(room_name) -> Dict
    
    # Prompts
    def get_prompt(name, **kwargs) -> str
    def get_system_prompt() -> str
    
    # Status
    def is_ready() -> bool
    def get_status() -> Dict
```

### Usage

```python
from friday_integration import get_friday

friday = get_friday()

# See API above
```

---

## Next Steps

1. ✅ **Setup**: Copy `.env.example.friday-full` to `.env` and add API keys
2. ✅ **Test**: Run `python -c "from friday_integration import get_friday; get_friday()"`
3. ✅ **Integrate**: Use Friday in your JARVIS code
4. ✅ **Customize**: Add your own tools and prompts
5. ✅ **Deploy**: Set environment variables in production

---

## Support

For issues, check:
- `FRIDAY_SETUP.md` — Detailed setup guide
- `VOICE_SYSTEM_UPGRADE.md` — Voice provider issues
- Component logs for detailed error messages

---

**Status**: ✅ Friday is ready to power your JARVIS!
