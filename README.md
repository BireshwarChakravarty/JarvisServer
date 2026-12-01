# J.A.R.V.I.S.

A voice assistant for your Mac, built from scratch as a native Swift app (about 3 MB).

Say **"Jarvis"** and talk to him, press **⌥Space** to talk from anywhere, or type in his window. His character is written down in [docs/CHARACTER.md](docs/CHARACTER.md).

## What he is

One window, like a living room light: his core in the middle, alive while he listens, thinks and speaks; what you said and what he answers beneath it; the time, your day, the weather and your Mac's vitals around it; and a command bar to type or talk. Close the window and he keeps listening; the Dock icon or the menu bar brings him back. A small island at the top of the screen shows timers and, while the window is hidden, the conversation.

Four lights: **Arc Reactor** (ice blue, gold for you), **Stark** (red and gold), **Liquid Glass** (violet and teal) and **Dot Matrix** (black and white, his core a field of lights, one red signal).

| Part | What it does |
|---|---|
| **Hearing** | Apple's voice processing removes his own voice from the microphone, so you can talk over him. Apple's on-device speech recognition hears his name and your request (SpeechAnalyzer on macOS 26+). |
| **Voice** | Everything he says uses his natural voice, Google's **Gemini Live**: speech to speech, with your choice of voice and accent. It needs a free Gemini key. Without one, or offline, he uses Apple's best installed voice. |
| **Brain** | **Claude Code** on your Mac, with your own Claude sign-in, for anything that needs thought, research, files or the web. |
| **Tools** | Calendar, reminders, Music and Spotify, volume, apps, web, timers and alarms, weather, news, memory, Shortcuts, screenshots, battery and system status. |
| **Messages** | WhatsApp, iMessage and email (Gmail or Mailspring): read what's unread, and send or reply after you say yes. |
| **Personal** | A morning briefing, a history of everything you've said to each other, and Voice ID so only your voice wakes him. |
| **Hands** | Reads your screen or a whole document, and does things in apps for you through Accessibility (clicks, typing, menus). He never types into password fields. |
| **Camera** | Off unless switched on: notices you at the Mac, recognises your face, and understands open palm, thumbs up and thumbs down. |
| **Home** | Runs your Home shortcuts by name ("turn off the bedroom lights"). |
| **iPhone** | A paired web app on your phone (QR code in Settings): type or dictate, and the answer appears there. Works anywhere with Tailscale. |
| **Safety** | Sending a message, quitting an app, and any command the brain wants to run are asked first: say yes or no, or press the button in his window. |

## Install

```bash
curl -fsSL https://raw.githubusercontent.com/BireshwarChakravarty/JarvisServer/claude/eager-newton-yifemd/scripts/install-app.sh | bash
```

It downloads the latest release, puts JARVIS in Applications, signs it on your Mac and opens him. The first time, a short setup walks you through your name, his light, his voice, his brain and the permissions he needs.

Requirements:
- A Mac with Apple Silicon and macOS 14 or later. macOS 26 or later gives the best speech recognition.
- [Claude Code](https://claude.com/code) installed and signed in, for the brain.
- A free [Gemini API key](https://aistudio.google.com/apikey), for the natural voice (optional).

The app is signed on your Mac during install rather than by an Apple Developer ID, so it is installed with the command above rather than downloaded by hand.

To remove JARVIS completely (the app and everything it stored; Claude Code is left alone):

```bash
curl -fsSL https://raw.githubusercontent.com/BireshwarChakravarty/JarvisServer/claude/eager-newton-yifemd/scripts/uninstall.sh | bash
```

## Privacy

Listening for his name and recognising speech happen on your Mac. What you ask goes to Claude Code (your own account) and, with the natural voice, to Google's Gemini; on Gemini's free tier Google may use conversations to improve its products. Weather and headlines come from public services, asked only for your city. Keys and sign-ins are kept in the macOS Keychain. Nothing is sent anywhere else.

## Build

```bash
swift test            # core logic: runs anywhere
scripts/bundle.sh     # dist/JARVIS.app, on a Mac with Xcode 26
dist/JARVIS.app/Contents/MacOS/JARVIS --selftest
```

The code lives in `Sources/JarvisCore` (wire formats, wake word, memory and parsing, all testable on any platform) and `Sources/JARVIS` (the Mac app). Every change is built and tested on a real Mac by GitHub Actions: unit tests, an in-app self-test, a spoken "Jarvis, what time is it?" through a virtual microphone, a launch and Quit & Reopen test, photographs of every window, and a clean install and removal.
