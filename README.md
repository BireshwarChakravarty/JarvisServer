# J.A.R.V.I.S. 5

A voice assistant for your Mac, built from scratch as a native Swift app (about 3 MB).

Say **"Jarvis"** and talk to him, or press **⌥⌘Space** and type. His character is written down in [docs/CHARACTER.md](docs/CHARACTER.md).

| Part | What it does |
|---|---|
| **Hearing** | Apple's voice processing removes his own voice from the microphone, so you can talk over him. Apple's on-device speech recognition hears his name and your request (SpeechAnalyzer on macOS 26+). |
| **Voice** | The natural voice is Google's **Gemini Live**: speech to speech, with your choice of voice and accent. It needs a free Gemini key. Without one, he uses Apple's best installed voice on-device. |
| **Brain** | **Claude Code** on your Mac, with your own Claude sign-in, for anything that needs thought, research, files or the web. |
| **Tools** | Calendar, reminders, Messages, Music and Spotify, volume, apps, web, timers and alarms, weather, news, memory, Shortcuts, screenshots, battery and system status. |
| **HUD** | A reactive core with live captions and readouts, in five themes (Dot Matrix, Stark, Glass, Hologram, Chronograph); a mini panel, pop-up, talk shortcut and a History window. |
| **Messages** | WhatsApp, iMessage and email (Gmail or Mailspring): read what's unread, and send or reply after you say yes. |
| **Personal** | A morning briefing, and Voice ID so only your voice wakes him. |
| **Hands** | Reads your screen and does things in apps for you through Accessibility (clicks, typing, menus); risky buttons are asked first. |
| **Camera** | Off unless switched on: notices you at the Mac, recognises your face, and understands open palm, thumbs up and thumbs down. |
| **Home** | Runs your Home shortcuts by name ("turn off the bedroom lights"). |
| **iPhone** | A paired web app on your phone (QR code in Settings): type or dictate, and the answer appears there. Works anywhere with Tailscale. |
| **Safety** | Sending a message, quitting an app, and any command the brain wants to run are all asked out loud first: you answer yes or no. |

## Install

```bash
curl -fsSL https://raw.githubusercontent.com/BireshwarChakravarty/JarvisServer/claude/eager-newton-yifemd/scripts/install-app.sh | bash
```

Requirements:
- A Mac with Apple Silicon and macOS 14 or later. macOS 26 or later gives the best speech recognition.
- [Claude Code](https://claude.com/code) installed and signed in, for the brain.
- A free [Gemini API key](https://aistudio.google.com/apikey), for the natural voice. Paste it in Settings.

To remove JARVIS completely (the app and everything it stored; Claude Code is left alone):

```bash
curl -fsSL https://raw.githubusercontent.com/BireshwarChakravarty/JarvisServer/claude/eager-newton-yifemd/scripts/uninstall.sh | bash
```

## Build

```bash
swift test            # core logic: runs anywhere
scripts/bundle.sh     # dist/JARVIS.app, on a Mac with Xcode 26
dist/JARVIS.app/Contents/MacOS/JARVIS --selftest
```

The code lives in `Sources/JarvisCore` (wire formats, wake word, memory and parsing, all testable on any platform) and `Sources/JARVIS` (the Mac app).
