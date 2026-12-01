import AppKit
import AVFoundation
import Contacts
import EventKit
import JarvisCore
import ServiceManagement
import Speech
import SwiftUI

/// JARVIS's settings, the standard macOS way: a sidebar of sections, each a native form.
final class SettingsWindow {
    private var window: NSWindow?
    /// The window itself (for the showcase).
    var nsWindow: NSWindow? { window }
    private let conductor: Conductor
    private let hud: HUDModel
    private let onLook: () -> Void
    let model = SettingsModel()
    /// Runs the first-run setup again.
    var openSetup: (() -> Void)?

    init(conductor: Conductor, hud: HUDModel, onLook: @escaping () -> Void) {
        self.conductor = conductor
        self.hud = hud
        self.onLook = onLook
    }

    func show(_ pane: SettingsModel.Pane? = nil) {
        if let pane { model.pane = pane }
        if window == nil {
            let view = SettingsView(conductor: conductor, hud: hud, m: model, onLook: onLook, onSetup: { [weak self] in self?.openSetup?() })
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 560),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
            w.title = "JARVIS Settings"
            w.titlebarAppearsTransparent = true
            w.toolbarStyle = .unified
            w.contentView = NSHostingView(rootView: view)
            w.contentMinSize = NSSize(width: 700, height: 480)
            w.appearance = NSAppearance(named: .darkAqua)
            w.isReleasedWhenClosed = false
            w.setFrameAutosaveName("JARVIS settings window")
            if !w.setFrameUsingName("JARVIS settings window") { w.center() }
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        model.refreshPermissions()
    }
}

final class SettingsModel: ObservableObject {
    enum Pane: String, CaseIterable, Identifiable {
        case general, voice, brain, permissions, voiceID, camera, messages, iphone
        var id: String { rawValue }
        var title: String {
            switch self {
            case .general: return "General"
            case .voice: return "Voice"
            case .brain: return "Brain"
            case .permissions: return "Permissions"
            case .voiceID: return "Voice ID"
            case .camera: return "Camera"
            case .messages: return "Messages & Mail"
            case .iphone: return "iPhone"
            }
        }
        var symbol: String {
            switch self {
            case .general: return "gearshape"
            case .voice: return "waveform"
            case .brain: return "sparkles"
            case .permissions: return "hand.raised"
            case .voiceID: return "person.wave.2"
            case .camera: return "camera"
            case .messages: return "envelope"
            case .iphone: return "iphone"
            }
        }
        var tint: Color {
            switch self {
            case .general: return .gray
            case .voice: return .pink
            case .brain: return .orange
            case .permissions: return .blue
            case .voiceID: return .purple
            case .camera: return .green
            case .messages: return .cyan
            case .iphone: return .indigo
            }
        }
    }

    /// For snapshots: nothing is read from, or saved to, the system.
    var live = true

    @Published var pane: Pane? = .general
    @Published var key = ""
    @Published var hasKey = Settings.shared.geminiKey != nil
    @Published var voice = Settings.shared.voice { didSet { guard live else { return }; Settings.shared.voice = voice } }
    @Published var accent = Settings.shared.accent { didSet { guard live else { return }; Settings.shared.accent = accent } }
    @Published var mode = Settings.shared.voiceMode { didSet { guard live else { return }; Settings.shared.voiceMode = mode } }
    @Published var city = Settings.shared.homeCity { didSet { guard live else { return }; Settings.shared.homeCity = city } }
    @Published var name = Settings.shared.userName { didSet { guard live else { return }; Settings.shared.userName = name } }
    @Published var address = Settings.shared.address { didSet { guard live else { return }; Settings.shared.address = address } }
    @Published var localVoice = Settings.shared.localVoiceID { didSet { guard live else { return }; Settings.shared.localVoiceID = localVoice } }
    @Published var brainModel = Settings.shared.brainModel { didSet { guard live else { return }; Settings.shared.brainModel = brainModel } }
    @Published var homeFolder = Settings.shared.homeFolder { didSet { guard live else { return }; Settings.shared.homeFolder = homeFolder } }
    @Published var listening = Settings.shared.listening
    @Published var geminiStatus = ""
    @Published var brainStatus = ""
    @Published var brainOK: Bool?
    @Published var testing = false
    @Published var loginItem = SMAppService.mainApp.status == .enabled
    @Published var granted: [Perm: Bool] = [:]
    @Published var whatsAppData = false
    @Published var mailspringData = false
    @Published var emailProvider = Settings.shared.emailProvider { didSet { guard live else { return }; Settings.shared.emailProvider = emailProvider } }
    @Published var gmailId = Gmail.shared.clientId
    @Published var gmailSecret = ""
    @Published var gmailStatus = Gmail.shared.signedIn ? "Signed in." : "Not signed in."
    @Published var signingIn = false
    let recorder = Recorder()
    @Published var voiceIDOn = Settings.shared.voiceID { didSet { guard live else { return }; Settings.shared.voiceID = voiceIDOn } }
    @Published var strictness = Settings.shared.voiceIDStrictness { didSet { guard live else { return }; Settings.shared.voiceIDStrictness = strictness } }
    @Published var enrolStep = -1
    @Published var recordings: [[Float]] = []
    @Published var recordingNow = false
    @Published var voiceIDStatus = VoiceID.shared.enrolled ? "JARVIS knows your voice." : "Not set up."
    @Published var briefing = Settings.shared.briefing { didSet { guard live else { return }; Settings.shared.briefing = briefing } }
    @Published var camera = Settings.shared.camera
    @Published var cameraGestures = Settings.shared.cameraGestures { didSet { guard live else { return }; Settings.shared.cameraGestures = cameraGestures } }
    @Published var cameraOnlyOwner = Settings.shared.cameraOnlyOwner { didSet { guard live else { return }; Settings.shared.cameraOnlyOwner = cameraOnlyOwner } }
    @Published var faceStatus = Camera.shared.knowsOwner ? "JARVIS knows your face." : "Not learnt yet."
    @Published var popUp = Settings.shared.popUp { didSet { guard live else { return }; Settings.shared.popUp = popUp } }
    @Published var hotkey = Settings.shared.hotkey
    @Published var sounds = Settings.shared.sounds { didSet { guard live else { return }; Settings.shared.sounds = sounds } }
    @Published var greeting = Settings.shared.bootSequence { didSet { guard live else { return }; Settings.shared.bootSequence = greeting } }
    @Published var companion = Settings.shared.companion
    @Published var companionHost = ""
    @Published var companionStatus = ""
    @Published var pairing = 0

    func refreshPermissions() {
        guard live else { return }
        var g: [Perm: Bool] = [:]
        for p in Perm.allCases { g[p] = p.granted }
        if g != granted { granted = g }
        whatsAppData = ReadOnlyDB(path: WhatsApp.databasePath) != nil
        mailspringData = ReadOnlyDB(path: Mailspring.databasePath) != nil
    }
}

struct SettingsView: View {
    let conductor: Conductor
    @ObservedObject var hud: HUDModel
    @ObservedObject var m: SettingsModel
    let onLook: () -> Void
    var onSetup: () -> Void = {}
    let tick = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    var body: some View {
        NavigationSplitView {
            List(SettingsModel.Pane.allCases, selection: $m.pane) { p in
                Label {
                    Text(p.title)
                } icon: {
                    Image(systemName: p.symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
                        .frame(width: 22, height: 22).background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(p.tint.gradient))
                }
                .tag(p)
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 210)
        } detail: {
            Group {
                switch m.pane ?? .general {
                case .general: general
                case .voice: voicePane
                case .brain: brainPane
                case .permissions: permissionsPane
                case .voiceID: voiceIDPane
                case .camera: cameraPane
                case .messages: messagesPane
                case .iphone: phonePane
                }
            }
            .formStyle(.grouped)
            .navigationTitle((m.pane ?? .general).title)
        }
        .preferredColorScheme(.dark)
        .tint(hud.theme.his)
        .onAppear { m.refreshPermissions() }
        .onReceive(tick) { _ in if m.pane == .permissions || m.pane == .messages { m.refreshPermissions() } }
    }

    // MARK: general

    private var general: some View {
        Form {
            Section("You") {
                TextField("Your name", text: $m.name, prompt: Text("Optional"))
                Picker("JARVIS calls you", selection: $m.address) {
                    Text("Sir").tag("sir")
                    Text("Ma'am").tag("ma'am")
                    let n = m.name.trimmingCharacters(in: .whitespaces)
                    if !n.isEmpty { Text(n).tag(n) }
                    if m.address != "sir" && m.address != "ma'am" && m.address != n { Text(m.address).tag(m.address) }
                }
                TextField("Home city", text: $m.city, prompt: Text("For the weather"))
            }
            Section("Appearance") {
                Picker("Light", selection: Binding(get: { hud.theme.id }, set: { hud.setTheme(Theme.named($0)); onLook() })) {
                    ForEach(Theme.all) { t in
                        Label { Text(t.name) } icon: { Circle().fill(t.his).frame(width: 10, height: 10) }.tag(t.id)
                    }
                }
                Toggle("Show captions at the top of the screen while JARVIS is hidden", isOn: $m.popUp)
                Toggle("Interface sounds", isOn: $m.sounds)
                Toggle("Greet me when JARVIS starts", isOn: $m.greeting)
            }
            Section {
                Toggle("Listen for “Jarvis”", isOn: Binding(get: { m.listening }, set: { m.listening = $0; conductor.setListening($0) }))
                Toggle("Keyboard shortcuts: ⌥Space to talk, ⌥⌘Space to type", isOn: Binding(get: { m.hotkey }, set: { m.hotkey = $0; Settings.shared.hotkey = $0; onLook() }))
            } header: { Text("Listening") }
            Section {
                Toggle("Morning briefing", isOn: $m.briefing)
                Button("Brief me now") { conductor.giveBriefing() }
            } header: { Text("Mornings") } footer: {
                Text("The first time you're at the Mac between 05:00 and noon: the weather, your day, what's unread and the headlines. Say “Good morning” any time.")
            }
            Section {
                TextField("Shortcuts folder", text: $m.homeFolder)
            } header: { Text("Home") } footer: {
                Text("JARVIS runs the shortcuts in this Shortcuts folder by name, like “Living Room Lights Off”.")
            }
            Section("JARVIS") {
                Toggle("Open at login", isOn: Binding(get: { m.loginItem }, set: { on in
                    do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } }
                    catch { Log.warn("app", "login item: \(error.localizedDescription)") }
                    m.loginItem = SMAppService.mainApp.status == .enabled
                }))
                LabeledContent("Version", value: "\(AppInfo.version) (\(AppInfo.build))")
                HStack {
                    Button("Run setup again") { onSetup() }
                    Button("Show the log") { NSWorkspace.shared.open(Log.file) }
                }
            }
        }
    }

    // MARK: voice

    private var voicePane: some View {
        Form {
            Section {
                Picker("Voice", selection: $m.mode) {
                    Text("Natural (Gemini)").tag("gemini")
                    Text("On-device").tag("local")
                }
                .pickerStyle(.segmented)
            } footer: {
                Text(m.mode == "gemini"
                     ? "Everything JARVIS says uses Gemini's natural voice. If it's unavailable, he uses the on-device voice until it's back."
                     : "Private and offline: Apple's best voice installed on this Mac.")
            }
            Section {
                if m.hasKey {
                    LabeledContent("Gemini key") {
                        HStack {
                            Label("Saved in your Keychain", systemImage: "checkmark.seal.fill").foregroundStyle(.green)
                            Button("Remove") { Settings.shared.setGeminiKey(nil); m.hasKey = false; m.geminiStatus = "" }
                        }
                    }
                } else {
                    SecureField("Gemini key", text: $m.key, prompt: Text("Paste your key"))
                    HStack {
                        Button("Save Key") { Settings.shared.setGeminiKey(m.key); m.key = ""; m.hasKey = Settings.shared.geminiKey != nil }
                            .disabled(m.key.trimmingCharacters(in: .whitespaces).count < 20)
                        Spacer()
                        Link("Get a free key", destination: URL(string: "https://aistudio.google.com/apikey")!)
                    }
                }
                Picker("Gemini voice", selection: $m.voice) { ForEach(Live.voices, id: \.self) { Text($0).tag($0) } }
                Picker("Accent", selection: $m.accent) {
                    ForEach(["British", "Irish", "Scottish", "American", "Indian English"], id: \.self) { Text($0).tag($0) }
                }
                HStack {
                    Button(m.testing ? "Listening…" : "Hear the natural voice") { testGemini() }.disabled(!m.hasKey || m.testing)
                    Text(m.geminiStatus).foregroundStyle(.secondary).lineLimit(2)
                }
            } header: { Text("Natural voice") } footer: {
                Text("On Google's free tier, conversations may be used to improve Google's products.")
            }
            Section {
                Picker("Voice", selection: $m.localVoice) {
                    Text("Best available").tag("")
                    ForEach(LocalVoice.englishVoices(), id: \.identifier) { v in
                        Text("\(v.name) (\(v.language))\(v.quality == .premium ? " · premium" : v.quality == .enhanced ? " · enhanced" : "")").tag(v.identifier)
                    }
                }
                Button("Hear the on-device voice") { conductor.voice.local.speak("Good evening, \(Settings.shared.address). All systems are ready.") }
            } header: { Text("On-device voice") } footer: {
                Text("Better voices: System Settings › Accessibility › Spoken Content › System Voice › Manage Voices.")
            }
        }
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

    private var brainPane: some View {
        Form {
            Section {
                LabeledContent("Claude Code") {
                    HStack {
                        if let ok = m.brainOK { Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.circle.fill").foregroundStyle(ok ? .green : .orange) }
                        Text(m.brainStatus.isEmpty ? "Checking…" : m.brainStatus).foregroundStyle(.secondary)
                    }
                }
                HStack {
                    Button("Check") { checkBrain() }
                    Button("Ask a test question") { askBrain() }
                    if m.brainOK == false {
                        Spacer()
                        Button("Install in Terminal") { Onboarding.terminal("curl -fsSL https://claude.ai/install.sh | bash") }
                        Button("Sign in in Terminal") { Onboarding.terminal("claude") }
                    }
                }
            } footer: {
                Text("JARVIS thinks with Claude Code on this Mac, using your own Claude plan: answers, research, your files, and doing things for you.")
            }
            Section("Advanced") {
                TextField("Model", text: $m.brainModel, prompt: Text("Claude Code's default"))
                Button("Start a fresh conversation") { conductor.brain.forgetConversation() }
            }
        }
        .onAppear { if m.live { checkBrain() } }
    }

    private func checkBrain() {
        let b = conductor.brain
        DispatchQueue.global().async {
            let path = b.locate()
            let v = b.version()
            DispatchQueue.main.async {
                if path != nil { m.brainStatus = v.map { "Version \($0.components(separatedBy: " ").first ?? $0)" } ?? "Installed, but it didn't answer"; m.brainOK = v != nil }
                else { m.brainStatus = "Not installed"; m.brainOK = false }
            }
        }
    }

    private func askBrain() {
        m.brainStatus = "Asking…"
        conductor.brain.ask("Say hello in one short sentence.") { answer, isError in
            m.brainStatus = isError ? answer : "“\(answer)”"
            m.brainOK = !isError
        }
    }

    // MARK: permissions

    private var permissionsPane: some View {
        Form {
            ForEach(Perm.Group.allCases, id: \.rawValue) { g in
                Section(g.rawValue) {
                    ForEach(Perm.allCases.filter { $0.group == g }) { p in
                        LabeledContent {
                            if m.granted[p] == true {
                                Label("Allowed", systemImage: "checkmark.circle.fill").foregroundStyle(.green).labelStyle(.titleAndIcon)
                            } else {
                                HStack {
                                    if p.repairable {
                                        Button("Repair") { p.repair() }.help("If the switch in System Settings won't stay on: clear JARVIS's entry and ask again")
                                    }
                                    Button(m.live && !p.askable ? "Open Settings" : "Allow") { request(p) }
                                }
                            }
                        } label: {
                            Label { VStack(alignment: .leading, spacing: 2) { Text(p.title); Text(p.why).font(.caption).foregroundStyle(.secondary) } }
                                icon: { Image(systemName: p.symbol) }
                        }
                    }
                }
            }
            Section {
                LabeledContent("Controlling other apps") { Button("Open Settings") { openPrivacy("Privacy_Automation") } }
            } header: { Text("Automation") } footer: {
                Text("macOS asks the first time JARVIS controls Music, Messages or System Events. If you said no, turn JARVIS on under Automation.")
            }
        }
    }

    private func request(_ p: Perm) {
        let refresh = { DispatchQueue.main.async { m.refreshPermissions() } }
        guard p.askable else { p.openSettings(); return }
        switch p {
        case .microphone: AudioEngine.requestMic { ok in refresh(); if ok { conductor.beginHearing() } }
        case .speech: SFSpeechRecognizer.requestAuthorization { _ in refresh() }
        case .calendars: Task { try? await conductor.tools.calendarAccess(); refresh() }
        case .reminders: Task { try? await conductor.tools.remindersAccess(); refresh() }
        case .contacts: Task { _ = await conductor.tools.contactsAccess(); refresh() }
        // macOS shows its own prompt only the first time; open the right page every time
        case .accessibility: Accessibility.ask(); refresh(); DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { p.openSettings() }
        case .screen: ScreenReader.ask(); refresh(); DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { p.openSettings() }
        case .camera: AVCaptureDevice.requestAccess(for: .video) { _ in refresh() }
        case .files: p.openSettings()
        }
    }

    private func openPrivacy(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") { NSWorkspace.shared.open(url) }
    }

    // MARK: Voice ID

    private var voiceIDPane: some View {
        Form {
            Section {
                if m.enrolStep >= 0 {
                    Text("Sentence \(m.enrolStep + 1) of \(VoiceID.sentences.count). Read it aloud at your normal distance from the Mac:").foregroundStyle(.secondary)
                    Text("“\(VoiceID.sentences[m.enrolStep])”").font(.title3)
                    HStack {
                        Button(m.recordingNow ? "Listening…" : "Record") { recordSentence() }.disabled(m.recordingNow).buttonStyle(.borderedProminent)
                        Button("Cancel") { m.enrolStep = -1; m.recordings = []; conductor.enrolling = false }
                    }
                } else {
                    LabeledContent("Your voice", value: m.voiceIDStatus)
                    HStack {
                        Button(VoiceID.shared.enrolled ? "Teach again" : "Teach JARVIS my voice") { m.recordings = []; m.enrolStep = 0; conductor.enrolling = true }
                        if VoiceID.shared.enrolled {
                            Button("Test it") { testVoice() }.disabled(m.recordingNow)
                            Button("Forget my voice", role: .destructive) { VoiceID.shared.forget(); m.voiceIDOn = false; m.voiceIDStatus = "Forgotten." }
                        }
                    }
                }
            } footer: {
                Text("Teach JARVIS your voice and he'll ignore “Jarvis” from the TV or anyone else. Learnt and kept on this Mac only.")
            }
            if VoiceID.shared.enrolled && m.enrolStep < 0 {
                Section {
                    Toggle("Answer only my voice", isOn: $m.voiceIDOn)
                    Picker("How strict", selection: $m.strictness) {
                        Text("Relaxed").tag("relaxed"); Text("Normal").tag("normal"); Text("Strict").tag("strict")
                    }
                    .pickerStyle(.segmented)
                } footer: {
                    Text("If he sometimes ignores you, choose Relaxed. If others still wake him, choose Strict.")
                }
            }
        }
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
                    conductor.audio.cue(.confirm)
                } else {
                    m.voiceIDStatus = "There wasn't enough clear speech in those; try again somewhere quieter."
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

    private var cameraPane: some View {
        Form {
            Section {
                Toggle("Use the camera", isOn: Binding(get: { m.camera }, set: { on in
                    m.camera = on; Settings.shared.camera = on
                    if on { Camera.shared.start() } else { Camera.shared.stop() }
                }))
                if let p = Camera.shared.problem, m.live { Label(p, systemImage: "exclamationmark.circle").foregroundStyle(.orange) }
            } footer: {
                Text("Off unless you switch it on. Frames are looked at on this Mac a few times a second and never kept or sent anywhere. The camera light stays on while it's in use.")
            }
            if m.camera {
                Section {
                    LabeledContent("Your face", value: m.faceStatus)
                    HStack {
                        Button(Camera.shared.knowsOwner ? "Learn my face again" : "Learn my face") {
                            m.faceStatus = "Look at the camera for a few seconds…"
                            Camera.shared.learnOwner { ok in m.faceStatus = ok ? "Learnt. JARVIS knows your face." : "I couldn't see your face clearly; try again facing the camera in good light." }
                        }
                        if Camera.shared.knowsOwner { Button("Forget my face", role: .destructive) { Camera.shared.forgetOwner(); m.faceStatus = "Forgotten." } }
                    }
                    Toggle("Answer only when I'm at the Mac", isOn: $m.cameraOnlyOwner).disabled(!Camera.shared.knowsOwner)
                } header: { Text("Recognise me") } footer: {
                    Text("He also notices when you sit down: the first time each morning, that's when he gives the briefing.")
                }
                Section {
                    Toggle("Hand gestures", isOn: $m.cameraGestures)
                } footer: {
                    Text("✋ Open palm: stop talking.   👍 Yes.   👎 No.   Hold for half a second.")
                }
            }
        }
    }

    // MARK: messages and mail

    private var messagesPane: some View {
        Form {
            Section {
                Picker("Email", selection: $m.emailProvider) {
                    Text("Not set up").tag("")
                    Text("Gmail").tag("gmail")
                    Text("Mailspring").tag("mailspring")
                }
                if m.emailProvider == "gmail" {
                    TextField("Client ID", text: $m.gmailId)
                    SecureField("Client secret", text: $m.gmailSecret, prompt: Text(Gmail.shared.clientSecret.isEmpty ? "Client secret" : "Saved"))
                    HStack {
                        Button("Save") {
                            Gmail.shared.saveCredentials(id: m.gmailId, secret: m.gmailSecret.isEmpty ? Gmail.shared.clientSecret : m.gmailSecret)
                            m.gmailSecret = ""; m.gmailStatus = "Saved. Now sign in."
                        }
                        .disabled(m.gmailId.trimmingCharacters(in: .whitespaces).isEmpty)
                        Button(m.signingIn ? "Waiting for the browser…" : "Sign in with Google") {
                            m.signingIn = true; m.gmailStatus = "Finish signing in in your browser."
                            Task {
                                do { let who = try await Gmail.shared.signIn(); await MainActor.run { m.gmailStatus = "Signed in as \(who)."; m.signingIn = false } }
                                catch { await MainActor.run { m.gmailStatus = error.localizedDescription; m.signingIn = false } }
                            }
                        }
                        .disabled(m.signingIn || Gmail.shared.clientId.isEmpty)
                        if Gmail.shared.signedIn { Button("Sign out") { Gmail.shared.signOut(); m.gmailStatus = "Signed out." } }
                    }
                    LabeledContent("Status", value: m.gmailStatus)
                    Link("Open the Google Cloud console", destination: URL(string: "https://console.cloud.google.com/auth/clients")!)
                }
                if m.emailProvider == "mailspring" {
                    status(Mailspring.installed, Mailspring.installed ? "Mailspring is installed" : "Mailspring isn't installed")
                    status(m.mailspringData, m.mailspringData ? "JARVIS can read your Mailspring mail" : "Needs Full Disk Access to read your mail")
                }
            } header: { Text("Email") } footer: {
                if m.emailProvider == "gmail" { Text("Gmail uses your own free Google Cloud credentials: a “Desktop app” OAuth client.") }
            }
            Section("WhatsApp") {
                if !WhatsApp.installed {
                    status(false, "Install WhatsApp from the Mac App Store and sign in")
                } else {
                    status(true, "WhatsApp for Mac is installed")
                    // its chats only exist once it's installed and signed in; before that there's nothing to grant
                    status(m.whatsAppData, m.whatsAppData ? "JARVIS can read your WhatsApp messages"
                           : (m.granted[.files] == true ? "Open WhatsApp and sign in, then JARVIS can read it" : "Needs Full Disk Access to read WhatsApp"))
                    status(m.granted[.accessibility] == true, m.granted[.accessibility] == true ? "JARVIS can press Send for you" : "Needs Accessibility to send for you")
                }
            }
            Section("iMessage and texts") {
                status(m.granted[.files] == true, m.granted[.files] == true ? "JARVIS can read your messages" : "Needs Full Disk Access to read messages")
                if m.granted[.files] != true { Button("Open Full Disk Access") { Perm.files.openSettings() } }
            }
        }
    }

    private func status(_ ok: Bool, _ text: String) -> some View {
        Label(text, systemImage: ok ? "checkmark.circle.fill" : "exclamationmark.circle").foregroundStyle(ok ? Color.green : Color.orange)
    }

    // MARK: iPhone

    private var phonePane: some View {
        let addrs = m.live ? Companion.addresses() : (local: ["192.168.1.20"], tailscale: [String]())
        let hosts = addrs.tailscale + addrs.local
        let host = hosts.contains(m.companionHost) ? m.companionHost : (hosts.first ?? "")
        return Form {
            Section {
                Toggle("Let my iPhone talk to JARVIS", isOn: Binding(get: { m.companion }, set: { on in
                    m.companion = on; Settings.shared.companion = on
                    if on {
                        do { try Companion.shared.start(); m.companionStatus = "" }
                        catch { m.companionStatus = error.localizedDescription; m.companion = false; Settings.shared.companion = false }
                    } else { Companion.shared.stop() }
                }))
                if !m.companionStatus.isEmpty { Label(m.companionStatus, systemImage: "exclamationmark.circle").foregroundStyle(.orange) }
            } footer: {
                Text("A small JARVIS app for your phone, served by this Mac: type or dictate, and the answer appears there. Only a phone that scanned the code can use it.")
            }
            if m.companion {
                Section("Pair your iPhone") {
                    if hosts.isEmpty {
                        Label("This Mac isn't on a network right now.", systemImage: "wifi.slash").foregroundStyle(.orange)
                    } else {
                        if hosts.count > 1 {
                            Picker("Address", selection: Binding(get: { host }, set: { m.companionHost = $0 })) {
                                ForEach(hosts, id: \.self) { h in Text(h.hasPrefix("100.") ? "\(h) (Tailscale: works anywhere)" : "\(h) (home Wi-Fi)").tag(h) }
                            }
                        }
                        let url = m.pairing >= 0 ? Companion.shared.url(host: host) : ""
                        HStack(alignment: .top, spacing: 20) {
                            if let img = Companion.qr(url) {
                                Image(nsImage: img).interpolation(.none).resizable().frame(width: 170, height: 170)
                                    .padding(10).background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white))
                            }
                            VStack(alignment: .leading, spacing: 10) {
                                Text("1. Point your iPhone's Camera at the code.")
                                Text("2. Open the link in Safari.")
                                Text("3. Share › Add to Home Screen.")
                                Text(host.hasPrefix("100.") ? "With Tailscale on both, it works anywhere." : "Same Wi-Fi needed. Install Tailscale on both to use it anywhere.")
                                    .font(.caption).foregroundStyle(.secondary)
                                Button("New pairing code") { Companion.shared.newToken(); m.pairing += 1 }
                            }
                        }
                        .padding(.vertical, 6)
                    }
                }
            }
        }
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
