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

// MARK: - the window and what it drives

final class Onboarding: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private let model = OnboardingModel()
    private let conductor: Conductor
    private let hud: HUDModel
    private let synth = AVSpeechSynthesizer()
    private var timer: Timer?
    private var baseline = ""
    private var finished = false
    /// Setup ended: true when it was completed, false when the window was closed early.
    var onEnd: ((Bool, Bool) -> Void)?     // (completed, open HUD)

    init(conductor: Conductor, hud: HUDModel) {
        self.conductor = conductor
        self.hud = hud
        super.init()
        let m = model
        m.levels = { [weak conductor] in (conductor?.audio.micLevel ?? 0, conductor?.audio.outLevel ?? 0) }
        m.onSpeak = { [weak self] text in self?.speak(text) }
        m.onTheme = { [weak self] t in self?.hud.setTheme(t) }
        m.onRequest = { [weak self] p in self?.request(p) }
        m.onCheckBrain = { [weak self] in self?.checkBrain(restart: true) }
        m.onFinish = { [weak self] openHUD in self?.finish(openHUD: openHUD) }
    }

    func show() {
        finished = false
        let saved = UserDefaults.standard.object(forKey: "setupStep") as? Int
        model.step = !Settings.shared.onboarded ? (saved.flatMap(OnboardingModel.Step.init(rawValue:)) ?? .welcome) : .welcome
        model.theme = hud.theme
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 920, height: 660),
                             styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.isMovableByWindowBackground = true
            w.appearance = NSAppearance(named: .darkAqua)
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.contentView = NSHostingView(rootView: OnboardingView(m: model))
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        model.refreshPermissions()
        checkBrain(restart: false)
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in self?.tick() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak self] in
            guard let self, self.model.step == .welcome else { return }
            self.speak("\(self.model.greetingWord). I'm JARVIS. Let's get you set up.")
        }
    }

    /// JARVIS is quitting (often macOS's "Quit & Reopen" for a permission): stop quietly, keep the step.
    func quitting() {
        finished = true
        timer?.invalidate(); timer = nil
        synth.stopSpeaking(at: .immediate)
    }

    private var tickCount = 0
    private func tick() {
        tickCount += 1
        if tickCount % 4 == 0 { model.refreshPermissions() }
        if synth.isSpeaking { model.corePhase = .speaking } else if model.step != .tryIt { model.corePhase = .idle }
        guard model.step == .tryIt else { baseline = conductor.lastHeard; model.heardIt = false; return }
        model.corePhase = hud.phase
        let heard = conductor.lastHeard
        if heard != baseline && !heard.isEmpty {
            model.heard = heard
            model.said = conductor.lastSaid
            if !conductor.lastSaid.isEmpty { model.heardIt = true }
        }
    }

    private func speak(_ text: String) {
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

    private func finish(openHUD: Bool) {
        finished = true
        Settings.shared.onboarded = true
        UserDefaults.standard.removeObject(forKey: "setupStep")
        timer?.invalidate(); timer = nil
        synth.stopSpeaking(at: .word)
        window?.orderOut(nil)
        onEnd?(true, openHUD)
    }

    func windowWillClose(_ notification: Notification) {
        timer?.invalidate(); timer = nil
        synth.stopSpeaking(at: .immediate)
        if !finished { onEnd?(false, false) }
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
            Backdrop(theme: t).equatable()
            VStack(spacing: 0) {
                progress(t).padding(.top, 38).padding(.horizontal, 48)
                ZStack {
                    page(t)
                        .id(m.step)
                        .transition(.asymmetric(insertion: .offset(x: m.forward ? 46 : -46).combined(with: .opacity),
                                                removal: .offset(x: m.forward ? -46 : 46).combined(with: .opacity)))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.horizontal, 56)
                footer(t).padding(.horizontal, 48).padding(.bottom, 30)
            }
        }
        .frame(width: 920, height: 660)
        .preferredColorScheme(.dark)
        .animation(.spring(response: 0.5, dampingFraction: 0.88), value: m.step)
        .animation(.easeInOut(duration: 0.35), value: m.theme)
    }

    // MARK: chrome

    private func progress(_ t: Theme) -> some View {
        VStack(spacing: 12) {
            HStack(spacing: 6) {
                ForEach(OnboardingModel.Step.allCases, id: \.rawValue) { s in
                    Capsule()
                        .fill(s == m.step ? Ob.button(t) : (s.rawValue < m.step.rawValue ? t.text.opacity(0.55) : t.text.opacity(0.12)))
                        .frame(width: s == m.step ? 34 : 18, height: 4)
                }
            }
            Text("\(m.step.rawValue + 1) / \(OnboardingModel.Step.allCases.count) · \(m.step.name)".uppercased())
                .font(t.font(10, .medium)).tracking(t.tracking).foregroundStyle(t.dim)
        }
    }

    private func footer(_ t: Theme) -> some View {
        HStack(spacing: 14) {
            if m.step != .welcome && m.step != .done {
                Button { m.back() } label: {
                    Label("Back", systemImage: "chevron.left").font(t.font(13, .medium)).foregroundStyle(t.dim)
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.leftArrow, modifiers: [.command])
            }
            Spacer()
            if [OnboardingModel.Step.brain, .permissions, .tryIt].contains(m.step) {
                Button { m.next() } label: { Text("Skip for now").font(t.font(13, .medium)).foregroundStyle(t.dim) }.buttonStyle(.plain)
            }
            switch m.step {
            case .welcome: Ob.Primary(theme: t, title: "Begin") { m.next() }
            case .done:
                Ob.Secondary(theme: t, title: "Finish") { m.onFinish(false) }
                Ob.Primary(theme: t, title: "Open the HUD") { m.onFinish(true) }
            case .tryIt: Ob.Primary(theme: t, title: m.heardIt ? "Continue" : "Continue anyway") { m.next() }
            default: Ob.Primary(theme: t, title: "Continue") { m.next() }
            }
        }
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

    // MARK: pages

    private func welcome(_ t: Theme) -> some View {
        VStack(spacing: 26) {
            CoreView(theme: t, phase: m.corePhase, levels: { (0.4, 0.55) }, still: m.still).frame(width: 230, height: 230)
            Text("\(m.greetingWord).").font(Ob.heading(t, 46)).foregroundStyle(t.text)
            Text("I'm JARVIS, your assistant on this Mac. Let's set things up together. It takes about two minutes, and you can change anything later.")
                .font(t.font(16)).foregroundStyle(t.dim).multilineTextAlignment(.center).lineSpacing(4).frame(maxWidth: 540)
        }
    }

    private func you(_ t: Theme) -> some View {
        let choices = ["sir", "ma'am", m.name.trimmingCharacters(in: .whitespaces).isEmpty ? "" : m.name.trimmingCharacters(in: .whitespaces)].filter { !$0.isEmpty }
        return VStack(alignment: .leading, spacing: 26) {
            Ob.Title(theme: t, title: "First, about you.", subtitle: "So I know who I'm talking to, and where.")
            HStack(alignment: .top, spacing: 18) {
                VStack(alignment: .leading, spacing: 18) {
                    Ob.Field(theme: t, label: "Your name", placeholder: "Tony", text: $m.name)
                    VStack(alignment: .leading, spacing: 10) {
                        Ob.Caption(theme: t, text: "How should I address you?")
                        HStack(spacing: 8) {
                            ForEach(choices, id: \.self) { c in
                                Ob.Chip(theme: t, title: c == "sir" ? "Sir" : (c == "ma'am" ? "Ma'am" : "By name · \(c)"), on: m.address == c) { m.address = c }
                            }
                        }
                    }
                    Ob.Field(theme: t, label: "Your city, for the weather", placeholder: "Kolkata", text: $m.city)
                }
                .frame(maxWidth: .infinity)
                VStack(alignment: .leading, spacing: 12) {
                    TileLabel(theme: t, title: "How I'll greet you", live: true)
                    Text("“\(m.greetingWord), \(m.address). It's clear in \(m.city.isEmpty ? "your city" : m.city), and your calendar is light today.”")
                        .font(Ob.heading(t, 20)).foregroundStyle(t.text).lineSpacing(5)
                    Spacer(minLength: 0)
                    Button { m.onSpeak("\(m.greetingWord), \(m.address). It's clear in \(m.city.isEmpty ? "your city" : m.city), and your calendar is light today.") } label: {
                        Label("Hear it", systemImage: "speaker.wave.2").font(t.font(12, .medium)).foregroundStyle(t.dim)
                    }.buttonStyle(.plain)
                }
                .padding(22).frame(width: 330, height: 250, alignment: .topLeading).tile(t, alt: false)
            }
        }
    }

    private func look(_ t: Theme) -> some View {
        VStack(alignment: .leading, spacing: 26) {
            Ob.Title(theme: t, title: "Choose a look.", subtitle: "Five designs, each with its own core. Change it any time from the menu bar.")
            HStack(spacing: 14) {
                ForEach(Theme.all) { th in
                    Button {
                        m.theme = th
                        if m.live { Settings.shared.theme = th.id; m.onTheme(th) }
                    } label: { themeCard(th, selected: th.id == t.id) }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func themeCard(_ th: Theme, selected: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            CoreView(theme: th, phase: selected ? .speaking : .idle, levels: { (0.35, 0.5) }, still: m.still)
                .frame(height: 118).frame(maxWidth: .infinity)
            Text(th.name).font(th.style == .chronograph ? .system(size: 15, design: .serif) : th.font(14, .semibold)).foregroundStyle(th.text)
            Text(th.blurb).font(th.font(10.5)).foregroundStyle(th.dim).lineLimit(2).frame(height: 30, alignment: .top)
        }
        .padding(14)
        .frame(width: 148, height: 222)
        .background(Backdrop(theme: th).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous)))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(selected ? Ob.button(th) : Color.white.opacity(0.10), lineWidth: selected ? 2 : 1))
        .overlay(alignment: .topTrailing) {
            if selected { Image(systemName: "checkmark.circle.fill").font(.system(size: 17)).foregroundStyle(Ob.button(th)).padding(10) }
        }
        .scaleEffect(selected ? 1.03 : 1)
        .shadow(color: selected ? Ob.button(th).opacity(0.25) : .clear, radius: 16)
    }

    private func voice(_ t: Theme) -> some View {
        VStack(alignment: .leading, spacing: 26) {
            Ob.Title(theme: t, title: "How should I sound?", subtitle: "Either way I listen on this Mac. You can switch from the menu bar.")
            HStack(alignment: .top, spacing: 16) {
                optionCard(t, on: m.voiceMode == "gemini", symbol: "sparkles", title: "Natural voice",
                           detail: "Google's Gemini Live: a warm, human voice and fast back-and-forth. Needs a free key and the internet.") {
                    m.voiceMode = "gemini"
                } extra: {
                    if m.hasKey {
                        Label("Key saved in your Keychain", systemImage: "checkmark.seal.fill").font(t.font(12, .medium)).foregroundStyle(Ob.good)
                    } else {
                        HStack(spacing: 8) {
                            SecureField("Paste your Gemini key", text: $m.key).textFieldStyle(.plain).font(t.font(12))
                                .padding(.horizontal, 12).padding(.vertical, 9)
                                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.06)))
                            Ob.Small(theme: t, title: "Save") {
                                if m.live { Settings.shared.setGeminiKey(m.key) }
                                m.key = ""; m.hasKey = Settings.shared.geminiKey != nil
                            }
                        }
                        Link(destination: URL(string: "https://aistudio.google.com/apikey")!) {
                            Label("Get a free key from Google AI Studio", systemImage: "arrow.up.right").font(t.font(11.5)).foregroundStyle(t.dim)
                        }
                    }
                }
                optionCard(t, on: m.voiceMode == "local", symbol: "lock", title: "On-device voice",
                           detail: "Private and offline: Apple's best installed voice. Nothing leaves your Mac except what the brain looks up.") {
                    m.voiceMode = "local"
                } extra: {
                    HStack(spacing: 10) {
                        Picker("", selection: $m.localVoice) {
                            Text("Best available").tag("")
                            ForEach(LocalVoice.englishVoices(), id: \.identifier) { v in Text("\(v.name) · \(v.language)").tag(v.identifier) }
                        }
                        .labelsHidden().frame(maxWidth: 210)
                        Ob.Small(theme: t, title: "Hear it") { m.onSpeak("Good evening, \(m.address). All systems are ready.") }
                    }
                }
            }
        }
    }

    private func optionCard<E: View>(_ t: Theme, on: Bool, symbol: String, title: String, detail: String,
                                     select: @escaping () -> Void, @ViewBuilder extra: () -> E) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Image(systemName: symbol).font(.system(size: 22, weight: .light)).foregroundStyle(on ? Ob.button(t) : t.dim)
                Spacer()
                Image(systemName: on ? "largecircle.fill.circle" : "circle").font(.system(size: 18, weight: .light)).foregroundStyle(on ? Ob.button(t) : t.dim)
            }
            Text(title).font(Ob.heading(t, 22)).foregroundStyle(t.text)
            Text(detail).font(t.font(13)).foregroundStyle(t.dim).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            extra().opacity(on ? 1 : 0.45).allowsHitTesting(on)
        }
        .padding(22)
        .frame(maxWidth: .infinity, minHeight: 280, alignment: .topLeading)
        .tile(t, alt: on && !t.hasLightTiles)
        .overlay(RoundedRectangle(cornerRadius: t.radius, style: .continuous).stroke(on ? Ob.button(t).opacity(0.8) : .clear, lineWidth: 1.5))
        .contentShape(Rectangle())
        .onTapGesture { select() }
        .environment(\.colorScheme, .dark)
    }

    private func brain(_ t: Theme) -> some View {
        VStack(alignment: .leading, spacing: 26) {
            Ob.Title(theme: t, title: "My brain is Claude.", subtitle: "Claude Code runs on this Mac with your own Claude plan: answers, research, your files, and doing things for you.")
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 14) {
                        ZStack {
                            Circle().fill(brainColour(t).opacity(0.14)).frame(width: 52, height: 52)
                            if m.brain == .checking { ProgressView().controlSize(.small) }
                            else { Image(systemName: brainSymbol).font(.system(size: 22, weight: .regular)).foregroundStyle(brainColour(t)) }
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text(brainTitle).font(Ob.heading(t, 21)).foregroundStyle(t.text)
                            Text(brainDetail).font(t.font(12.5)).foregroundStyle(t.dim).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Spacer(minLength: 0)
                    HStack(spacing: 10) {
                        switch m.brain {
                        case .notInstalled:
                            Ob.Small(theme: t, title: "Install in Terminal", filled: true) { Onboarding.terminal("curl -fsSL https://claude.ai/install.sh | bash") }
                        case .signedOut:
                            Ob.Small(theme: t, title: "Sign in in Terminal", filled: true) { Onboarding.terminal("claude") }
                        default: EmptyView()
                        }
                        if m.brain != .checking { Ob.Small(theme: t, title: "Check again") { m.onCheckBrain() } }
                    }
                }
                .padding(24).frame(maxWidth: .infinity, minHeight: 250, alignment: .topLeading).tile(t)
                VStack(spacing: 12) {
                    feature(t, "text.bubble", "Answers and research", "Anything you'd ask Claude, out loud.")
                    feature(t, "macwindow", "Your Mac", "Calendar, messages, files, apps and the web.")
                    feature(t, "hand.raised", "Asks first", "Sending, deleting or running anything needs your yes.")
                }
                .frame(width: 300)
            }
        }
    }

    private var brainSymbol: String {
        switch m.brain {
        case .ready: return "checkmark"
        case .notInstalled: return "arrow.down"
        case .signedOut: return "person.badge.key"
        case .failed: return "exclamationmark"
        case .checking: return "ellipsis"
        }
    }
    private func brainColour(_ t: Theme) -> Color {
        switch m.brain {
        case .ready: return Ob.good
        case .failed, .notInstalled, .signedOut: return Ob.warn
        case .checking: return t.dim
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
        case .notInstalled: return "Install it in Terminal (one command), then sign in with your Claude account."
        case .signedOut: return "Run claude in Terminal and sign in with your Claude account. Then check again."
        case .failed(let why): return String(why.prefix(160))
        }
    }

    private func feature(_ t: Theme, _ symbol: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol).font(.system(size: 15, weight: .light)).foregroundStyle(Ob.button(t)).frame(width: 22)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(t.font(13, .semibold)).foregroundStyle(t.text)
                Text(detail).font(t.font(11.5)).foregroundStyle(t.dim).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading).tile(t)
    }

    private func permissions(_ t: Theme) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            Ob.Title(theme: t, title: "What I may use.", subtitle: "Each is asked once and used only for what it says. Change them any time in System Settings › Privacy & Security.")
            HStack(alignment: .top, spacing: 14) {
                ForEach(Perm.Group.allCases, id: \.rawValue) { g in
                    VStack(alignment: .leading, spacing: 10) {
                        TileLabel(theme: t, title: g.rawValue, live: g == .essential)
                        ForEach(Perm.allCases.filter { $0.group == g }) { p in permRow(t, p) }
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                }
            }
            Label("If macOS asks to “Quit & Reopen” JARVIS after you allow something, that's expected: he'll come back to this step.", systemImage: "arrow.clockwise.circle")
                .font(t.font(11.5)).foregroundStyle(t.dim)
            if m.perms[.microphone] == false {
                Label("Without the microphone I can't hear you. You can still type requests from the menu bar.", systemImage: "exclamationmark.circle")
                    .font(t.font(12)).foregroundStyle(Ob.warn)
            }
        }
    }

    private func permRow(_ t: Theme, _ p: Perm) -> some View {
        let ok = m.perms[p] == true
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: p.symbol).font(.system(size: 14, weight: .light)).foregroundStyle(ok ? Ob.good : t.text).frame(width: 18)
                Text(p.title).font(t.font(12.5, .semibold)).foregroundStyle(t.text).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 4)
                if ok {
                    Image(systemName: "checkmark.circle.fill").font(.system(size: 15)).foregroundStyle(Ob.good)
                } else {
                    Ob.Small(theme: t, title: m.live && !p.askable ? "Settings" : "Allow", filled: p.group == .essential) { m.asked.insert(p); m.onRequest(p) }
                }
            }
            Text(p.why).font(t.font(10.5)).foregroundStyle(t.dim).fixedSize(horizontal: false, vertical: true)
            if !ok && m.asked.contains(p) && p.repairable {
                HStack(spacing: 6) {
                    Text("Switch JARVIS on in System Settings.").font(t.font(10.5, .medium)).foregroundStyle(Ob.warn)
                    Spacer(minLength: 2)
                    Button { p.repair() } label: { Text("Repair").font(t.font(10.5, .semibold)).foregroundStyle(t.text).underline() }.buttonStyle(.plain)
                        .help("If the switch won't stay on: clear JARVIS's entry and ask again")
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .tile(t)
    }

    private func tryIt(_ t: Theme) -> some View {
        let micOK = m.perms[.microphone] != false
        return VStack(spacing: 22) {
            CoreView(theme: t, phase: m.corePhase, levels: m.levels, still: m.still).frame(width: 200, height: 200)
            if m.heardIt {
                Label("Perfect. I heard you.", systemImage: "checkmark.circle.fill").font(Ob.heading(t, 30)).foregroundStyle(t.text)
                    .symbolRenderingMode(.multicolor)
            } else if micOK {
                Text("Say “Jarvis, what time is it?”").font(Ob.heading(t, 32)).foregroundStyle(t.text)
                Text("Speak normally, from where you usually sit. Press ⌥Space if you'd rather not say his name.")
                    .font(t.font(13.5)).foregroundStyle(t.dim)
            } else {
                Text("I can't hear you yet.").font(Ob.heading(t, 32)).foregroundStyle(t.text)
                Ob.Small(theme: t, title: "Allow the microphone", filled: true) { m.onRequest(.microphone) }
            }
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    Text("YOU").font(t.font(9.5, .semibold)).tracking(t.tracking).foregroundStyle(t.dim).frame(width: 56, alignment: .leading)
                    Text(m.heard.isEmpty ? "…" : m.heard).font(t.font(14)).foregroundStyle(t.text.opacity(0.7)).lineLimit(1)
                }
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    Text("JARVIS").font(t.font(9.5, .semibold)).tracking(t.tracking).foregroundStyle(Ob.button(t)).frame(width: 56, alignment: .leading)
                    Text(m.said.isEmpty ? "…" : m.said).font(t.font(15)).foregroundStyle(t.text).lineLimit(2)
                }
            }
            .padding(18).frame(maxWidth: 560, alignment: .leading).tile(t)
        }
    }

    private func done(_ t: Theme) -> some View {
        VStack(spacing: 24) {
            CoreView(theme: t, phase: m.corePhase, levels: { (0.4, 0.55) }, still: m.still).frame(width: 150, height: 150)
            Text("You're all set, \(m.address).").font(Ob.heading(t, 40)).foregroundStyle(t.text)
            HStack(spacing: 14) {
                tip(t, "⌥ Space", "Talk to me, or stop me mid-sentence.")
                tip(t, "“Jarvis…”", "Say my name any time. I'm listening for it on this Mac.")
                tip(t, "Menu bar", "The waveform icon: the HUD, mini panel, history and settings.")
            }
            HStack(spacing: 26) {
                Toggle(isOn: Binding(get: { m.loginItem }, set: { on in
                    if m.live {
                        do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } } catch { Log.warn("app", "login item: \(error.localizedDescription)") }
                        m.loginItem = SMAppService.mainApp.status == .enabled
                    } else { m.loginItem = on }
                })) { Text("Open JARVIS when I log in").font(t.font(12.5)).foregroundStyle(t.text) }
                Toggle(isOn: $m.bootSequence) { Text("Play the start-up sequence").font(t.font(12.5)).foregroundStyle(t.text) }
            }
            .toggleStyle(.switch).tint(Ob.button(t))
        }
    }

    private func tip(_ t: Theme, _ key: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(key).font(Ob.heading(t, 19)).foregroundStyle(Ob.button(t))
            Text(text).font(t.font(12)).foregroundStyle(t.dim).fixedSize(horizontal: false, vertical: true)
        }
        .padding(18).frame(width: 240, height: 112, alignment: .topLeading).tile(t)
    }
}

// MARK: - onboarding pieces

enum Ob {
    static let good = Color(red: 0.30, green: 0.85, blue: 0.55)
    static let warn = Color(red: 1.0, green: 0.66, blue: 0.28)

    /// The theme's call-to-action colour.
    static func button(_ t: Theme) -> Color {
        switch t.style {
        case .dotMatrix, .glass: return .white
        case .stark: return t.accent
        case .hologram, .chronograph: return t.primary
        }
    }

    static func heading(_ t: Theme, _ size: CGFloat) -> Font {
        switch t.style {
        case .chronograph: return .system(size: size, weight: .regular, design: .serif)
        case .dotMatrix, .hologram: return .system(size: size * 0.86, weight: .regular, design: .monospaced)
        case .glass: return .system(size: size, weight: .light, design: .rounded)
        case .stark: return .system(size: size, weight: .light)
        }
    }

    struct Title: View {
        let theme: Theme
        let title: String
        let subtitle: String
        var body: some View {
            VStack(alignment: .leading, spacing: 10) {
                Text(title).font(Ob.heading(theme, 36)).foregroundStyle(theme.text)
                Text(subtitle).font(theme.font(14.5)).foregroundStyle(theme.dim).lineSpacing(3).frame(maxWidth: 640, alignment: .leading)
            }
        }
    }

    struct Caption: View {
        let theme: Theme
        let text: String
        var body: some View {
            Text(text.uppercased()).font(theme.font(10, .medium)).tracking(theme.tracking).foregroundStyle(theme.dim)
        }
    }

    struct Field: View {
        let theme: Theme
        let label: String
        let placeholder: String
        @Binding var text: String
        var body: some View {
            VStack(alignment: .leading, spacing: 9) {
                Caption(theme: theme, text: label)
                TextField(placeholder, text: $text)
                    .textFieldStyle(.plain)
                    .font(theme.font(17))
                    .foregroundStyle(theme.text)
                    .padding(.horizontal, 16).padding(.vertical, 13)
                    .tile(theme)
            }
        }
    }

    struct Chip: View {
        let theme: Theme
        let title: String
        let on: Bool
        let action: () -> Void
        var body: some View {
            Button(action: action) {
                Text(title).font(theme.font(12.5, .medium))
                    .foregroundStyle(on ? Color.black.opacity(0.85) : theme.text)
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(Capsule().fill(on ? Ob.button(theme) : Color.white.opacity(0.06)))
                    .overlay(Capsule().stroke(on ? Color.clear : Color.white.opacity(0.12), lineWidth: 1))
            }
            .buttonStyle(.plain)
        }
    }

    struct Primary: View {
        let theme: Theme
        let title: String
        let action: () -> Void
        var body: some View {
            Button(action: action) {
                HStack(spacing: 8) {
                    Text(title).font(theme.font(14, .semibold))
                    Image(systemName: "arrow.right").font(.system(size: 12, weight: .semibold))
                }
                .foregroundStyle(Color.black.opacity(0.88))
                .padding(.horizontal, 22).padding(.vertical, 12)
                .background(Capsule().fill(Ob.button(theme)))
                .shadow(color: Ob.button(theme).opacity(0.35), radius: 14, y: 4)
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.defaultAction)
        }
    }

    struct Secondary: View {
        let theme: Theme
        let title: String
        let action: () -> Void
        var body: some View {
            Button(action: action) {
                Text(title).font(theme.font(14, .medium)).foregroundStyle(theme.text)
                    .padding(.horizontal, 20).padding(.vertical, 12)
                    .background(Capsule().stroke(Color.white.opacity(0.18), lineWidth: 1))
            }
            .buttonStyle(.plain)
        }
    }

    struct Small: View {
        let theme: Theme
        let title: String
        var filled = false
        let action: () -> Void
        var body: some View {
            Button(action: action) {
                Text(title).font(theme.font(11.5, .semibold))
                    .foregroundStyle(filled ? Color.black.opacity(0.85) : theme.text)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(Capsule().fill(filled ? Ob.button(theme) : Color.white.opacity(0.08)))
                    .overlay(Capsule().stroke(filled ? Color.clear : Color.white.opacity(0.14), lineWidth: 1))
            }
            .buttonStyle(.plain)
        }
    }
}

extension OnboardingModel {
    /// Sample content for snapshots.
    static func sample(_ step: Step, theme: Theme = .dotMatrix) -> OnboardingModel {
        let m = OnboardingModel()
        m.live = false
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
        let at = Calendar.current.date(bySettingHour: 18, minute: 42, second: 7, of: Date())!
        m.still = at
        m.levels = { (0.45, 0.6) }
        return m
    }
}
