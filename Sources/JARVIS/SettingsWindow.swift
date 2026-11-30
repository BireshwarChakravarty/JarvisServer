import AppKit
import AVFoundation
import Contacts
import EventKit
import JarvisCore
import ServiceManagement
import SwiftUI

/// The settings window: voice, Gemini key, brain, permissions. Dark, like the rest of JARVIS.
final class SettingsWindow {
    private var window: NSWindow?
    private let conductor: Conductor
    private let hud: HUDModel
    private let onLook: () -> Void

    init(conductor: Conductor, hud: HUDModel, onLook: @escaping () -> Void) {
        self.conductor = conductor
        self.hud = hud
        self.onLook = onLook
    }

    func show() {
        if window == nil {
            let host = NSHostingController(rootView: SettingsView(conductor: conductor, hud: hud, onLook: onLook))
            let w = NSWindow(contentViewController: host)
            w.title = "JARVIS Settings"
            w.styleMask = [.titled, .closable, .miniaturizable]
            w.setContentSize(NSSize(width: 560, height: 640))
            w.appearance = NSAppearance(named: .darkAqua)
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

final class SettingsModel: ObservableObject {
    @Published var key = ""
    @Published var hasKey = Settings.shared.geminiKey != nil
    @Published var voice = Settings.shared.voice { didSet { Settings.shared.voice = voice } }
    @Published var accent = Settings.shared.accent { didSet { Settings.shared.accent = accent } }
    @Published var mode = Settings.shared.voiceMode { didSet { Settings.shared.voiceMode = mode } }
    @Published var city = Settings.shared.homeCity { didSet { Settings.shared.homeCity = city } }
    @Published var name = Settings.shared.userName { didSet { Settings.shared.userName = name } }
    @Published var address = Settings.shared.address { didSet { Settings.shared.address = address } }
    @Published var localVoice = Settings.shared.localVoiceID { didSet { Settings.shared.localVoiceID = localVoice } }
    @Published var brainModel = Settings.shared.brainModel { didSet { Settings.shared.brainModel = brainModel } }
    @Published var geminiStatus = ""
    @Published var brainStatus = ""
    @Published var testing = false
    @Published var loginItem = SMAppService.mainApp.status == .enabled
    @Published var perms: [String: Bool] = [:]
    @Published var emailProvider = Settings.shared.emailProvider { didSet { Settings.shared.emailProvider = emailProvider } }
    @Published var gmailId = Gmail.shared.clientId
    @Published var gmailSecret = ""
    @Published var gmailStatus = Gmail.shared.signedIn ? "Signed in." : "Not signed in."
    @Published var signingIn = false
    let recorder = Recorder()
    @Published var voiceIDOn = Settings.shared.voiceID
    @Published var strictness = Settings.shared.voiceIDStrictness
    @Published var enrolStep = -1                  // -1: not teaching; 0…4: sentence being read
    @Published var recordings: [[Float]] = []
    @Published var recordingNow = false
    @Published var voiceIDStatus = VoiceID.shared.enrolled ? "JARVIS knows your voice." : "Not set up."
    @Published var briefing = Settings.shared.briefing
    @Published var camera = Settings.shared.camera
    @Published var cameraGestures = Settings.shared.cameraGestures
    @Published var cameraOnlyOwner = Settings.shared.cameraOnlyOwner
    @Published var faceStatus = Camera.shared.knowsOwner ? "JARVIS knows your face." : "Not learnt yet."
    @Published var theme = Settings.shared.theme
    @Published var popUp = Settings.shared.popUp
    @Published var hotkey = Settings.shared.hotkey
    @Published var sounds = Settings.shared.sounds
    @Published var boot = Settings.shared.bootSequence
    @Published var companion = Settings.shared.companion
    @Published var companionHost = ""
    @Published var companionStatus = ""
    @Published var pairing = 0                     // bumps when the pairing code changes

    func refreshPermissions() {
        perms = [
            "Microphone": AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
            "Calendars": EKEventStore.authorizationStatus(for: .event) == .fullAccess,
            "Reminders": EKEventStore.authorizationStatus(for: .reminder) == .fullAccess,
            "Contacts": CNContactStore.authorizationStatus(for: .contacts) == .authorized,
            "Full Disk Access": ReadOnlyDB(path: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Messages/chat.db").path) != nil,
            "Accessibility": Accessibility.trusted,
            "Screen Recording": ScreenReader.allowed,
            "Camera": Camera.permission == .authorized,
            "WhatsApp data": ReadOnlyDB(path: WhatsApp.databasePath) != nil,
            "Mailspring data": ReadOnlyDB(path: Mailspring.databasePath) != nil,
        ]
    }
}

struct SettingsView: View {
    let conductor: Conductor
    let hud: HUDModel
    let onLook: () -> Void
    @StateObject private var m = SettingsModel()

    var body: some View {
        TabView {
            voiceTab.tabItem { Label("Voice", systemImage: "waveform") }
            brainTab.tabItem { Label("Brain", systemImage: "brain") }
            voiceIDTab.tabItem { Label("Voice ID", systemImage: "person.wave.2") }
            cameraTab.tabItem { Label("Camera", systemImage: "camera") }
            permissionsTab.tabItem { Label("Permissions", systemImage: "lock.shield") }
            messagesTab.tabItem { Label("Messages", systemImage: "envelope") }
            phoneTab.tabItem { Label("iPhone", systemImage: "iphone") }
            lookTab.tabItem { Label("Look", systemImage: "circle.hexagongrid") }
            generalTab.tabItem { Label("General", systemImage: "gearshape") }
        }
        .padding(12)
        .frame(minWidth: 540, minHeight: 600)
        .preferredColorScheme(.dark)
        .onAppear { m.refreshPermissions() }
    }

    // MARK: voice

    private var voiceTab: some View {
        Form {
            Section("How JARVIS talks") {
                Picker("Voice", selection: $m.mode) {
                    Text("Natural (Gemini Live)").tag("gemini")
                    Text("On-device").tag("local")
                }
                .pickerStyle(.segmented)
                Text(m.mode == "gemini"
                     ? "A natural, human voice from Google's Gemini Live, with your Claude brain for anything deeper. Needs a free Gemini key and the internet. If it's unavailable, JARVIS uses his on-device voice."
                     : "Everything on this Mac: Apple's speech recognition, Apple's best installed voice, and your Claude brain.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Section("Gemini key") {
                if m.hasKey {
                    HStack {
                        Label("Key saved in your Keychain", systemImage: "checkmark.seal.fill").foregroundStyle(.green)
                        Spacer()
                        Button("Remove") { Settings.shared.setGeminiKey(nil); m.hasKey = false; m.geminiStatus = "" }
                    }
                } else {
                    SecureField("Paste your Gemini API key", text: $m.key)
                    HStack {
                        Button("Save Key") {
                            Settings.shared.setGeminiKey(m.key)
                            m.key = ""
                            m.hasKey = Settings.shared.geminiKey != nil
                        }.disabled(m.key.trimmingCharacters(in: .whitespaces).count < 20)
                        Spacer()
                        Link("Get a free key", destination: URL(string: "https://aistudio.google.com/apikey")!)
                    }
                }
                Picker("Gemini voice", selection: $m.voice) {
                    ForEach(Live.voices, id: \.self) { Text($0).tag($0) }
                }
                Picker("Accent", selection: $m.accent) {
                    ForEach(["British", "Irish", "Scottish", "American", "Indian English"], id: \.self) { Text($0).tag($0) }
                }
                HStack {
                    Button(m.testing ? "Testing…" : "Test Gemini voice") { testGemini() }.disabled(!m.hasKey || m.testing)
                    Text(m.geminiStatus).font(.callout).foregroundStyle(.secondary).lineLimit(3)
                }
                Text("On Google's free tier, conversations may be used to improve Google's products.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("On-device voice") {
                Picker("Voice", selection: $m.localVoice) {
                    Text("Best available").tag("")
                    ForEach(LocalVoice.englishVoices(), id: \.identifier) { v in
                        Text("\(v.name) (\(v.language)\(v.quality == .premium ? ", premium" : v.quality == .enhanced ? ", enhanced" : ""))").tag(v.identifier)
                    }
                }
                HStack {
                    Button("Hear it") { conductor.voice.speak("Good evening, \(Settings.shared.address). All systems are ready.") }
                    Spacer()
                    Text("Better voices: System Settings › Accessibility › Spoken Content › System Voice › Manage Voices.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }

    private func testGemini() {
        guard let key = Settings.shared.geminiKey else { return }
        m.testing = true
        m.geminiStatus = "Connecting…"
        Task {
            let result = await GeminiTest.speak(key: key, audio: conductor.audio, line: "Good evening, \(Settings.shared.address). JARVIS at your service.")
            await MainActor.run { m.geminiStatus = result; m.testing = false }
        }
    }

    // MARK: brain

    private var brainTab: some View {
        Form {
            Section("Claude Code") {
                Text("JARVIS thinks with Claude Code on this Mac, using your own Claude sign-in. Install it once in Terminal, then sign in:")
                    .font(.callout)
                Text("curl -fsSL https://claude.ai/install.sh | bash").font(.system(.body, design: .monospaced)).textSelection(.enabled)
                Text("Then run  claude  once and follow the sign-in.").font(.callout).foregroundStyle(.secondary)
                HStack {
                    Button("Check") { checkBrain() }
                    Button("Ask a test question") { askBrain() }
                    Text(m.brainStatus).font(.callout).foregroundStyle(.secondary).lineLimit(3)
                }
                TextField("Model (blank for Claude Code's default)", text: $m.brainModel)
                Button("Start a fresh conversation") { conductor.brain.forgetConversation() }
            }
        }
        .formStyle(.grouped)
        .onAppear { checkBrain() }
    }

    private func checkBrain() {
        let b = conductor.brain
        DispatchQueue.global().async {
            let path = b.locate()
            let v = b.version()
            DispatchQueue.main.async {
                if let path { m.brainStatus = v.map { "Found \($0) at \(path)" } ?? "Found at \(path), but it didn't answer." }
                else { m.brainStatus = "Claude Code isn't installed yet." }
            }
        }
    }

    private func askBrain() {
        m.brainStatus = "Asking…"
        conductor.brain.ask("Say hello in one short sentence.") { answer, isError in
            m.brainStatus = (isError ? "Problem: " : "Answer: ") + answer
        }
    }

    // MARK: permissions

    private var permissionsTab: some View {
        Form {
            Section("What JARVIS may use") {
                permissionRow("Microphone", "To hear you.", "Privacy_Microphone") {
                    AudioEngine.requestMic { _ in m.refreshPermissions() }
                }
                permissionRow("Calendars", "To read and add events.", "Privacy_Calendars") {
                    Task { try? await conductor.tools.calendarAccess(); await MainActor.run { m.refreshPermissions() } }
                }
                permissionRow("Reminders", "To read and add reminders.", "Privacy_Reminders") {
                    Task { try? await conductor.tools.remindersAccess(); await MainActor.run { m.refreshPermissions() } }
                }
                permissionRow("Contacts", "To find who to message.", "Privacy_Contacts") {
                    Task { _ = await conductor.tools.contactsAccess(); await MainActor.run { m.refreshPermissions() } }
                }
                permissionRow("Full Disk Access", "Only to read your messages, WhatsApp and Mailspring mail.", "Privacy_AllFiles", request: nil)
                permissionRow("Screen Recording", "To read your screen when you ask.", "Privacy_ScreenCapture") {
                    ScreenReader.ask(); m.refreshPermissions()
                }
                permissionRow("Accessibility", "To use apps for you (do it for me) and press Send.", "Privacy_Accessibility") {
                    Accessibility.ask(); m.refreshPermissions()
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Automation").font(.headline)
                    Text("macOS asks the first time JARVIS controls Music, Messages or System Events. If you said no, turn JARVIS on under Automation.")
                        .font(.callout).foregroundStyle(.secondary)
                    Button("Open Automation settings") { openPrivacy("Privacy_Automation") }
                }
                Button("Refresh") { m.refreshPermissions() }
            }
        }
        .formStyle(.grouped)
    }

    private func permissionRow(_ name: String, _ why: String, _ pane: String, request: (() -> Void)?) -> some View {
        HStack {
            Image(systemName: m.perms[name] == true ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(m.perms[name] == true ? .green : .secondary)
            VStack(alignment: .leading) {
                Text(name)
                Text(why).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if m.perms[name] != true {
                if let request { Button("Allow") { request() } }
                Button("Open Settings") { openPrivacy(pane) }
            }
        }
    }

    private func openPrivacy(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") { NSWorkspace.shared.open(url) }
    }

    // MARK: Voice ID

    private var voiceIDTab: some View {
        Form {
            Section("Only your voice") {
                Text("Teach JARVIS your voice and he'll ignore “Jarvis” from the TV or anyone else. It's learnt and kept on this Mac only.")
                    .font(.callout).foregroundStyle(.secondary)
                if m.enrolStep >= 0 {
                    Text("Sentence \(m.enrolStep + 1) of \(VoiceID.sentences.count). Read this aloud, at your normal distance from the Mac:")
                        .font(.callout)
                    Text("“\(VoiceID.sentences[m.enrolStep])”").font(.title3.weight(.medium)).padding(.vertical, 4)
                    HStack {
                        Button(m.recordingNow ? "Listening…" : "Record") { recordSentence() }.disabled(m.recordingNow)
                        Button("Cancel") { m.enrolStep = -1; m.recordings = []; conductor.enrolling = false }
                    }
                } else {
                    HStack {
                        Button(VoiceID.shared.enrolled ? "Teach again" : "Teach JARVIS my voice") {
                            m.recordings = []; m.enrolStep = 0; conductor.enrolling = true
                        }
                        if VoiceID.shared.enrolled {
                            Button("Test it") { testVoice() }.disabled(m.recordingNow)
                            Button("Forget my voice") { VoiceID.shared.forget(); m.voiceIDOn = false; m.voiceIDStatus = "Not set up." }
                        }
                    }
                }
                Text(m.voiceIDStatus).font(.callout).foregroundStyle(.secondary)
                if VoiceID.shared.enrolled {
                    Toggle("Answer only my voice", isOn: Binding(get: { m.voiceIDOn }, set: { m.voiceIDOn = $0; Settings.shared.voiceID = $0 }))
                    Picker("How strict", selection: Binding(get: { m.strictness }, set: { m.strictness = $0; Settings.shared.voiceIDStrictness = $0 })) {
                        Text("Relaxed").tag("relaxed"); Text("Normal").tag("normal"); Text("Strict").tag("strict")
                    }
                    .pickerStyle(.segmented)
                    Text("If he sometimes ignores you, choose Relaxed (or teach him again in the room where you use him). If others still wake him, choose Strict.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .onDisappear { if m.enrolStep >= 0 { m.enrolStep = -1; conductor.enrolling = false } }
    }

    private func recordSentence() {
        m.recordingNow = true
        m.recorder.start(conductor.audio)
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.5) {
            let r = m.recorder.stop(conductor.audio)
            m.recordingNow = false
            m.recordings.append(r)
            if m.enrolStep + 1 < VoiceID.sentences.count {
                m.enrolStep += 1
            } else {
                m.enrolStep = -1
                conductor.enrolling = false
                if VoiceID.shared.learn(m.recordings) {
                    m.voiceIDOn = true
                    m.voiceIDStatus = "Learnt. JARVIS now answers only your voice."
                } else {
                    m.voiceIDStatus = "There wasn't enough clear speech in those recordings; please try again somewhere quieter."
                }
                m.recordings = []
            }
        }
    }

    private func testVoice() {
        m.recordingNow = true
        m.voiceIDStatus = "Say anything for three seconds…"
        conductor.enrolling = true
        m.recorder.start(conductor.audio)
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.2) {
            let r = m.recorder.stop(conductor.audio)
            conductor.enrolling = false
            m.recordingNow = false
            guard let p = VoiceID.shared.print, let score = p.score(r) else {
                m.voiceIDStatus = "I didn't hear enough speech; try again."
                return
            }
            let need = p.threshold(VoicePrint.Strictness(rawValue: Settings.shared.voiceIDStrictness) ?? .normal)
            m.voiceIDStatus = score >= need ? String(format: "That's you (match %.2f, needs %.2f).", score, need)
                                            : String(format: "That didn't sound like you (match %.2f, needs %.2f).", score, need)
        }
    }

    // MARK: camera

    private var cameraTab: some View {
        Form {
            Section("Camera") {
                Toggle("Use the camera", isOn: Binding(get: { m.camera }, set: { on in
                    m.camera = on; Settings.shared.camera = on
                    if on { Camera.shared.start() } else { Camera.shared.stop() }
                }))
                Text("Off unless you switch it on. Frames are looked at on this Mac a few times a second and never kept or sent anywhere. The camera light stays on while it's in use.")
                    .font(.caption).foregroundStyle(.secondary)
                if let p = Camera.shared.problem { Label(p, systemImage: "exclamationmark.circle").foregroundStyle(.orange) }
            }
            if m.camera {
                Section("Presence") {
                    Text("JARVIS notices when you sit down: the first time each morning, that's when he gives the briefing.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Section("Recognise me") {
                    HStack {
                        Button(Camera.shared.knowsOwner ? "Learn my face again" : "Learn my face") {
                            m.faceStatus = "Look at the camera for a few seconds…"
                            Camera.shared.learnOwner { ok in
                                m.faceStatus = ok ? "Learnt. JARVIS knows your face." : "I couldn't see your face clearly; try again facing the camera in good light."
                            }
                        }
                        if Camera.shared.knowsOwner { Button("Forget my face") { Camera.shared.forgetOwner(); m.faceStatus = "Forgotten." } }
                    }
                    Text(m.faceStatus).font(.callout).foregroundStyle(.secondary)
                    Toggle("Answer only when I'm at the Mac", isOn: Binding(get: { m.cameraOnlyOwner }, set: { m.cameraOnlyOwner = $0; Settings.shared.cameraOnlyOwner = $0 }))
                        .disabled(!Camera.shared.knowsOwner)
                }
                Section("Hand gestures") {
                    Toggle("Hand gestures", isOn: Binding(get: { m.cameraGestures }, set: { m.cameraGestures = $0; Settings.shared.cameraGestures = $0 }))
                    Text("✋ Open palm: stop talking. 👍 Thumb up: yes. 👎 Thumb down: no. Hold the gesture for half a second.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: iPhone companion

    private var phoneTab: some View {
        let (local, tail) = Companion.addresses()
        let hosts = tail + local
        let host = hosts.contains(m.companionHost) ? m.companionHost : (hosts.first ?? "")
        return Form {
            Section("iPhone companion") {
                Toggle("Let my iPhone talk to JARVIS", isOn: Binding(get: { m.companion }, set: { on in
                    m.companion = on; Settings.shared.companion = on
                    if on {
                        do { try Companion.shared.start(); m.companionStatus = "" }
                        catch { m.companionStatus = error.localizedDescription; m.companion = false; Settings.shared.companion = false }
                    } else { Companion.shared.stop() }
                }))
                Text("JARVIS serves a small page to your phone: type, or tap the microphone on the keyboard to dictate, and the answer appears there (and can be read aloud on the phone). Only a phone that scanned this code can use it.")
                    .font(.caption).foregroundStyle(.secondary)
                if !m.companionStatus.isEmpty { Label(m.companionStatus, systemImage: "exclamationmark.circle").foregroundStyle(.orange) }
            }
            if m.companion {
                Section("Pair your iPhone") {
                    if hosts.isEmpty {
                        Text("This Mac isn't on a network right now.").foregroundStyle(.orange)
                    } else {
                        if hosts.count > 1 {
                            Picker("Address", selection: Binding(get: { host }, set: { m.companionHost = $0 })) {
                                ForEach(hosts, id: \.self) { h in Text(h.hasPrefix("100.") ? "\(h) (Tailscale: works anywhere)" : "\(h) (home network)").tag(h) }
                            }
                        }
                        let url = m.pairing >= 0 ? Companion.shared.url(host: host) : ""
                        HStack(alignment: .top, spacing: 16) {
                            if let img = Companion.qr(url) {
                                Image(nsImage: img).interpolation(.none).resizable().frame(width: 180, height: 180)
                                    .padding(8).background(Color.white).clipShape(RoundedRectangle(cornerRadius: 8))
                            }
                            VStack(alignment: .leading, spacing: 8) {
                                Text("1. Open the Camera on your iPhone and point it at the code.")
                                Text("2. Open the link in Safari.")
                                Text("3. Share › Add to Home Screen, for a JARVIS app icon.")
                                Text(host.hasPrefix("100.") ? "With Tailscale on both, it works from anywhere." : "Your phone must be on the same Wi-Fi. Install Tailscale on both to use it anywhere.")
                                    .font(.caption).foregroundStyle(.secondary)
                            }.font(.callout)
                        }
                    }
                    Button("New pairing code (unpairs other phones)") { Companion.shared.newToken(); m.pairing += 1 }
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: messages

    private var messagesTab: some View {
        Form {
            Section("Email") {
                Picker("Email", selection: $m.emailProvider) {
                    Text("Not set up").tag("")
                    Text("Gmail").tag("gmail")
                    Text("Mailspring").tag("mailspring")
                }
                .pickerStyle(.segmented)
                if m.emailProvider == "gmail" { gmailSection }
                if m.emailProvider == "mailspring" {
                    statusLine(Mailspring.installed, Mailspring.installed ? "Mailspring is installed." : "Mailspring isn't installed.")
                    statusLine(m.perms["Mailspring data"] == true, m.perms["Mailspring data"] == true ? "JARVIS can read your Mailspring mail." : "To read your mail, JARVIS needs Full Disk Access (Permissions tab).")
                    Text("Mailspring can't be told to send by another app, so JARVIS opens a ready-to-send draft and, with Accessibility allowed, presses Send for you, then checks it went.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("WhatsApp") {
                statusLine(WhatsApp.installed, WhatsApp.installed ? "WhatsApp for Mac is installed." : "Install WhatsApp from the Mac App Store and sign in.")
                statusLine(m.perms["WhatsApp data"] == true, m.perms["WhatsApp data"] == true ? "JARVIS can read your WhatsApp messages." : "To read WhatsApp, JARVIS needs Full Disk Access (Permissions tab).")
                statusLine(m.perms["Accessibility"] == true, m.perms["Accessibility"] == true ? "JARVIS can press Send in WhatsApp." : "To send by himself, JARVIS needs Accessibility (Permissions tab).")
                Text("JARVIS reads WhatsApp messages and sends to people (not groups yet), always asking you first.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("iMessage and texts") {
                statusLine(m.perms["Full Disk Access"] == true, m.perms["Full Disk Access"] == true ? "JARVIS can read your messages." : "To read messages, JARVIS needs Full Disk Access (Permissions tab).")
            }
        }
        .formStyle(.grouped)
        .onAppear { m.refreshPermissions() }
    }

    private func statusLine(_ ok: Bool, _ text: String) -> some View {
        Label(text, systemImage: ok ? "checkmark.circle.fill" : "exclamationmark.circle")
            .foregroundStyle(ok ? Color.green : Color.orange)
    }

    @ViewBuilder private var gmailSection: some View {
        Text("JARVIS uses your own free Google Cloud credentials (a “Desktop app” OAuth client). The Setup Guide walks through making them in about five minutes.")
            .font(.callout).foregroundStyle(.secondary)
        TextField("Client ID", text: $m.gmailId)
        SecureField(Gmail.shared.clientSecret.isEmpty ? "Client secret" : "Client secret (saved)", text: $m.gmailSecret)
        HStack {
            Button("Save") {
                Gmail.shared.saveCredentials(id: m.gmailId, secret: m.gmailSecret.isEmpty ? Gmail.shared.clientSecret : m.gmailSecret)
                m.gmailSecret = ""
                m.gmailStatus = "Saved. Now sign in."
            }
            .disabled(m.gmailId.trimmingCharacters(in: .whitespaces).isEmpty)
            Button(m.signingIn ? "Waiting for the browser…" : "Sign in with Google") {
                m.signingIn = true
                m.gmailStatus = "Finish signing in in your browser."
                Task {
                    do {
                        let who = try await Gmail.shared.signIn()
                        await MainActor.run { m.gmailStatus = "Signed in as \(who)."; m.signingIn = false }
                    } catch {
                        await MainActor.run { m.gmailStatus = error.localizedDescription; m.signingIn = false }
                    }
                }
            }
            .disabled(m.signingIn || Gmail.shared.clientId.isEmpty)
            if Gmail.shared.signedIn { Button("Sign out") { Gmail.shared.signOut(); m.gmailStatus = "Signed out." } }
        }
        Text(m.gmailStatus).font(.callout).foregroundStyle(.secondary)
        Link("Open Google Cloud console", destination: URL(string: "https://console.cloud.google.com/auth/clients")!)
    }

    // MARK: look

    private var lookTab: some View {
        Form {
            Section("Theme") {
                Picker("Theme", selection: Binding(get: { m.theme }, set: { m.theme = $0; hud.setTheme(Theme.named($0)) })) {
                    ForEach(Theme.all) { Text($0.name).tag($0.id) }
                }
                Text(Theme.named(m.theme).blurb).font(.callout).foregroundStyle(.secondary)
                CoreView(theme: Theme.named(m.theme), phase: .speaking, levels: { (0.4, 0.5) })
                    .frame(height: 170)
                    .padding(10)
                    .frame(maxWidth: .infinity)
                    .background(Backdrop(theme: Theme.named(m.theme)))
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            Section("HUD") {
                Toggle("Pop up when you say “Jarvis”", isOn: Binding(get: { m.popUp }, set: { m.popUp = $0; Settings.shared.popUp = $0 }))
                Toggle("Talk shortcut: ⌥Space", isOn: Binding(get: { m.hotkey }, set: { m.hotkey = $0; Settings.shared.hotkey = $0; onLook() }))
                Toggle("Interface sounds", isOn: Binding(get: { m.sounds }, set: { m.sounds = $0; Settings.shared.sounds = $0 }))
                Toggle("Start-up sequence and greeting", isOn: Binding(get: { m.boot }, set: { m.boot = $0; Settings.shared.bootSequence = $0 }))
                Text("Open the full HUD or the mini panel from the menu bar. ⌥Space talks to JARVIS, stops him while he speaks, and ends a Gemini conversation.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    // MARK: general

    private var generalTab: some View {
        Form {
            Section("You") {
                TextField("Your name (optional)", text: $m.name)
                TextField("How JARVIS addresses you", text: $m.address)
                TextField("Home city (for the weather)", text: $m.city)
            }
            Section("Smart home") {
                TextField("Shortcuts folder for the home", text: Binding(get: { Settings.shared.homeFolder }, set: { Settings.shared.homeFolder = $0 }))
                Text("JARVIS controls your home through Shortcuts: make shortcuts with Home actions (\u{201C}Lights Off\u{201D}, \u{201C}Good Night\u{201D}, \u{201C}Bedroom AC On\u{201D}) in this folder, then just ask. Apple doesn't let other apps control HomeKit directly.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Morning briefing") {
                Toggle("Brief me the first time I'm at the Mac each morning", isOn: Binding(get: { m.briefing }, set: { m.briefing = $0; Settings.shared.briefing = $0 }))
                Text("Between 05:00 and noon, once a day: weather, today's calendar and reminders, what's unread, and the headlines. Say “Good morning” or “Brief me” any time.")
                    .font(.caption).foregroundStyle(.secondary)
                Button("Brief me now") { conductor.giveBriefing() }
            }
            Section("JARVIS") {
                Toggle("Open JARVIS when you log in", isOn: Binding(get: { m.loginItem }, set: { on in
                    do {
                        if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                    } catch { Log.warn("app", "login item: \(error.localizedDescription)") }
                    m.loginItem = SMAppService.mainApp.status == .enabled
                }))
                LabeledContent("Version", value: "\(AppInfo.version) (\(AppInfo.build))")
                Button("Show the log") { NSWorkspace.shared.open(Log.file) }
            }
        }
        .formStyle(.grouped)
    }
}

/// The Settings "Test" button: Gemini says one line in the chosen voice.
enum GeminiTest {
    static func speak(key: String, audio: AudioEngine, line: String) async -> String {
        var bytes = 0
        var done = false
        var lastError = ""
        var tried: [String] = []
        for model in [LiveConversation.preferredModel] + Live.models where !done && !tried.contains(model) {
            tried.append(model)
            let s = GeminiSocket()
            s.onEvent = { e in
                switch e {
                case .audio(let d, let rate): bytes += d.count; audio.play(pcm16: d, rate: rate)
                case .turnComplete: done = true
                default: break
                }
            }
            let cfg = Live.Config(model: model, voice: Settings.shared.voice,
                                  instructions: "You are JARVIS. Speak with a refined \(Settings.shared.accent) accent. Say exactly what you're asked to say, nothing else.",
                                  tools: [])
            do {
                try await s.connect(key: key, config: cfg)
                s.send(Live.text("Say exactly this: \(line)"))
                for _ in 0..<150 where !done { try? await Task.sleep(nanoseconds: 100_000_000) }
                s.close()
                if bytes > 0 {
                    LiveConversation.preferredModel = model
                    return "Working: \(model), voice \(Settings.shared.voice)."
                }
                lastError = "Connected to \(model) but no voice came back."
            } catch let f as GeminiSocket.Failure {
                lastError = Live.explain(f.kind) + " (\(f.description.prefix(120)))"
                if f.kind != .model && f.kind != .setup { break }
            } catch {
                lastError = error.localizedDescription
                break
            }
        }
        return lastError
    }
}
