# ⚡ FRIDAY Quick Reference

## Setup (5 minutes)

```bash
# 1. Copy config
copy .env.example.friday-full .env

# 2. Add API keys to .env
# - GOOGLE_API_KEY
# - AZURE_SPEECH_KEY (optional)
# - NEWS_API_KEY (optional)

# 3. Run setup wizard
python setup_friday.py
```

## Usage

### Import Friday
```python
from friday_integration import get_friday

friday = get_friday()
```

### Voice Control
```python
friday.speak("Hello!")                           # Speak
text = friday.listen(timeout=10)                 # Listen
friday.switch_voice_provider('tts', 'openai')   # Change provider
status = friday.get_voice_status()              # Check status
```

### Tools
```python
# List tools
tools = friday.get_available_tools()

# Execute tool
result = friday.execute_tool("web_search", query="AI news")

# Web tools: web_search, fetch_url, get_world_news
# System tools: get_system_info, get_current_time, get_disk_usage, list_running_processes, get_environment_stats

# Handle LLM tool calls
llm_response = """
{"tool_call": {"tool_name": "web_search", "parameters": {"query": "test"}}}
"""
result = friday.handle_llm_response(llm_response)
```

### Prompts
```python
# Get templates
system = friday.get_system_prompt()
reasoning = friday.get_prompt("extended_reasoning", user_query="...")
summary = friday.get_prompt("summarization", content="...")
qa = friday.get_prompt("question_answering", context="...")
```

### Voice Rooms (LiveKit)
```python
# Create room
friday.create_room("meeting-room")

# Manage participants
friday.join_room("meeting-room", "Alice")
friday.leave_room("meeting-room", "Alice")

# Session management
session = friday.start_session("meeting-room", "User")
friday.end_session("meeting-room")

# List active rooms
rooms = friday.list_rooms()
```

### Status
```python
print(friday.get_status())      # Full system status
friday.is_ready()               # Check if ready
```

## Available Tools

| Tool | Purpose | Requires |
|------|---------|----------|
| `web_search` | Search the web | GOOGLE_API_KEY |
| `fetch_url` | Get URL content | None |
| `get_world_news` | Latest news | NEWS_API_KEY |
| `get_system_info` | System info | None |
| `get_current_time` | Current time | None |
| `get_disk_usage` | Disk info | None |
| `list_running_processes` | Top processes | None |
| `get_environment_stats` | Network/boot info | None |

## Prompt Templates

- `system` — System context
- `extended_reasoning` — Complex queries with tools
- `summarization` — Content summarization
- `code_explanation` — Code walkthrough
- `question_answering` — Q&A with context
- `reasoning` — Multi-step problem solving
- `general_response` — Default template

## Configuration

### Recommended .env Settings

**Development:**
```env
FRIDAY_ENABLED=true
STT_PROVIDER=google
TTS_PROVIDER=edge-tts
TOOL_CALLING_ENABLED=true
```

**Production:**
```env
FRIDAY_ENABLED=true
STT_PROVIDER=google
TTS_PROVIDER=azure
TOOL_CALLING_ENABLED=true
TOOL_CACHE_RESULTS=true
AUTO_RETRY_FAILED_TOOLS=true
```

**Offline:**
```env
FRIDAY_ENABLED=true
STT_PROVIDER=vosk
TTS_PROVIDER=pyttsx3
TOOL_CALLING_ENABLED=false
```

## Troubleshooting

```python
# Check if ready
if not friday.is_ready():
    print("Friday not initialized")

# Get full status
status = friday.get_status()

# Check specific component
print(status['components']['mcp_server'])
print(status['components']['voice'])
print(status['components']['livekit'])

# List available tools
print(friday.get_available_tools())

# Test a tool
result = friday.execute_tool("get_current_time")
print(result)
```

## Files

| File | Purpose |
|------|---------|
| `friday_integration.py` | Main Friday class |
| `voice_provider_integration.py` | Voice API |
| `mcp_server.py` | MCP framework |
| `mcp_web_tools.py` | Web tools |
| `mcp_system_tools.py` | System tools |
| `tool_calling.py` | Tool execution |
| `prompt_templates.py` | Prompts |
| `livekit_integration.py` | LiveKit rooms |
| `.env.example.friday-full` | Configuration template |
| `setup_friday.py` | Setup wizard |
| `FRIDAY_COMPLETE_GUIDE.md` | Full documentation |

## API Key Setup

### Google (Voice & Search)
```
Go to: https://console.cloud.google.com/
Create project → Enable APIs → Create service account
Download JSON key
Set: GOOGLE_API_KEY=...
```

### Azure Speech (TTS)
```
Go to: https://portal.azure.com/
Create Cognitive Services → Speech
Get key and region
Set: AZURE_SPEECH_KEY=...
       AZURE_SPEECH_REGION=...
```

### NewsAPI (News tools)
```
Go to: https://newsapi.org/
Sign up → Get API key
Set: NEWS_API_KEY=...
```

### OpenAI (Alternative TTS/LLM)
```
Go to: https://platform.openai.com/
Sign up → Create API key
Set: OPENAI_API_KEY=...
```

### LiveKit (Voice rooms)
```
Go to: https://cloud.livekit.io/
Create project → Get credentials
Set: LIVEKIT_URL=...
     LIVEKIT_API_KEY=...
     LIVEKIT_API_SECRET=...
```

## Common Tasks

### Search Web and Report Results
```python
friday = get_friday()

# Search
result = friday.execute_tool("web_search", 
                             query="Python 3.12 features",
                             max_results=3)

# Parse results
if result['success']:
    for item in result['result']['results']:
        print(f"{item['title']}")
        print(f"  {item['url']}\n")
```

### Get System Status
```python
# System info
info = friday.execute_tool("get_system_info")

# Display
print(f"OS: {info['result']['os']}")
print(f"CPU: {info['result']['cpu']['cores']} cores")
print(f"RAM: {info['result']['memory']['total_gb']}GB")
```

### Answer Question with Web Search
```python
question = "What is the current weather in Tokyo?"

# Search for answer
result = friday.execute_tool("web_search", query=question)

# Get summary prompt
summary_prompt = friday.get_prompt(
    "question_answering",
    context=str(result['result']['results']),
    question=question
)

# Use with LLM for final answer
```

### Intelligent Tool Calling
```python
# LLM response with embedded tool call
llm_output = """
Let me search for that information for you.

```json
{
  "tool_call": {
    "tool_name": "web_search",
    "parameters": {
      "query": "latest COVID statistics 2024",
      "max_results": 5
    },
    "call_id": "call_abc123"
  }
}
```
"""

# Friday automatically executes the tool
result = friday.handle_llm_response(llm_output)

# LLM then uses result for final answer
```

## Integration with JARVIS

```python
# In jarvis_ai_brain.py or jarvis_grid_app.py

from friday_integration import get_friday

friday = get_friday()

# Use voice
friday.speak("Processing your request...")

# Execute tools
tool_result = friday.execute_tool("web_search", query=user_query)

# Generate response
response = friday.get_prompt("general_response")

# Use voice rooms for multi-user
friday.create_room("jarvis-session")
```

## Status Check

```python
python -c "from friday_integration import get_friday, print_friday_status; get_friday(); print_friday_status()"
```

## Next Steps

1. ✅ Run `python setup_friday.py` to configure
2. ✅ Check `python -c "from friday_integration import get_friday; print(get_friday().get_status())"`
3. ✅ Integrate with JARVIS code
4. ✅ Test tools and voice
5. ✅ Deploy with environment variables set

---

**Status**: ✅ Friday is ready to enhance JARVIS!
