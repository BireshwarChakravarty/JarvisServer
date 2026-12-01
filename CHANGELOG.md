# Changelog

All builds are published to the `jarvis-latest` release after passing unit tests, the in-app self-test
on Apple Silicon, a real launch, packaging, and a clean install on a fresh Mac.

Release numbers are MAJOR.MINOR from the `VERSION` file plus the number of commits since it last changed
(`scripts/version.sh`); the running version is in About JARVIS and at the top of the menu-bar menu. The 30 builds published
between 14 and 23 November 2026 count as 1.0 to 1.30; everything below "2.0" is from that series.

## 6.0: one window, made properly

A new JARVIS, rebuilt around what worked best in JARVIS 2: one calm window instead of panels and pop-ups.

- **His window.** His core in the middle, alive while he listens, thinks and speaks; what you said and what he answers beneath it; the time, your day, the weather and your Mac's vitals beside it; a command bar to type or talk. Close it and he keeps listening. JARVIS now has a Dock icon, an app menu and ⌘J to bring him back.
- **A living core.** A liquid orb that breathes at rest and swells with his voice, with a voice ring, a thinking arc and a 12-hour dial with your meetings on it. Dot Matrix draws him as a field of lights.
- **Questions you can answer on screen.** Before he sends a message or runs a command, a card asks you: say yes or no, or press Go ahead or Don't.
- **History** slides in from the side, searchable, grouped by day.
- **The island**: a small pill at the top of the screen for timers and, while the window is hidden, the conversation.
- **Setup** happens inside the window, in eight short steps, and fits any screen.
- **Settings** is a standard Mac settings window. The menu-bar menu is a plain menu.
- **His natural voice for everything he says**, not just conversations: greetings, timers and briefings too. Apple's voice is only the fallback.
- **A new icon**: his core on night blue.
- **Fixed** (from a line-by-line audit): two threads sharing the audio converters; the microphone reading the Gemini connection while it was being replaced; a dead brain process taking JARVIS down with it; Gemini connections that were never released; dates in timers that could be missing; a malformed Gmail message id; the island vanishing when shown again as it faded.
- **Checked on a real Mac for every build**: GitHub's Mac now opens every window (each light and state, each setup step, every settings page, a question, history and the island) and photographs it, and each picture is reviewed before release.

## 5.1.4: no more crash on "Jarvis", and he no longer hears himself

- Fixed the crash when a Gemini conversation started, found from the crash report on macOS 27.3. The audio from the moment you said "Jarvis" was cut into pieces by position, but that audio is a slice of a larger buffer whose positions don't start at zero, so a piece could fall outside it. It's now cut safely, and a unit test covers exactly that case.
- He no longer answers his own voice. While he speaks, and briefly after, only you talking clearly louder than his echo gets through to Gemini; otherwise silence is sent in its place. You can still interrupt him; the leftover echo of his voice can't. Unit-tested: echo never passes, a click doesn't count, your voice does.
- He's told you speak English and to ignore anything that sounds like his own words coming back. Before, his echo was being transcribed as Spanish.

## 5.1.3: Accessibility and Screen Recording "Allow" always works

- macOS shows its own prompt for these only the first time an app asks, so a second click on Allow did nothing. Allow now also opens the right page in System Settings every time.
- In setup, after you press Allow, it says what to do next: switch JARVIS on in System Settings.
- Repair (in setup and in Settings › Permissions): if the switch won't stay on, which happens after an update when macOS remembers an older copy of JARVIS, Repair clears his entry, asks again and opens the page.

## 5.1.1: Quit & Reopen fixed

- When macOS asks to "Quit & Reopen" JARVIS after you allow a permission, he now comes back. Before, the reopened copy saw the old one still quitting and closed itself, so it looked like a crash.
- Nothing starts up while he's quitting: the setup window closing no longer starts the microphone and greeting on the way out.
- Setup resumes at the step you were on, and says that this prompt is expected.
- GitHub's Mac now reproduces Quit & Reopen and fails the build if JARVIS doesn't come back or leaves a crash report.

## 5.1: read the whole document

- "Jarvis, read this whole document" (or "summarise this", or "what does this contract say about…"): he finds the file behind the window in front of you and reads all of it, not just what's on screen.
    - Works in Preview, TextEdit, Word, Pages and most document apps, even with his command bar open in front.
- Or name a file: "summarise the PDF called Lease agreement in my Downloads."
- Reads:
    - PDFs of any length, with scans recognised page by page on this Mac.
    - Word, RTF, HTML, OpenDocument, text, Markdown, CSV and JSON.
    - Pages, Numbers and Keynote, via a PDF copy.
    - Images, and PDFs open in your browser. For an ordinary web page, he fetches the whole page.
- Very long documents are saved in full so his brain can work through all of it.
- Verified on GitHub's Mac: a two-page PDF, a scanned PDF, an RTF file, and a PDF opened in Preview and read through its window.

## 5.0: soul

JARVIS 5 is about character and craft, not features.

Research behind it:
- Apple Design Award winners and the best-loved apps:
    - Things reserves colour for meaning.
    - Raycast gets depth from surfaces and hairlines, with one bright button and shortcuts shown inline.
    - Linear builds hierarchy from weight.
- Apple's guidance on sound, motion and icons.
- Conversation-design guides on persona.

Changes:
- His character, written down (docs/CHARACTER.md): five traits, how he speaks, how his tone shifts, and what he never says. Every line now comes from one place.
    - Greetings read the moment: "Good morning, sir. Eighteen degrees and clear, and two things today, the first at 10:00." Or "Welcome back", or at 1 am, "Still up, sir? I'm here."
    - Timers: "Your pasta, sir. Twelve minutes, as requested."
- His own sounds: six earcons (wake, done, thinking, confirm, error, timer), synthesised from scratch, short and quiet, with a family per theme.
    - They play on their own channel, so a chime never counts as his voice. Before the microphone is set up, they still play.
- A real first-run setup, eight steps in the theme you choose: welcome, you, look, voice, brain (checks Claude Code is installed and signed in), permissions (each explained before macOS asks), try it, and ready.
- One design language everywhere:
    - Settings rebuilt with a sidebar, calm cards, and JARVIS's own switches, choices and fields.
    - A command bar (⌥⌘Space) that streams his answer; ⌘↵ also speaks it.
    - A living menu bar core that pulses, spins and moves with his voice, and opens his own panel (right-click for the classic menu).
    - History as a journal.
- An app icon drawn by the app at build time, following Apple's guidelines: his mark of a silver ring, a ring of LEDs, a white-hot centre and the one red signal.
- Motion and light: the HUD's tiles settle in turn (not with Reduce Motion), digits roll, and the light follows the day.

## 4.1: a new look, five themes

The HUD is redesigned from scratch, after research into today's best interfaces:
- Nothing OS 5 uses dot-matrix type only as an accent.
- Apple's Liquid Glass.
- 2026 bento dashboards on rich deep tones.
- Film interface craft.
- Fine watchmaking.

Changes:
- A bento layout:
    - Row one: a large clock, the core and the weather.
    - Row two: the conversation and your next event.
    - Row three: processor, memory, network, power and timers.
- Dot Matrix, rebuilt:
    - LED clock and figures, charcoal and paper-white tiles, and a single red signal.
    - The core is an LED disc that ripples, fills with your voice, spins a comet while thinking and becomes an equaliser when he speaks.
- Stark, refined: a ten-coil arc reactor with a white-hot heart, hairline gold, and thin figures with a gold gradient.
- New: Glass. Frosted panes over an aurora, using Apple's real Liquid Glass on macOS 26 and later; the core is an aurora in a glass sphere.
- New: Hologram. A cyan wireframe globe, a scope sweep, a voice waveform ring and telemetry, on a scan-lined grid.
- New: Chronograph. Champagne gold on black lacquer:
    - A dial that tells the real time, with a guilloché centre and applied indices.
    - The red chronograph hand races while he thinks, and a sub-dial reads your voice.
- The mini panel, banners and boot sequence follow the theme.
- The fresh install now also removes the Gmail sign-in. GitHub's Mac checks that memory, your face, the iPhone pairing and Gmail are all gone.

## 4.0: the finished JARVIS, built from scratch

Everything planned for the rebuild is in. 4.0 adds:

- 3.4 Hands-on:
    - "Read my screen": captures the front window and reads it with Apple's on-device text recognition.
    - "Do it for me": the brain looks at an app's controls through Accessibility, then clicks, types (inserted straight into the focused field, keystrokes only as a fallback), presses keys and chooses menu items.
    - Anything that sounds risky (delete, send, pay, buy, quit…) is asked out loud first. Password fields are never typed into.
- 3.5 Camera, off unless switched on, and nothing leaves the Mac:
    - Presence: notices when you sit down; the first time each morning, that's when he gives the briefing.
    - Recognise me: learns your face from a dozen looks; optionally answers only when you're at the Mac.
    - Hand gestures: open palm stops him talking, thumbs up is yes, thumbs down is no.
- 3.6 Smart home: runs the shortcuts in your Shortcuts "Home" folder by name, matching "turn off the living room lights" to "Living Room Lights Off".
- 3.7 iPhone companion:
    - JARVIS serves a small web app to your phone. Scan the QR code in Settings › iPhone, then Add to Home Screen.
    - Type, or dictate with the keyboard's microphone; answers appear on the phone and can be read aloud there. Your recent conversation is shown too.
    - Only a phone holding the private pairing code can ask; a new code unpairs the rest. Works on your Wi-Fi, or anywhere with Tailscale.
- Each version now also has a release that stays put (jarvis-v4), alongside jarvis-latest.
- Verified on GitHub's Mac:
    - Typing, replacing and using a menu in TextEdit, read back through Accessibility.
    - Gesture and home-shortcut matching.
    - The companion's page, pairing, answers and history; and, in the running app, a request from a "phone" answered by the brain while an unpaired one is refused.

## 3.3: morning briefing and Voice ID, built from scratch

- Morning briefing:
    - Given the first time you're at the Mac between 05:00 and noon, or when you say "Good morning" or "Brief me".
    - Covers weather, today's calendar and reminders, what's unread (email, messages, WhatsApp) and three headlines.
    - Each part is gathered in parallel with a time limit, so a slow service is left out rather than holding everything up.
    - Spoken in the natural voice when Gemini is available.
- Voice ID:
    - A voiceprint learnt on your Mac from five sentences: mel cepstra modelled by a small Gaussian mixture, against a broad model of voices.
    - Only your voice wakes JARVIS or follows up.
    - Teach, test and choose how strict it is in Settings › Voice ID.
- Verified on GitHub's Mac: Voice ID learnt Apple's Daniel voice and rejected Samantha, Karen, Moira, Fred and Ralph. The briefing comes together in about 6 seconds.

## 3.2: messages and email, built from scratch

- WhatsApp: reads the WhatsApp Mac app's own database (unread, by person or number, group senders). Sends to people by opening the chat with the text and pressing Return, then confirms in WhatsApp's own record that it went.
- iMessage: unread only, every number and address a contact has, and group chat names.
- Email, chosen in Settings › Messages:
    - Gmail, through Google's API with your own desktop credentials (browser sign-in, keys in the Keychain): unread, search, read (marks it read), send, and replies in the same thread.
    - Mailspring: reads its database. To send, opens a ready draft and presses Send, then checks it went.
- Every send is read back and needs your yes.
- Verified against stand-in iMessage, WhatsApp and Mailspring databases with the real layouts, and a stand-in Gmail server that checks every request.
- JARVIS 2 (2.0.39) is archived as its own release, jarvis-v2-final: the app, a DMG, its exact source and an installer.

## 3.1: the look, rebuilt from scratch

- HUD: a reactive core drawn every frame from the voice level, live captions, info panels (24-hour clock, weather, next event, timers) and system readouts (CPU, memory, power, network).
- Themes:
    - Dot Matrix: red LEDs that burn white-hot, white type, black glass.
    - Stark: a reactor turbine with a white-hot heart, gold hexagon lattice, voice spectrum ring, orbiting particles and gold-bracketed panels.
- Windows:
    - Full HUD.
    - Always-on-top mini panel that pops up when you say "Jarvis" and fades after.
    - Timer and alert banners.
    - A History window with search, kept on this Mac.
- Talk shortcut: Option-Space talks, stops him mid-sentence, or ends a Gemini conversation.
- Start-up sequence with a spoken greeting, and interface sounds. Each can be switched off in Settings › Look.
- The older speech recogniser backs off when it keeps failing, and says when Dictation is off.

## 3.0 — rebuilt from scratch

JARVIS 3 is a new, native Mac app written in Swift. None of the Python version remains.

- Hearing: Apple voice-processing echo cancellation, plus Apple's on-device speech recognition (SpeechAnalyzer on macOS 26+, SFSpeechRecognizer before that).
- Wake word: spotted in the live transcript.
- End of a request: needs the microphone to go quiet against the room's noise and the words to settle, with more patience after an unfinished phrase and when the recogniser runs behind. Then the recogniser is asked for the finished sentence, so the last word isn't lost.
- Voice: Gemini Live (v1beta WebSocket) speech to speech, with tools, session resumption and barge-in. Falls back to Apple's best installed voice.
- Brain: one long-lived Claude Code process (stream-json), with JARVIS's tools over MCP. Anything risky is confirmed out loud.
- Tools: calendar, reminders, Messages, Music and Spotify, volume, apps, web, timers and alarms, weather, news, memory, Shortcuts and Mac status.
- Size: a 1.6 MB app (1.5 MB download), down from about 1 GB.
- Verified on GitHub's Mac through a virtual microphone: three spoken requests in a row heard whole and answered out loud, including one with a pause mid-sentence.
- Not yet verified: the Gemini Live conversation itself. It needs the GEMINI_API_KEY repository secret for CI; if Gemini fails, JARVIS falls back to his on-device voice.
- The installer removes what JARVIS 2 left behind, including its voice models.

## 2.0: talks like a person
- **Natural voice**: Qwen3-TTS (1.7B, Apache-2.0) on the Mac, free and offline, in an original British
  voice designed for JARVIS from a written description: Butler (default), Assistant or Gentleman, chosen
  by ear from four candidates (`scripts/voice_lab.py`). Downloads once (2.3 GB); JARVIS times it on your
  Mac and uses it only if it keeps up with real-time speech, otherwise the Classic voice (Kokoro).
- **Natural replies**: Claude Sonnet by default ("Natural"; "Fast" remains); spoken replies lose assistant
  filler ("Certainly!") and say "sir" at most once; fillers are rarer; the persona gains the JARVIS
  manner. A long first sentence starts on its first clause.
- **Never cut off mid-thought**: if your words stop on "to", "and", "um" or a comma, he waits for the rest;
  longer patience once you've talked a few seconds; requests up to 60 s; listening ends even if the mic
  stops sending audio.
- **Interrupt by talking**: talk over him and he stops, keeping your words as the next request;
  "mm-hm" doesn't count; with Voice ID only your voice does.
- **Asks instead of guessing**: which John, which chat, and doubtful transcripts.
- **Memory**: "what did I ask you yesterday?"; routines noticed and anticipated.
- **Polite**: notifications instead of speech on calls and in Focus; waits for a pause; softer at night.
- **Phone anywhere** through Tailscale, and conversation history on the phone.
- **Self-check** nightly and on "run diagnostics"; reply speed measured every turn.
- **Themes** (Arc Reactor, Dot Matrix, Midnight Glass, Stark), all dark; 24-hour clock by default;
  updates always load matching scripts; version numbers in the menu bar, Settings and the installer.

# 1.x (14-23 November 2026)

## Do it for me, and fixes to voice setup, WhatsApp sending and permissions
- **Do it for me**: JARVIS clicks, types, presses keys and scrolls in any app himself (the other half of the
  on-screen guidance: that showed you where to click; now he can do it). One step at a time, checking the
  screen after each; brings the right app forward; shows the ring before each click; Send / Delete / Buy /
  Pay / Sign out and Return-in-a-form are confirmed out loud first. Self-test types into TextEdit end to end.
- **"Learn my voice" didn't wait for you**: the mic's backlog of his own instructions was taken for your
  phrase (and could become your voiceprint). Now that backlog is thrown away, a tone says "your turn", and
  he waits up to 10 seconds for each phrase.
- **WhatsApp took several tries**: Return was pressed a fixed 1.2 s after WhatsApp came forward, often
  before it had opened the chat and placed the message. Now he waits until the message is in WhatsApp's
  message box (read through Accessibility), presses Return, confirms it went (the history, or the box
  emptying) and presses once more only if the text is still sitting there. Never more than twice.
- **Permissions**: Full Disk Access has its own icon and is marked optional; Settings-only permissions say
  exactly what to do there (Full Disk Access: press + and add JARVIS), offer Relaunch and Open Settings,
  and explain the stale-entry trap (an older copy's entry shows ON but doesn't count: remove it, add again).

## Voice ID: he learns your voice and answers only you
- "Learn my voice" (or menu bar › Learn My Voice…): five spoken phrases become your voiceprint (CAM++
  speaker model from 3D-Speaker, Apache-2.0; Kaldi filterbank front end in numpy, matched to
  kaldi-native-fbank). A phrase that doesn't match the others is asked again.
- Every request is checked as it's transcribed (in parallel, no added delay). After "Hey Jarvis" a clearly
  different voice is ignored; in follow-ups (no wake word) a doubtful one is too. Too short to judge
  ("yes") always passes. Confidently-you requests are added to the profile now and then, so it keeps up
  with your voice. "Forget my voice" deletes it. The phone isn't checked (it's your paired device).
- Measured on LibriSpeech test-clean, 40 speakers: at the default 0.45, 1.5% of your requests missed and
  0.16% of other people accepted.

## WhatsApp
- "Any WhatsApp messages?", "What did Pepper say?", "Tell Happy I'll be ten minutes late." JARVIS reads the
  WhatsApp app for Mac's local chat database (a private snapshot, read-only; columns checked first, so a
  WhatsApp update that changes them is reported rather than misread) and sends through the WhatsApp app
  (`whatsapp://send`, Return), only after you confirm, then checks the database that it went.
- People first, then groups; status updates and hidden chats left out; group senders named. The morning
  greeting can lead with who's waiting on you.
- Needs Full Disk Access (new row in Settings › Permissions). No unofficial client or linked device.

## Email from Mailspring
- Email now comes from **[Mailspring](https://www.getmailspring.com)** instead of Thunderbird. He reads
  Mailspring's local database (`~/Library/Application Support/Mailspring/edgehill.db`) read-only, laid out as
  Mailspring's own sync engine defines it: every account you've added, inbox only (IMAP inbox folders and Gmail's
  inbox label), unread and not drafts, with starred, sender, subject, snippet and newsletter headers. Same top-3
  ranking. "Read me that one" uses the full text Mailspring has downloaded. "Open it" brings Mailspring to the
  front (it has no link to one message, so he says which one).
- Safe while Mailspring is syncing: a read-only connection sees only finished changes; if the database can't
  be opened in place he reads a private copy. No passwords, no plugin, no permission prompt.
- The Thunderbird reader (and its Mork index parser) is gone.

## Email from Thunderbird (replaced by Mailspring, above)
- Email now comes from **Thunderbird** instead of Apple Mail: he reads Thunderbird's local copy of your mail
  (profile from installs.ini / profiles.ini; IMAP and POP/Local inboxes; mbox or maildir), only the newest part
  of each inbox so big mailboxes stay quick. Same top-3 ranking. "Open it" shows the message in Thunderbird.
  No passwords, no add-on, no permission prompt.
- Read / flagged / deleted for IMAP accounts (Gmail included) comes from each folder's `.msf` index, read
  with a new Mork reader: Thunderbird's source shows IMAP offline copies are always written as "read" and never
  updated. Checked against Thunderbird's own test indexes and the edge cases its parser is tested on. Unread
  mail without an offline copy still shows (sender and subject).
- Setup no longer prompts for (or launches) Apple Mail.

## Gestures fixed: ✌️ listening, and the air mouse no longer hijacks your hand
- **✌️ (and the HUD mic) stopped listening at once**: the start chime was picked up by the mic, taken for
  speech, transcribed as nothing, and the conversation ended. Now the chime's audio is discarded, and a
  noise that turns out to be no words keeps him listening for the rest of the window.
- **The air mouse is a mode you ask for** ("air mouse", "air mouse off"): it used to switch itself on
  whenever your hand looked like ☝️ for half a second (often, by accident), then owned the hand: ✋, 👍,
  ✌️, swipes and the volume dial stopped working and pinches became clicks. When it ends, gestures are
  back, and the ✋ that ended it doesn't also fire "stop".

## Faster replies, like talking to a person
- **Instant answers** for everyday commands (time, date, timers, pause / next song, volume, mute, lock):
  done on the Mac in milliseconds, no AI round trip; his brain is told what he did on the next turn.
- **Fast by default**: a quick model at low effort (Claude Code: Haiku, effort low; API: Haiku; ChatGPT:
  low reasoning effort), with Balanced and Thorough in Settings › Intelligence › Replies. Claude Code
  skips loading memory files and bundled skills on every turn.
- **Sooner first words**: a long opening sentence is spoken from its first natural pause; obvious lookups
  get "Checking your calendar." at 0.7 s instead of 1.3 s.
- **Faster transcription**: no timestamps and no second voice-detection pass on short turns.
- **Smarter end of turn**: answer at once when Smart Turn is confident you've finished (≥ 0.7), wait the
  normal pause when it's unsure, and up to 2 s only when you're clearly mid-thought (tuned on the Mac
  self-test, where a cut-off phrase scored 0.59).

## "Show me how" on-screen guidance; a more natural conversation
- **On-screen guidance.** "How do I…?" → he finds the button or menu (Accessibility, with Apple Vision text
  recognition as the fallback), flies a light to it, lassos it with a caption and says why, waits for your
  click, then the next step. Walkthroughs are remembered and help fades: full, then hints, then "you've got
  this". A transparent, click-through layer above every app, on whichever display holds the target.
- **He knows when you've finished.** Smart Turn v3 (open model, 8 MB, ~25 ms) judges the end of your turn from
  your voice instead of a fixed silence: quick replies to short answers, no cutting off mid-thought pauses.
  Features computed in numpy and checked against Whisper's reference implementation.
- **"Sir?" instead of a beep** when you say his name and pause (pre-rendered, so it's instant; never spoken
  over you, and never transcribed as your words).
- **Fillers that fit** ("Checking your calendar.", "Looking through your inbox.") and never repeat back to back
  (fixed a bug where lines containing your title could).
- **Conversation style**: spoken examples instead of adjectives in his instructions, and he's told how his
  last replies opened so he varies them.

## Talk to JARVIS from your iPhone or iPad; companion buttons fixed
- **Companion buttons were unreliable.** Tapping *Show* ran a window call on JARVIS's own event loop that
  could freeze every command for up to 20 s, and after the phone slept iOS could leave a dead connection
  that still looked open, so taps went nowhere silently. Now: the window is shown off the event loop (also
  fixed for the mini panel, the HUD's settings link and the "show" gesture), the link is pinged and
  replaced the moment the app returns to the screen, taps made while reconnecting are delivered after,
  every command is acknowledged by the Mac (button flash + note), and a failing command can't drop the link.
- **Voice in the companion.** Tap the mic and talk: the phone streams audio to the Mac, Whisper transcribes
  it there, and his reply plays on the phone; he keeps listening for follow-ups. Optional "Hey JARVIS"
  while the companion is open, with the screen kept awake; the Mac and the phone never both answer.
- **Secure connection** for the microphone: a private certificate authority made on your Mac, installed on
  each device once as a profile, with a server certificate that renews itself.
- Transcriptions take turns (the Mac's mic and a phone can overlap; Metal speech isn't thread-safe).
- Tests: 15 new unit tests; a 30-step end-to-end test drives an emulated iPhone against the real companion
  server (including a frozen Mac and a fake microphone); the in-app self-test sends real JARVIS speech
  through the phone path over a secure link; the fresh-install check verifies the certificate, the
  profile and an acknowledgement for every command against the installed app.

## Production hardening (overnight)
- **Reliability:** core loops supervised and restarted with backoff; background tasks can't vanish
  silently; a failed reply is spoken, never silence; the plan brain retries a session it can't resume and
  stops a turn that hangs; JARVIS ignores his own voice saying "Jarvis".
- **Quit is honoured** at shutdown, restart and log-out (JARVIS could previously cancel a shutdown).
- **Memory:** voice previews reuse the one loaded voice model (was +325 MB per tap) and apply live.
- **Performance:** idle HUD renders at 30 fps; the camera stream stops while the window is hidden.
- **Visual audit:** one outline icon set (clear mute icon), WCAG AA text contrast, 24 px targets, named and
  tooltipped icon buttons; the automated audit now checks all of these, plus a 3× control contact sheet.
- **Accessibility:** setup progress announced as "Step 3 of 8"; keyboard focus rings; actionable
  "Camera unavailable · Fix in Settings".
- Lint enforced in CI.

## Permissions, hand control, greetings, protocols
- Installer signs JARVIS with a private identity created on your Mac: **permissions survive updates**.
  `--fresh` wipes everything first. **Update JARVIS…** in the menu bar (or "update yourself").
- "Relaunch to apply" for Screen Recording / Accessibility.
- Locking works without Accessibility; walk-away is judged on *you*; returning wakes the screen.
- **Hand control**: one switch for every gesture and the air mouse, off until you ask, auto-off when idle.
- Greetings change angle every time and avoid repeating themselves.
- Nine new protocols and a "More" list on the HUD.

## Real-session fixes
- Hand cursor direction (frames were mirrored twice), fingertip tracking with 1€ smoothing, air mouse.
- True-colour camera with low-light lift; recognition on its own thread.
- Whole-sentence captions synced to the voice; mini JARVIS floating capsule; local-server security guard.

## Voice, gestures, look
- JARVIS voice preset, phrase-level synthesis, spoken-form times and units, latency fillers.
- Swipes, pinch volume dial, hologram spin, attention awareness.
- Full GUI audit across 8 window sizes; captions, dial label and setup layout fixed.

## Foundation
- Native Mac app with graphical onboarding, menu bar, login item, Claude Pro/Max or ChatGPT plan as the
  brain (no API key), on-device wake word, speech recognition, voice, face recognition and gestures.
