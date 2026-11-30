# JARVIS Flutter App — Setup & Commands

## Quick Start

```bash
# 1. Setup dependencies
flutter_jarvis.bat setup

# 2. Start the JARVIS backend server
python AI_Assistant/jarvis_grid_server.py

# 3. Run the app
flutter_jarvis.bat run
```

## Project Structure

```
jarvis_flutter/
├── lib/
│   ├── main.dart                    # App entry point + providers
│   ├── theme/
│   │   └── app_theme.dart           # Dark theme, colors, typography
│   ├── models/
│   │   └── chat_message.dart        # Message data model
│   ├── services/
│   │   ├── jarvis_api.dart          # HTTP client for backend API
│   │   ├── audio_service.dart       # Mic recording + audio playback
│   │   └── tts_service.dart         # Text-to-speech (flutter_tts)
│   ├── providers/
│   │   ├── chat_provider.dart       # Chat state + SSE events
│   │   └── voice_provider.dart      # Mic/voice state
│   ├── screens/
│   │   └── home_screen.dart         # Main UI screen
│   └── widgets/
│       ├── jarvis_orb.dart          # Animated JARVIS orb centerpiece
│       ├── chat_list.dart           # Message list
│       ├── message_bubble.dart      # Individual message with Markdown
│       ├── input_bar.dart           # Text input with send button
│       ├── mic_button.dart          # Animated mic button
│       ├── typing_indicator.dart    # Animated "thinking" dots
│       └── status_bar_widget.dart   # Server connection status
└── android/
    └── app/src/main/
        ├── AndroidManifest.xml     # Permissions (mic, internet, etc.)
        └── kotlin/.../MainActivity.kt
```

## Architecture

```
Flutter App ←→ HTTP REST API ←→ JARVIS Python Backend
                               ├─ /api/chat      (text message)
                               ├─ /api/listen    (server-side STT)
                               ├─ /api/status    (AI status)
                               ├─ /api/tts_stop  (stop speaking)
                               └─ /api/events    (SSE stream)
```

## Voice Flow

1. **Tap mic button** → calls `/api/listen` on server
2. **Server records mic** → Google STT → AI response
3. **Reply shown** in chat + **spoken** via flutter_tts on device
4. **SSE stream** (`/api/events`) pushes real-time updates

## Config: Connecting to Your PC

The app connects to `http://10.0.2.2:7890` (Android emulator → localhost).

For a **physical Android device**:
1. Ensure your phone and PC are on the same WiFi
2. Find your PC's LAN IP: `ipconfig` in CMD
3. Edit `lib/services/jarvis_api.dart` → change `baseUrl` to `http://YOUR_PC_IP:7890`
4. Make sure `JARVIS_HOST=0.0.0.0` in `AI_Assistant/jarvis.env`

## Dependencies

| Package           | Purpose                    |
|-------------------|----------------------------|
| `flutter_tts`     | On-device text-to-speech   |
| `record`          | Microphone recording       |
| `just_audio`      | Audio playback             |
| `flutter_animate` | Smooth UI animations       |
| `flutter_markdown`| Render AI markdown replies |
| `provider`        | State management           |
| `http`            | REST API calls             |
| `permission_handler` | Mic permission requests |
