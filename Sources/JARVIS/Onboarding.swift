import AppKit
import AVFoundation
import Contacts
import EventKit
import JarvisCore
import ServiceManagement
import Speech
import SwiftUI

// MARK: - permissions, each explained before macOS asks

enum Perm: String, CaseIterable, Identifiable {
    case microphone, speech, calendars, reminders, contacts, accessibility, screen, files, camera
    var id: String { rawValue }

    enum Group: String, CaseIterable { case essential = "Essential", everyday = "Everyday", powers = "Powers · optional" }

    var group: Group {
        switch self {
        case .microphone, .speech: return .essential
        case .calendars, .reminders, .contacts: return .everyday
        case .accessibility, .screen, .files, .camera: return .powers
        }
    }
    var title: String {
        switch self {
        case .microphone: return "Microphone"
        case .speech: return "Speech recognition"
        case .calendars: return "Calendars"
        case .reminders: return "Reminders"
        case .contacts: return "Contacts"
        case .accessibility: return "Accessibility"
        case .screen: return "Screen Recording"
        case .files: return "Full Disk Access"
        case .camera: return "Camera"
        }
    }
    var why: String {
        switch self {
        case .microphone: return "To hear his name and what you ask. Nothing is recorded or kept."
        case .speech: return "Turns your words into text, on this Mac."
        case .calendars: return "Your schedule, the morning briefing, and adding events."
        case .reminders: return "Reading and adding reminders."
        case .contacts: return "Knowing who “message Mum” means."
        case .accessibility: return "“Do it for me”: clicking, typing and menus in your apps."
        case .screen: return "“Read my screen”, only when you ask."
        case .files: return "Reading iMessage, WhatsApp and Mailspring (read-only)."
        case .camera: return "Presence, recognising you and hand gestures. Off until you switch it on."
        }
    }
    var symbol: String {
        switch self {
        case .microphone: return "mic"
        case .speech: return "waveform"
        case .calendars: return "calendar"
        case .reminders: return "checklist"
        case .contacts: return "person.crop.circle"
        case .accessibility: return "hand.tap"
        case .screen: return "rectangle.dashed"
        case .files: return "externaldrive"
        case .camera: return "camera"
        }
    }
    var pane: String {
        switch self {
        case .microphone: return "Privacy_Microphone"
        case .speech: return "Privacy_SpeechRecognition"
        case .calendars: return "Privacy_Calendars"
        case .reminders: return "Privacy_Reminders"
        case .contacts: return "Privacy_Contacts"
        case .accessibility: return "Privacy_Accessibility"
        case .screen: return "Privacy_ScreenCapture"
        case .files: return "Privacy_AllFiles"
        case .camera: return "Privacy_Camera"
        }
    }

    /// Allowed now.
    var granted: Bool {
        switch self {
        case .microphone: return AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        case .speech: return SFSpeechRecognizer.authorizationStatus() == .authorized
        case .calendars: return EKEventStore.authorizationStatus(for: .event) == .fullAccess
        case .reminders: return EKEventStore.authorizationStatus(for: .reminder) == .fullAccess
        case .contacts: return CNContactStore.authorizationStatus(for: .contacts) == .authorized
        case .accessibility: return Accessibility.trusted
        case .screen: return ScreenReader.allowed
        case .files: return ReadOnlyDB(path: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Messages/chat.db").path) != nil
        case .camera: return AVCaptureDevice.authorizationStatus(for: .video) == .authorized
        }
    }

    /// macOS can still show its own question (otherwise only System Settings can change it).
    var askable: Bool {
        switch self {
        case .microphone: return AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined
        case .speech: return SFSpeechRecognizer.authorizationStatus() == .notDetermined
        case .calendars: return EKEventStore.authorizationStatus(for: .event) == .notDetermined
        case .reminders: return EKEventStore.authorizationStatus(for: .reminder) == .notDetermined
        case .contacts: return CNContactStore.authorizationStatus(for: .contacts) == .notDetermined
        case .camera: return AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined
        case .accessibility, .screen: return true
        case .files: return false
        }
    }

    func openSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") { NSWorkspace.shared.open(url) }
    }

    /// macOS keeps these against the exact app it first saw; after an update the switch can sit "on"
    /// for an old copy, or flip back off. Repair clears JARVIS's entry and asks afresh.
    var repairable: Bool { self == .accessibility || self == .screen }

    func repair() {
        let service = self == .accessibility ? "Accessibility" : "ScreenCapture"
        let id = Bundle.main.bundleIdentifier ?? "com.jarvisassistant.jarvis"
        let r = shell("/usr/bin/tccutil", ["reset", service, id], timeout: 10)
        Log.info("permissions", "repair \(service): tccutil \(r.status == 0 ? "cleared the entry" : "failed: \(r.err.prefix(120))")")
        if self == .accessibility { Accessibility.ask() } else { ScreenReader.ask() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { self.openSettings() }
    }
}

// MARK: - state

final class OnboardingModel: ObservableObject {
    enum Step: Int, CaseIterable {
        case welcome, you, look, voice, brain, permissions, tryIt, done
        var name: String {
            switch self {
            case .welcome: return "Welcome"
            case .you: return "You"
            case .look: return "Look"
            case .voice: return "Voice"
            case .brain: return "Brain"
            case .permissions: return "Permissions"
            case .tryIt: return "Try it"
            case .done: return "Ready"
            }
        }
    }
    enum BrainState: Equatable { case checking, ready(String), notInstalled, signedOut, failed(String) }

    /// Shown over JARVIS's window.
    @Published var visible = false
    @Published var step: Step = .welcome {
        // remembered, so a "Quit & Reopen" for a permission comes back to the same step
        didSet { if live { UserDefaults.standard.set(step.rawValue, forKey: "setupStep") } }
    }
    @Published var forward = true
    @Published var theme = Theme.named(Settings.shared.theme)
    @Published var name = Settings.shared.userName { didSet { if live { Settings.shared.userName = name } } }
    @Published var address = Settings.shared.address { didSet { if live { Settings.shared.address = address } } }
    @Published var city = Settings.shared.homeCity { didSet { if live { Settings.shared.homeCity = city } } }
    @Published var voiceMode = Settings.shared.voiceMode { didSet { if live { Settings.shared.voiceMode = voiceMode } } }
    @Published var localVoice = Settings.shared.localVoiceID { didSet { if live { Settings.shared.localVoiceID = localVoice } } }
    @Published var key = ""
    @Published var hasKey = Settings.shared.geminiKey != nil
    @Published var brain: BrainState = .checking
    @Published var perms: [Perm: Bool] = [:]
    @Published var loginItem = SMAppService.mainApp.status == .enabled
    @Published var bootSequence = Settings.shared.bootSequence { didSet { if live { Settings.shared.bootSequence = bootSequence } } }
    @Published var corePhase: CorePhase = .idle
    @Published var heard = ""
    @Published var said = ""
    @Published var heardIt = false
    /// Permissions the user has pressed Allow for during setup.
    @Published var asked: Set<Perm> = []

    /// False for snapshots: nothing is saved and nothing is asked.
    var live = true
    var still: Date?
    var levels: () -> (Float, Float) = { (0, 0) }

    var onSpeak: (String) -> Void = { _ in }
    var onRequest: (Perm) -> Void = { _ in }
    var onTheme: (Theme) -> Void = { _ in }
    var onCheckBrain: () -> Void = {}
    var onFinish: (Bool) -> Void = { _ in }

    func go(_ s: Step) {
        forward = s.rawValue > step.rawValue
        step = s
    }
    func next() { if let s = Step(rawValue: step.rawValue + 1) { go(s) } }
    func back() { if let s = Step(rawValue: step.rawValue - 1) { go(s) } }

    func refreshPermissions() {
        guard live else { return }
        var p: [Perm: Bool] = [:]
        for k in Perm.allCases { p[k] = k.granted }
        if p != perms { perms = p }
    }

    var greetingWord: String {
        let h = Calendar.current.component(.hour, from: still ?? Date())
        return h < 5 ? "Good evening" : (h < 12 ? "Good morning" : (h < 17 ? "Good afternoon" : "Good evening"))
    }
}

// MARK: - what the setup drives

/// The first-run setup, shown over JARVIS's window (like JARVIS 2): eight short steps.
final class Onboarding {
    let model = OnboardingModel()
    private let conductor: Conductor
    private let hud: HUDModel
    private let synth = AVSpeechSynthesizer()
    private var timer: Timer?
    private var baseline = ""
    /// Opens JARVIS's window (the setup appears over it).
    var present: () -> Void = {}
    /// Setup ended: true when completed, false when left for later.
    var onEnd: ((Bool) -> Void)?

    init(conductor: Conductor, hud: HUDModel) {
        self.conductor = conductor
        self.hud = hud
        let m = model
        m.levels = { [weak conductor] in (conductor?.audio.micLevel ?? 0, conductor?.audio.outLevel ?? 0) }
        m.onSpeak = { [weak self] text in self?.speak(text) }
        m.onTheme = { [weak self] t in self?.hud.setTheme(t) }
        m.onRequest = { [weak self] p in self?.request(p) }
        m.onCheckBrain = { [weak self] in self?.checkBrain(restart: true) }
        m.onFinish = { [weak self] completed in self?.finish(completed) }
    }

    func show() {
        let saved = UserDefaults.standard.object(forKey: "setupStep") as? Int
        model.step = !Settings.shared.onboarded ? (saved.flatMap(OnboardingModel.Step.init(rawValue:)) ?? .welcome) : .welcome
        model.theme = hud.theme
        model.visible = true
        present()
        model.refreshPermissions()
        checkBrain(restart: false)
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in self?.tick() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            guard let self, self.model.visible, self.model.step == .welcome else { return }
            self.speak("\(self.model.greetingWord). I'm JARVIS. Let's get you set up.")
        }
    }

    /// JARVIS is quitting (often macOS's "Quit & Reopen" for a permission): stop quietly, keep the step.
    func quitting() {
        timer?.invalidate(); timer = nil
        synth.stopSpeaking(at: .immediate)
    }

    private var tickCount = 0
    private func tick() {
        tickCount += 1
        if tickCount % 4 == 0 { model.refreshPermissions() }
        model.theme = hud.theme
        if synth.isSpeaking || (conductor.audio.running && conductor.voice.isSpeaking && model.step != .tryIt) { model.corePhase = .speaking }
        else if model.step != .tryIt { model.corePhase = .idle }
        guard model.step == .tryIt else { baseline = conductor.lastHeard; model.heardIt = false; return }
        model.corePhase = hud.phase
        let heard = conductor.lastHeard
        if heard != baseline && !heard.isEmpty {
            model.heard = heard
            model.said = conductor.lastSaid
            if !conductor.lastSaid.isEmpty { model.heardIt = true }
        }
    }

    /// In his chosen voice once the audio is running; before that (no microphone yet), Apple's voice directly.
    private func speak(_ text: String) {
        if conductor.audio.running { conductor.voice.speak(text); return }
        synth.stopSpeaking(at: .immediate)
        let u = AVSpeechUtterance(string: text)
        u.voice = LocalVoice.bestVoice(preferred: Settings.shared.localVoiceID)
        u.rate = 0.5
        synth.speak(u)
    }

    private func request(_ p: Perm) {
        let refresh = { DispatchQueue.main.async { self.model.refreshPermissions() } }
        guard p.askable else { p.openSettings(); return }
        switch p {
        case .microphone:
            AudioEngine.requestMic { [weak self] ok in
                refresh()
                if ok { self?.conductor.beginHearing() }
            }
        case .speech: SFSpeechRecognizer.requestAuthorization { _ in refresh() }
        case .calendars: Task { try? await self.conductor.tools.calendarAccess(); refresh() }
        case .reminders: Task { try? await self.conductor.tools.remindersAccess(); refresh() }
        case .contacts: Task { _ = await self.conductor.tools.contactsAccess(); refresh() }
        // macOS shows its own prompt only the first time; open the right page every time so Allow always does something
        case .accessibility: Accessibility.ask(); refresh(); DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { p.openSettings() }
        case .screen: ScreenReader.ask(); refresh(); DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { p.openSettings() }
        case .camera: AVCaptureDevice.requestAccess(for: .video) { _ in refresh() }
        case .files: p.openSettings()
        }
    }

    /// Is Claude Code installed and signed in? A tiny hello answers both.
    private func checkBrain(restart: Bool) {
        model.brain = .checking
        let b = conductor.brain
        if restart { b.stop(); b.start() }
        DispatchQueue.global().async {
            guard b.locate() != nil else { DispatchQueue.main.async { self.model.brain = .notInstalled }; return }
            let version = b.version()?.components(separatedBy: " ").first ?? ""
            Task {
                let (answer, isError) = await b.ask("This is JARVIS's setup checking you're available. Reply with just the word: ready")
                await MainActor.run {
                    if case .signedOut = b.status { self.model.brain = .signedOut }
                    else if isError { self.model.brain = answer.lowercased().contains("sign") || answer.lowercased().contains("log in") ? .signedOut : .failed(answer) }
                    else { self.model.brain = .ready(version) }
                }
            }
        }
    }

    private func finish(_ completed: Bool) {
        if completed {
            Settings.shared.onboarded = true
            UserDefaults.standard.removeObject(forKey: "setupStep")
        }
        timer?.invalidate(); timer = nil
        synth.stopSpeaking(at: .word)
        model.visible = false
        onEnd?(completed)
    }

    /// Runs a command in Terminal, for installing or signing in to Claude Code.
    static func terminal(_ command: String) {
        let escaped = command.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        _ = appleScript("tell application \"Terminal\"\nactivate\ndo script \"\(escaped)\"\nend tell")
    }
}

// MARK: - the view

struct OnboardingView: View {
    @ObservedObject var m: OnboardingModel

    var body: some View {
        let t = m.theme
        ZStack {
            AmbientLight(theme: t, phase: m.corePhase).opacity(0.97)
            VStack(spacing: 0) {
                progress(t).padding(.top, 40)
                ZStack {
                    ViewThatFits(in: .vertical) {
                        page(t).padding(.vertical, 24)
                        ScrollView(.vertical) { page(t).padding(.vertical, 24) }.scrollIndicators(.automatic)
                    }
                        .id(m.step)
                        .transition(.asymmetric(insertion: .offset(x: m.forward ? 36 : -36).combined(with: .opacity),
                                                removal: .offset(x: m.forward ? -36 : 36).combined(with: .opacity)))
                }
                .frame(maxWidth: 680, maxHeight: .infinity)
                footer(t).frame(maxWidth: 680).padding(.top, 12).padding(.bottom, 30)
            }
            .padding(.horizontal, 40)
        }
        .background(t.ink)
        .preferredColorScheme(.dark)
        .tint(t.his)
        .animation(.spring(response: 0.45, dampingFraction: 0.9), value: m.step)
    }

    // MARK: chrome

    private func progress(_ t: Theme) -> some View {
        HStack(spacing: 6) {
            ForEach(OnboardingModel.Step.allCases, id: \.rawValue) { s in
                Capsule().fill(s == m.step ? t.his : Color.white.opacity(s.rawValue < m.step.rawValue ? 0.45 : 0.14))
                    .frame(width: s == m.step ? 26 : 7, height: 7)
            }
        }
        .accessibilityLabel("Step \(m.step.rawValue + 1) of \(OnboardingModel.Step.allCases.count)")
    }

    private func footer(_ t: Theme) -> some View {
        HStack(spacing: 12) {
            if m.step != .welcome && m.step != .done {
                Button("Back") { m.back() }.buttonStyle(.plain).foregroundStyle(t.soft).keyboardShortcut(.leftArrow, modifiers: [.command])
            }
            Spacer()
            if m.step != .done {
                Button("Set up later") { m.onFinish(false) }.buttonStyle(.plain).foregroundStyle(t.faint)
            }
            switch m.step {
            case .welcome: primary("Get started") { m.next() }
            case .done: primary("Start using JARVIS") { m.onFinish(true) }
            case .tryIt: primary(m.heardIt ? "Continue" : "Skip") { m.next() }
            default: primary("Continue") { m.next() }
            }
        }
        .font(Fonts.body(14))
    }

    private func primary(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(title).font(Fonts.label(14)).padding(.horizontal, 8) }
            .buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.defaultAction)
    }

    @ViewBuilder private func page(_ t: Theme) -> some View {
        switch m.step {
        case .welcome: welcome(t)
        case .you: you(t)
        case .look: look(t)
        case .voice: voice(t)
        case .brain: brain(t)
        case .permissions: permissions(t)
        case .tryIt: tryIt(t)
        case .done: done(t)
        }
    }

    private func title(_ t: Theme, _ text: String, _ sub: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(text).font(Fonts.display(34)).foregroundStyle(t.text)
            Text(sub).font(Fonts.body(15)).foregroundStyle(t.soft).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func card<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 14) { content() }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white.opacity(0.05)))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Color.white.opacity(0.08), lineWidth: 1))
    }

    // MARK: pages

    private func welcome(_ t: Theme) -> some View {
        VStack(spacing: 22) {
            CoreView(theme: t, phase: m.corePhase, levels: m.levels, still: m.still, instruments: false).frame(width: 250, height: 250)
            Text("\(m.greetingWord).").font(Fonts.display(44)).foregroundStyle(t.text)
            Text("I'm JARVIS, your assistant on this Mac. Let's set things up. It takes about two minutes, and you can change any of it later.")
                .font(Fonts.body(16)).foregroundStyle(t.soft).multilineTextAlignment(.center).lineSpacing(4).frame(maxWidth: 520)
        }
    }

    private func you(_ t: Theme) -> some View {
        VStack(alignment: .leading, spacing: 22) {
            title(t, "First, about you.", "So I know who I'm talking to.")
            card {
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 14) {
                    GridRow {
                        Text("Your name").foregroundStyle(t.soft).gridColumnAlignment(.trailing)
                        TextField("Optional", text: $m.name).textFieldStyle(.roundedBorder).frame(width: 280)
                    }
                    GridRow {
                        Text("Call me").foregroundStyle(t.soft)
                        Picker("", selection: $m.address) {
                            Text("Sir").tag("sir")
                            Text("Ma'am").tag("ma'am")
                            if !m.name.trimmingCharacters(in: .whitespaces).isEmpty { Text(m.name.trimmingCharacters(in: .whitespaces)).tag(m.name.trimmingCharacters(in: .whitespaces)) }
                        }
                        .pickerStyle(.segmented).labelsHidden().fixedSize()
                    }
                    GridRow {
                        Text("Your city").foregroundStyle(t.soft)
                        TextField("For the weather", text: $m.city).textFieldStyle(.roundedBorder).frame(width: 280)
                    }
                }
                .font(Fonts.body(14))
            }
            HStack(spacing: 12) {
                Text("“\(m.greetingWord), \(m.address). It's clear in \(m.city.isEmpty ? "your city" : m.city), and your day looks light.”")
                    .font(Fonts.body(15)).italic().foregroundStyle(t.his)
                Spacer()
                Button { m.onSpeak("\(m.greetingWord), \(m.address). It's clear in \(m.city.isEmpty ? "your city" : m.city), and your day looks light.") } label: {
                    Label("Hear it", systemImage: "speaker.wave.2")
                }
            }
        }
    }

    private func look(_ t: Theme) -> some View {
        VStack(alignment: .leading, spacing: 22) {
            title(t, "Choose his light.", "The same JARVIS in four colours. You can change it any time from the menu bar.")
            HStack(spacing: 14) {
                ForEach(Theme.all) { th in
                    let on = th.id == t.id
                    Button {
                        m.theme = th
                        if m.live { Settings.shared.theme = th.id; m.onTheme(th) }
                    } label: {
                        VStack(spacing: 10) {
                            CoreView(theme: th, phase: on ? .speaking : .idle, levels: { (0.3, 0.45) }, still: m.still, instruments: false)
                                .frame(width: 120, height: 120)
                            Text(th.name).font(Fonts.label(13)).foregroundStyle(t.text)
                            Text(th.blurb).font(Fonts.body(11)).foregroundStyle(t.faint).multilineTextAlignment(.center).frame(height: 30, alignment: .top)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity)
                        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(th.ink))
                        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(on ? th.his : Color.white.opacity(0.08), lineWidth: on ? 2 : 1))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func voice(_ t: Theme) -> some View {
        VStack(alignment: .leading, spacing: 22) {
            title(t, "How should I sound?", "I always listen on this Mac. This is only my voice.")
            Picker("", selection: $m.voiceMode) {
                Text("Natural").tag("gemini")
                Text("On-device").tag("local")
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            card {
                if m.voiceMode == "gemini" {
                    Text("Google's Gemini: a warm, human voice and quick back-and-forth. It needs a free key and the internet.")
                        .font(Fonts.body(14)).foregroundStyle(t.soft)
                    if m.hasKey {
                        Label("Your key is saved in the Keychain.", systemImage: "checkmark.seal.fill").foregroundStyle(.green)
                    } else {
                        HStack {
                            SecureField("Paste your Gemini key", text: $m.key).textFieldStyle(.roundedBorder)
                            Button("Save") {
                                if m.live { Settings.shared.setGeminiKey(m.key) }
                                m.key = ""; m.hasKey = Settings.shared.geminiKey != nil
                            }
                            .disabled(m.key.trimmingCharacters(in: .whitespaces).count < 20)
                        }
                        Link("Get a free key from Google AI Studio", destination: URL(string: "https://aistudio.google.com/apikey")!).font(Fonts.body(13))
                    }
                } else {
                    Text("Private and offline: Apple's best voice installed on this Mac.").font(Fonts.body(14)).foregroundStyle(t.soft)
                    HStack {
                        Picker("Voice", selection: $m.localVoice) {
                            Text("Best available").tag("")
                            ForEach(LocalVoice.englishVoices(), id: \.identifier) { v in Text("\(v.name) (\(v.language))").tag(v.identifier) }
                        }
                        .frame(width: 320)
                        Button { m.onSpeak("Good evening, \(m.address). All systems are ready.") } label: { Label("Hear it", systemImage: "speaker.wave.2") }
                    }
                }
            }
        }
    }

    private func brain(_ t: Theme) -> some View {
        VStack(alignment: .leading, spacing: 22) {
            title(t, "My brain is Claude.", "Claude Code runs on this Mac with your own Claude plan: answers, research, your files, and doing things for you.")
            card {
                HStack(spacing: 14) {
                    Group {
                        switch m.brain {
                        case .checking: ProgressView().controlSize(.small)
                        case .ready: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                        default: Image(systemName: "exclamationmark.circle.fill").foregroundStyle(t.you)
                        }
                    }
                    .font(.system(size: 22)).frame(width: 28)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(brainTitle).font(Fonts.title(17)).foregroundStyle(t.text)
                        Text(brainDetail).font(Fonts.body(13)).foregroundStyle(t.soft).fixedSize(horizontal: false, vertical: true)
                    }
                }
                HStack {
                    switch m.brain {
                    case .notInstalled: Button("Install in Terminal") { Onboarding.terminal("curl -fsSL https://claude.ai/install.sh | bash") }.buttonStyle(.borderedProminent)
                    case .signedOut: Button("Sign in in Terminal") { Onboarding.terminal("claude") }.buttonStyle(.borderedProminent)
                    default: EmptyView()
                    }
                    if m.brain != .checking { Button("Check again") { m.onCheckBrain() } }
                }
            }
        }
    }

    private var brainTitle: String {
        switch m.brain {
        case .checking: return "Looking for Claude Code…"
        case .ready: return "Claude Code is ready"
        case .notInstalled: return "Claude Code isn't installed"
        case .signedOut: return "Claude Code needs you to sign in"
        case .failed: return "Claude Code didn't answer"
        }
    }

    private var brainDetail: String {
        switch m.brain {
        case .checking: return "Checking it's installed and signed in."
        case .ready(let v): return v.isEmpty ? "Installed and signed in." : "Version \(v), installed and signed in."
        case .notInstalled: return "Install it with one command in Terminal, then sign in with your Claude account."
        case .signedOut: return "Run claude in Terminal and sign in with your Claude account, then check again."
        case .failed(let why): return String(why.prefix(160))
        }
    }

    private func permissions(_ t: Theme) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            title(t, "What I may use.", "Each is asked once and used only for what it says. Only the first two matter to begin with.")
            VStack(spacing: 0) {
                ForEach(Array(Perm.allCases.enumerated()), id: \.element) { i, p in
                    if i > 0 { Divider().overlay(Color.white.opacity(0.06)) }
                    permRow(t, p).padding(.vertical, 7)
                }
            }
            .padding(.horizontal, 18).padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white.opacity(0.05)))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Color.white.opacity(0.08), lineWidth: 1))
            Text("If macOS asks to Quit & Reopen JARVIS after you allow something, that's expected: he'll come back to this step.")
                .font(Fonts.body(12)).foregroundStyle(t.faint)
        }
    }

    private func permRow(_ t: Theme, _ p: Perm) -> some View {
        let ok = m.perms[p] == true
        return HStack(spacing: 12) {
            Image(systemName: p.symbol).font(.system(size: 14)).foregroundStyle(ok ? .green : t.soft).frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(p.title).font(Fonts.label(13)).foregroundStyle(t.text)
                Text(p.why).font(Fonts.body(11.5)).foregroundStyle(t.faint).lineLimit(1)
            }
            Spacer()
            if ok {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            } else {
                if m.asked.contains(p) && p.repairable { Button("Repair") { p.repair() }.buttonStyle(.plain).foregroundStyle(t.soft).font(Fonts.body(12)) }
                Button(m.live && !p.askable ? "Open Settings" : "Allow") { m.asked.insert(p); m.onRequest(p) }
                    .controlSize(.small)
                    .buttonStyle(.bordered)
            }
        }
    }

    private func tryIt(_ t: Theme) -> some View {
        VStack(spacing: 20) {
            CoreView(theme: t, phase: m.corePhase, levels: m.levels, still: m.still, instruments: false).frame(width: 236, height: 236)
            if m.heardIt {
                Label("Perfect. I heard you.", systemImage: "checkmark.circle.fill").font(Fonts.display(28)).foregroundStyle(t.text)
            } else if m.perms[.microphone] == false {
                Text("I can't hear you yet.").font(Fonts.display(28)).foregroundStyle(t.text)
                Button("Allow the microphone") { m.onRequest(.microphone) }.buttonStyle(.borderedProminent)
            } else {
                Text("Say “Jarvis, what time is it?”").font(Fonts.display(28)).foregroundStyle(t.text)
                Text("Speak normally, from where you usually sit.").font(Fonts.body(14)).foregroundStyle(t.soft)
            }
            if !m.heard.isEmpty {
                VStack(spacing: 6) {
                    Text(m.heard).font(Fonts.body(15)).foregroundStyle(t.you)
                    if !m.said.isEmpty { Text(m.said).font(Fonts.display(19)).foregroundStyle(t.text) }
                }
                .multilineTextAlignment(.center)
            }
        }
    }

    private func done(_ t: Theme) -> some View {
        VStack(alignment: .leading, spacing: 22) {
            title(t, "You're all set, \(m.address).", "Here's how to reach me.")
            card {
                tip(t, "waveform", "Say “Jarvis”", "Any time. I'm listening for my name on this Mac.")
                tip(t, "option", "⌥ Space", "Talk to me from anywhere, or stop me mid-sentence.")
                tip(t, "macwindow", "This window", "Close it and I keep listening. The Dock icon or the menu bar brings me back.")
            }
            Toggle("Open JARVIS when I log in", isOn: Binding(get: { m.loginItem }, set: { on in
                if m.live {
                    do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } } catch { Log.warn("app", "login item: \(error.localizedDescription)") }
                    m.loginItem = SMAppService.mainApp.status == .enabled
                } else { m.loginItem = on }
            }))
            .toggleStyle(.switch)
        }
    }

    private func tip(_ t: Theme, _ symbol: String, _ key: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol).font(.system(size: 15)).foregroundStyle(t.his).frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(key).font(Fonts.label(14)).foregroundStyle(t.text)
                Text(text).font(Fonts.body(13)).foregroundStyle(t.soft)
            }
        }
    }
}

extension OnboardingModel {
    /// Sample content for snapshots.
    static func sample(_ step: Step, theme: Theme = .arc) -> OnboardingModel {
        let m = OnboardingModel()
        m.live = false
        m.visible = true
        m.step = step
        m.theme = theme
        m.name = "Tony"; m.address = "sir"; m.city = "Kolkata"
        m.voiceMode = "gemini"; m.hasKey = false
        m.brain = .ready("2.1.4")
        m.perms = [.microphone: true, .speech: true, .calendars: true, .reminders: false, .contacts: false,
                   .accessibility: false, .screen: false, .files: false, .camera: false]
        m.heard = step == .tryIt ? "Jarvis, what time is it?" : ""
        m.said = step == .tryIt ? "It's 18:42, sir." : ""
        m.heardIt = step == .tryIt
        m.corePhase = step == .tryIt ? .speaking : .idle
        let at = Calendar.current.date(bySettingHour: 18, minute: 42, second: 7, of: Date()) ?? Date()
        m.still = at
        m.levels = { (0.45, 0.6) }
        return m
    }
}
