import AppKit
import AVFoundation
import Contacts
import EventKit
import JarvisCore
import ServiceManagement
import Speech
import SwiftUI

/// The settings window, in JARVIS's own design: a sidebar of pages, each a few calm cards.
final class SettingsWindow {
    private var window: NSWindow?
    private let conductor: Conductor
    private let hud: HUDModel
    private let onLook: () -> Void
    private let model = SettingsModel()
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
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 640),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.title = "JARVIS Settings"
            w.contentView = NSHostingView(rootView: view)
            w.contentMinSize = NSSize(width: 820, height: 560)
            w.appearance = NSAppearance(named: .darkAqua)
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        model.refreshPermissions()
    }
}

final class SettingsModel: ObservableObject {
    enum Pane: String, CaseIterable, Identifiable {
        case general, voice, brain, look, permissions, voiceID, camera, messages, iphone
        var id: String { rawValue }
        var title: String {
            switch self {
            case .general: return "General"
            case .voice: return "Voice"
            case .brain: return "Brain"
            case .look: return "Look"
            case .permissions: return "Permissions"
            case .voiceID: return "Voice ID"
            case .camera: return "Camera"
            case .messages: return "Messages"
            case .iphone: return "iPhone"
            }
        }
        var symbol: String {
            switch self {
            case .general: return "person.crop.circle"
            case .voice: return "waveform"
            case .brain: return "sparkle"
            case .look: return "circle.hexagongrid"
            case .permissions: return "lock.shield"
            case .voiceID: return "person.wave.2"
            case .camera: return "camera"
            case .messages: return "bubble.left.and.text.bubble.right"
            case .iphone: return "iphone"
            }
        }
    }

    @Published var pane: Pane = .general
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
    @Published var enrolStep = -1                  // -1: not teaching; 0…4: sentence being read
    @Published var recordings: [[Float]] = []
    @Published var recordingNow = false
    @Published var voiceIDStatus = VoiceID.shared.enrolled ? "I know your voice." : "Not set up yet."
    @Published var briefing = Settings.shared.briefing { didSet { guard live else { return }; Settings.shared.briefing = briefing } }
    @Published var camera = Settings.shared.camera
    @Published var cameraGestures = Settings.shared.cameraGestures { didSet { guard live else { return }; Settings.shared.cameraGestures = cameraGestures } }
    @Published var cameraOnlyOwner = Settings.shared.cameraOnlyOwner { didSet { guard live else { return }; Settings.shared.cameraOnlyOwner = cameraOnlyOwner } }
    @Published var faceStatus = Camera.shared.knowsOwner ? "I know your face." : "Not learnt yet."
    @Published var popUp = Settings.shared.popUp { didSet { guard live else { return }; Settings.shared.popUp = popUp } }
    @Published var hotkey = Settings.shared.hotkey
    @Published var sounds = Settings.shared.sounds { didSet { guard live else { return }; Settings.shared.sounds = sounds } }
    @Published var boot = Settings.shared.bootSequence { didSet { guard live else { return }; Settings.shared.bootSequence = boot } }
    @Published var companion = Settings.shared.companion
    @Published var companionHost = ""
    @Published var companionStatus = ""
    @Published var pairing = 0
    @Published var repairNote: Perm?

    /// For snapshots: nothing is read from the system.
    var live = true

    func refreshPermissions() {
        guard live else { return }
        var g: [Perm: Bool] = [:]
        for p in Perm.allCases { g[p] = p.granted }
        granted = g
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
    @Namespace var nav
    let tick = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    var body: some View {
        let t = hud.theme
        HStack(spacing: 0) {
            sidebar(t).frame(width: 214)
            Rectangle().fill(J.hairline).frame(width: 1)
            MaybeScroll(scrolls: m.live) {
                VStack(alignment: .leading, spacing: 14) { page(t) }
                    .padding(.horizontal, 36).padding(.top, 46).padding(.bottom, 36)
                    .frame(maxWidth: 680, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .id(m.pane)
                    .transition(.opacity.combined(with: .offset(y: 6)))
            }
        }
        .background(ZStack { Backdrop(theme: t).equatable(); Color.black.opacity(0.35) }.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .animation(.easeOut(duration: 0.18), value: m.pane)
        .onAppear { m.refreshPermissions() }
        .onReceive(tick) { _ in if m.pane == .permissions || m.pane == .messages { m.refreshPermissions() } }
    }

    // MARK: sidebar

    private func sidebar(_ t: Theme) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 10) {
                CoreView(theme: t, phase: .idle, levels: { (0, 0) }, still: hud.still).frame(width: 30, height: 30)
                VStack(alignment: .leading, spacing: 1) {
                    Text("JARVIS").font(.system(size: 13, weight: .semibold)).tracking(2).foregroundStyle(J.ink(t))
                    Text("Version \(AppInfo.version)").font(.system(size: 10.5)).foregroundStyle(J.mute(t))
                }
            }
            .padding(.horizontal, 10).padding(.bottom, 18)
            ForEach(SettingsModel.Pane.allCases) { p in
                let on = p == m.pane
                Button { m.pane = p } label: {
                    HStack(spacing: 10) {
                        Image(systemName: p.symbol).font(.system(size: 13)).frame(width: 18).foregroundStyle(on ? J.cta(t) : J.mute(t))
                        Text(p.title).font(.system(size: 13, weight: on ? .semibold : .regular)).foregroundStyle(on ? J.ink(t) : J.body(t))
                        Spacer()
                        if p == .permissions, m.live, m.granted[.microphone] == false { Circle().fill(J.warn).frame(width: 6, height: 6) }
                    }
                    .padding(.horizontal, 10).padding(.vertical, 7)
                    .background {
                        if on { RoundedRectangle(cornerRadius: 8, style: .continuous).fill(J.raise2).matchedGeometryEffect(id: "nav", in: nav) }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Spacer()
            JButton(theme: t, title: "Run setup again", symbol: "sparkles", kind: .quiet) { onSetup() }.padding(.horizontal, 8)
        }
        .padding(.horizontal, 12).padding(.top, 44).padding(.bottom, 16)
        .animation(J.spring, value: m.pane)
    }

    @ViewBuilder private func page(_ t: Theme) -> some View {
        switch m.pane {
        case .general: general(t)
        case .voice: voicePage(t)
        case .brain: brainPage(t)
        case .look: lookPage(t)
        case .permissions: permissionsPage(t)
        case .voiceID: voiceIDPage(t)
        case .camera: cameraPage(t)
        case .messages: messagesPage(t)
        case .iphone: phonePage(t)
        }
    }

    private func toggle(_ b: Binding<Bool>, _ t: Theme) -> some View { JToggle(theme: t, isOn: b) }

    private var addressOptions: [(String, String)] {
        var o: [(String, String)] = [("Sir", "sir"), ("Ma'am", "ma'am")]
        let n = m.name.trimmingCharacters(in: .whitespaces)
        if !n.isEmpty { o.append((n, n)) }
        if !o.contains(where: { $0.1 == m.address }) { o.append((m.address, m.address)) }
        return o
    }

    // MARK: general

    @ViewBuilder private func general(_ t: Theme) -> some View {
        JPageTitle(theme: t, title: "General", subtitle: "Who you are, your mornings, your home, and JARVIS himself.")
        JGroupLabel(theme: t, text: "You")
        JCard(theme: t) {
            JRow(theme: t, title: "Your name", detail: "Optional; he'll use it now and then.") { JField(theme: t, placeholder: "Tony", text: $m.name).frame(width: 220) }
            JDivider()
            JRow(theme: t, title: "How he addresses you") {
                JSegment(theme: t, options: addressOptions, selection: $m.address)
            }
            JDivider()
            JRow(theme: t, title: "Home city", detail: "For the weather and the morning briefing.") { JField(theme: t, placeholder: "Kolkata", text: $m.city).frame(width: 220) }
        }
        JGroupLabel(theme: t, text: "Mornings")
        JCard(theme: t) {
            JRow(theme: t, title: "Morning briefing", detail: "The first time you're at the Mac between 05:00 and noon: weather, your day, what's unread and the headlines. Say “Good morning” any time.") {
                toggle($m.briefing, t)
            }
            HStack { Spacer(); JButton(theme: t, title: "Brief me now", symbol: "sunrise") { conductor.giveBriefing() } }
        }
        JGroupLabel(theme: t, text: "Home")
        JCard(theme: t) {
            JRow(theme: t, title: "Shortcuts folder", detail: "Make shortcuts with Home actions (“Lights Off”, “Good Night”) in this folder, then just ask.") {
                JField(theme: t, placeholder: "Home", text: $m.homeFolder).frame(width: 160)
            }
        }
        JGroupLabel(theme: t, text: "JARVIS")
        JCard(theme: t) {
            JRow(theme: t, title: "Open at login") {
                toggle(Binding(get: { m.loginItem }, set: { on in
                    do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } }
                    catch { Log.warn("app", "login item: \(error.localizedDescription)") }
                    m.loginItem = SMAppService.mainApp.status == .enabled
                }), t)
            }
            JDivider()
            JRow(theme: t, title: "Version \(AppInfo.version)", detail: "Build \(AppInfo.build)") {
                JButton(theme: t, title: "Show the log", kind: .quiet) { NSWorkspace.shared.open(Log.file) }
            }
        }
    }

    // MARK: voice

    @ViewBuilder private func voicePage(_ t: Theme) -> some View {
        JPageTitle(theme: t, title: "Voice", subtitle: "How he sounds. He always listens on this Mac.")
        JCard(theme: t) {
            JRow(theme: t, title: "Voice", detail: m.mode == "gemini"
                 ? "Gemini Live: a warm, human voice and quick back-and-forth. Falls back to on-device if it's unavailable."
                 : "On-device: private and offline, Apple's best installed voice.") {
                JSegment(theme: t, options: [("Natural", "gemini"), ("On-device", "local")], selection: $m.mode)
            }
        }
        JGroupLabel(theme: t, text: "Natural voice · Gemini Live")
        JCard(theme: t) {
            if m.hasKey {
                JRow(theme: t, title: "Gemini key", detail: "Saved in your Keychain.") {
                    JButton(theme: t, title: "Remove", kind: .danger) { Settings.shared.setGeminiKey(nil); m.hasKey = false; m.geminiStatus = "" }
                }
            } else {
                JRow(theme: t, title: "Gemini key", detail: "Free from Google AI Studio. On the free tier, Google may use conversations to improve its products.") {
                    Link(destination: URL(string: "https://aistudio.google.com/apikey")!) {
                        Label("Get a key", systemImage: "arrow.up.right").font(.system(size: 12, weight: .medium)).foregroundStyle(J.body(t))
                    }
                }
                HStack(spacing: 10) {
                    JField(theme: t, placeholder: "Paste your Gemini API key", text: $m.key, secure: true, mono: true)
                    JButton(theme: t, title: "Save", kind: .primary, disabled: m.key.trimmingCharacters(in: .whitespaces).count < 20) {
                        Settings.shared.setGeminiKey(m.key); m.key = ""; m.hasKey = Settings.shared.geminiKey != nil
                    }
                }
            }
            JDivider()
            JRow(theme: t, title: "Voice") { JSelect(theme: t, options: Live.voices.map { ($0, $0) }, selection: $m.voice, width: 160) }
            JDivider()
            JRow(theme: t, title: "Accent") {
                JSelect(theme: t, options: ["British", "Irish", "Scottish", "American", "Indian English"].map { ($0, $0) }, selection: $m.accent, width: 160)
            }
            JDivider()
            HStack(spacing: 12) {
                JButton(theme: t, title: m.testing ? "Listening…" : "Hear Gemini", symbol: "play.fill", disabled: !m.hasKey || m.testing) { testGemini() }
                Text(m.geminiStatus).font(.system(size: 11.5)).foregroundStyle(J.mute(t)).lineLimit(2)
            }
        }
        JGroupLabel(theme: t, text: "On-device voice")
        JCard(theme: t) {
            JRow(theme: t, title: "Voice", detail: "Better voices: System Settings › Accessibility › Spoken Content › Manage Voices.") {
                JSelect(theme: t, options: [("Best available", "")] + LocalVoice.englishVoices().map { v in
                    ("\(v.name)\(v.quality == .premium ? " · premium" : v.quality == .enhanced ? " · enhanced" : "")", v.identifier)
                }, selection: $m.localVoice, width: 200)
            }
            HStack { Spacer(); JButton(theme: t, title: "Hear it", symbol: "play.fill") { conductor.voice.speak("Good evening, \(Settings.shared.address). All systems are ready.") } }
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

    @ViewBuilder private func brainPage(_ t: Theme) -> some View {
        JPageTitle(theme: t, title: "Brain", subtitle: "Claude Code, on this Mac with your own Claude plan: answers, research, your files, and doing things for you.")
        JCard(theme: t) {
            JRow(theme: t, title: "Claude Code", detail: m.brainStatus.isEmpty ? "Checking…" : m.brainStatus) {
                if let ok = m.brainOK { JStatus(theme: t, ok: ok, text: ok ? "Ready" : "Needs you") }
            }
            HStack(spacing: 10) {
                JButton(theme: t, title: "Check", symbol: "arrow.clockwise") { checkBrain() }
                JButton(theme: t, title: "Ask a test question", symbol: "bubble.left") { askBrain() }
                Spacer()
                if m.brainOK == false {
                    JButton(theme: t, title: "Install in Terminal", kind: .primary) { Onboarding.terminal("curl -fsSL https://claude.ai/install.sh | bash") }
                }
            }
        }
        JGroupLabel(theme: t, text: "Advanced")
        JCard(theme: t) {
            JRow(theme: t, title: "Model", detail: "Blank uses Claude Code's default.") { JField(theme: t, placeholder: "Default", text: $m.brainModel, mono: true).frame(width: 200) }
            JDivider()
            JRow(theme: t, title: "Fresh conversation", detail: "He forgets this session's context; your saved memories stay.") {
                JButton(theme: t, title: "Start fresh") { conductor.brain.forgetConversation() }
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
                if path != nil { m.brainStatus = v.map { "Version \($0.components(separatedBy: " ").first ?? $0), installed." } ?? "Installed, but it didn't answer."; m.brainOK = v != nil }
                else { m.brainStatus = "Not installed yet. One command in Terminal, then sign in with your Claude account."; m.brainOK = false }
            }
        }
    }

    private func askBrain() {
        m.brainStatus = "Asking…"
        conductor.brain.ask("Say hello in one short sentence.") { answer, isError in
            m.brainStatus = (isError ? "Problem: " : "“") + answer + (isError ? "" : "”")
            m.brainOK = !isError
        }
    }

    // MARK: look

    @ViewBuilder private func lookPage(_ t: Theme) -> some View {
        JPageTitle(theme: t, title: "Look", subtitle: "Five designs, each with its own core and sounds. Every window follows the one you choose.")
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 116), spacing: 12)], spacing: 12) {
            ForEach(Theme.all) { th in
                let on = th.id == t.id
                Button { hud.setTheme(th); onLook() } label: {
                    VStack(alignment: .leading, spacing: 8) {
                        CoreView(theme: th, phase: on ? .speaking : .idle, levels: { (0.35, 0.5) }, still: hud.still).frame(height: 84).frame(maxWidth: .infinity)
                        Text(th.name).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(th.text)
                        Text(th.blurb).font(.system(size: 10)).foregroundStyle(th.dim).lineLimit(2)
                    }
                    .padding(11)
                    .background(Backdrop(theme: th).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous)))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(on ? J.cta(th) : J.hairline, lineWidth: on ? 2 : 1))
                }
                .buttonStyle(.plain)
            }
        }
        JGroupLabel(theme: t, text: "Behaviour")
        JCard(theme: t) {
            JRow(theme: t, title: "Pop up when you say “Jarvis”", detail: "The mini panel appears while he listens and speaks.") { toggle($m.popUp, t) }
            JDivider()
            JRow(theme: t, title: "Talk shortcut", detail: "Talk, stop him mid-sentence, or end a conversation.") {
                HStack(spacing: 10) {
                    Keycap(theme: t, keys: "⌥ Space")
                    toggle(Binding(get: { m.hotkey }, set: { m.hotkey = $0; Settings.shared.hotkey = $0; onLook() }), t)
                }
            }
            JDivider()
            JRow(theme: t, title: "Interface sounds", detail: "Short, quiet sounds in the theme's own family. Timers always sound.") { toggle($m.sounds, t) }
            JDivider()
            JRow(theme: t, title: "Start-up sequence and greeting") { toggle($m.boot, t) }
        }
    }

    // MARK: permissions

    @ViewBuilder private func permissionsPage(_ t: Theme) -> some View {
        JPageTitle(theme: t, title: "Permissions", subtitle: "Each is used only for what it says. macOS asks once; after that, change them here or in System Settings.")
        ForEach(Perm.Group.allCases, id: \.rawValue) { g in
            JGroupLabel(theme: t, text: g.rawValue)
            JCard(theme: t) {
                let items = Perm.allCases.filter { $0.group == g }
                ForEach(Array(items.enumerated()), id: \.offset) { i, p in
                    if i > 0 { JDivider() }
                    JRow(theme: t, title: p.title, detail: p.why, symbol: p.symbol) {
                        if m.granted[p] == true { JStatus(theme: t, ok: true, text: "Allowed") }
                        else {
                            HStack(spacing: 6) {
                                if p.repairable { JButton(theme: t, title: "Repair", kind: .quiet) { p.repair(); m.repairNote = p } }
                                JButton(theme: t, title: m.live && !p.askable ? "Open Settings" : "Allow", kind: p.group == .essential ? .primary : .secondary) { request(p) }
                            }
                        }
                    }
                }
            }
        }
        if let p = m.repairNote, m.granted[p] != true {
            JCard(theme: t) {
                JRow(theme: t, title: "Now turn JARVIS on", detail: "In the System Settings window: switch JARVIS on under \(p.title). If he isn't listed, click + and choose JARVIS in Applications. This page updates by itself.", symbol: "arrow.turn.down.right") { EmptyView() }
            }
        }
        JGroupLabel(theme: t, text: "Automation")
        JCard(theme: t) {
            JRow(theme: t, title: "Controlling other apps", detail: "macOS asks the first time he controls Music, Messages or System Events. If you said no, turn JARVIS on under Automation.", symbol: "gearshape.2") {
                JButton(theme: t, title: "Open Settings") { openPrivacy("Privacy_Automation") }
            }
        }
    }

    private func request(_ p: Perm) {
        let refresh = { DispatchQueue.main.async { m.refreshPermissions() } }
        guard p.askable else { p.openSettings(); return }
        switch p {
        case .microphone: AudioEngine.requestMic { ok in refresh(); if ok { conductor.beginHearing() } }
        case .speech: SFSpeechRecognizerShim.request(refresh)
        case .calendars: Task { try? await conductor.tools.calendarAccess(); refresh() }
        case .reminders: Task { try? await conductor.tools.remindersAccess(); refresh() }
        case .contacts: Task { _ = await conductor.tools.contactsAccess(); refresh() }
        // macOS shows its own prompt only the first time; open the right page every time so Allow always does something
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

    @ViewBuilder private func voiceIDPage(_ t: Theme) -> some View {
        JPageTitle(theme: t, title: "Voice ID", subtitle: "Teach him your voice and he'll ignore “Jarvis” from the TV or anyone else. Learnt and kept on this Mac only.")
        if m.enrolStep >= 0 {
            JCard(theme: t, padding: 24) {
                HStack {
                    Text("Sentence \(m.enrolStep + 1) of \(VoiceID.sentences.count)").font(.system(size: 11, weight: .semibold)).tracking(1.2).foregroundStyle(J.mute(t))
                    Spacer()
                    HStack(spacing: 4) {
                        ForEach(0..<VoiceID.sentences.count, id: \.self) { i in
                            Capsule().fill(i < m.enrolStep ? J.cta(t) : (i == m.enrolStep ? J.cta(t).opacity(0.6) : J.raise2)).frame(width: 16, height: 3)
                        }
                    }
                }
                Text("“\(VoiceID.sentences[m.enrolStep])”").font(Ob.heading(t, 22)).foregroundStyle(J.ink(t)).fixedSize(horizontal: false, vertical: true)
                Text("Read it aloud at your normal distance from the Mac.").font(.system(size: 12)).foregroundStyle(J.mute(t))
                HStack(spacing: 10) {
                    JButton(theme: t, title: m.recordingNow ? "Listening…" : "Record", symbol: "mic.fill", kind: .primary, disabled: m.recordingNow) { recordSentence() }
                    JButton(theme: t, title: "Cancel", kind: .quiet) { m.enrolStep = -1; m.recordings = []; conductor.enrolling = false }
                }
            }
        } else {
            JCard(theme: t) {
                JRow(theme: t, title: "Your voice", detail: m.voiceIDStatus, symbol: "person.wave.2") {
                    if VoiceID.shared.enrolled { JStatus(theme: t, ok: true, text: "Learnt") }
                }
                HStack(spacing: 10) {
                    JButton(theme: t, title: VoiceID.shared.enrolled ? "Teach again" : "Teach JARVIS my voice", symbol: "mic", kind: VoiceID.shared.enrolled ? .secondary : .primary) {
                        m.recordings = []; m.enrolStep = 0; conductor.enrolling = true
                    }
                    if VoiceID.shared.enrolled {
                        JButton(theme: t, title: "Test it", disabled: m.recordingNow) { testVoice() }
                        Spacer()
                        JButton(theme: t, title: "Forget my voice", kind: .danger) { VoiceID.shared.forget(); m.voiceIDOn = false; m.voiceIDStatus = "Forgotten." }
                    }
                }
            }
            if VoiceID.shared.enrolled {
                JCard(theme: t) {
                    JRow(theme: t, title: "Answer only my voice") { toggle($m.voiceIDOn, t) }
                    JDivider()
                    JRow(theme: t, title: "How strict", detail: "If he sometimes ignores you, choose Relaxed. If others still wake him, choose Strict.") {
                        JSegment(theme: t, options: [("Relaxed", "relaxed"), ("Normal", "normal"), ("Strict", "strict")], selection: $m.strictness)
                    }
                }
            }
        }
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
                    m.voiceIDStatus = "Learnt. He now answers only your voice."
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

    @ViewBuilder private func cameraPage(_ t: Theme) -> some View {
        JPageTitle(theme: t, title: "Camera", subtitle: "Off unless you switch it on. Frames are looked at on this Mac a few times a second and never kept or sent anywhere.")
        JCard(theme: t) {
            JRow(theme: t, title: "Use the camera", detail: "The camera light stays on while it's in use.", symbol: "camera") {
                toggle(Binding(get: { m.camera }, set: { on in
                    m.camera = on; Settings.shared.camera = on
                    if on { Camera.shared.start() } else { Camera.shared.stop() }
                }), t)
            }
            if let p = Camera.shared.problem, m.live { JStatus(theme: t, ok: false, text: p) }
        }
        if m.camera {
            JCard(theme: t) {
                JRow(theme: t, title: "Presence", detail: "He notices when you sit down; the first time each morning, that's when he gives the briefing.", symbol: "figure.seated.side") { EmptyView() }
                JDivider()
                JRow(theme: t, title: "Recognise me", detail: m.faceStatus, symbol: "faceid") {
                    HStack(spacing: 8) {
                        JButton(theme: t, title: Camera.shared.knowsOwner ? "Learn again" : "Learn my face") {
                            m.faceStatus = "Look at the camera for a few seconds…"
                            Camera.shared.learnOwner { ok in m.faceStatus = ok ? "Learnt. I know your face." : "I couldn't see your face clearly; try again facing the camera in good light." }
                        }
                        if Camera.shared.knowsOwner { JButton(theme: t, title: "Forget", kind: .danger) { Camera.shared.forgetOwner(); m.faceStatus = "Forgotten." } }
                    }
                }
                JDivider()
                JRow(theme: t, title: "Answer only when I'm at the Mac") { toggle($m.cameraOnlyOwner, t).disabled(!Camera.shared.knowsOwner).opacity(Camera.shared.knowsOwner ? 1 : 0.4) }
                JDivider()
                JRow(theme: t, title: "Hand gestures", detail: "✋ Open palm: stop talking.  👍 Yes.  👎 No.  Hold for half a second.", symbol: "hand.raised") { toggle($m.cameraGestures, t) }
            }
        }
    }

    // MARK: messages

    @ViewBuilder private func messagesPage(_ t: Theme) -> some View {
        JPageTitle(theme: t, title: "Messages", subtitle: "iMessage, WhatsApp and email. He reads what's unread and sends only after you say yes.")
        JGroupLabel(theme: t, text: "Email")
        JCard(theme: t) {
            JRow(theme: t, title: "Email account") {
                JSegment(theme: t, options: [("None", ""), ("Gmail", "gmail"), ("Mailspring", "mailspring")], selection: $m.emailProvider)
            }
            if m.emailProvider == "gmail" {
                JDivider()
                Text("Uses your own free Google Cloud credentials (a “Desktop app” OAuth client). The setup guide walks through it in about five minutes.")
                    .font(.system(size: 11.5)).foregroundStyle(J.mute(t))
                JField(theme: t, placeholder: "Client ID", text: $m.gmailId, mono: true)
                JField(theme: t, placeholder: Gmail.shared.clientSecret.isEmpty ? "Client secret" : "Client secret (saved)", text: $m.gmailSecret, secure: true, mono: true)
                HStack(spacing: 10) {
                    JButton(theme: t, title: "Save", disabled: m.gmailId.trimmingCharacters(in: .whitespaces).isEmpty) {
                        Gmail.shared.saveCredentials(id: m.gmailId, secret: m.gmailSecret.isEmpty ? Gmail.shared.clientSecret : m.gmailSecret)
                        m.gmailSecret = ""; m.gmailStatus = "Saved. Now sign in."
                    }
                    JButton(theme: t, title: m.signingIn ? "Waiting for the browser…" : "Sign in with Google", kind: .primary, disabled: m.signingIn || Gmail.shared.clientId.isEmpty) {
                        m.signingIn = true; m.gmailStatus = "Finish signing in in your browser."
                        Task {
                            do { let who = try await Gmail.shared.signIn(); await MainActor.run { m.gmailStatus = "Signed in as \(who)."; m.signingIn = false } }
                            catch { await MainActor.run { m.gmailStatus = error.localizedDescription; m.signingIn = false } }
                        }
                    }
                    if Gmail.shared.signedIn { JButton(theme: t, title: "Sign out", kind: .quiet) { Gmail.shared.signOut(); m.gmailStatus = "Signed out." } }
                }
                HStack {
                    Text(m.gmailStatus).font(.system(size: 11.5)).foregroundStyle(J.mute(t))
                    Spacer()
                    Link(destination: URL(string: "https://console.cloud.google.com/auth/clients")!) {
                        Label("Google Cloud console", systemImage: "arrow.up.right").font(.system(size: 11.5, weight: .medium)).foregroundStyle(J.body(t))
                    }
                }
            }
            if m.emailProvider == "mailspring" {
                JDivider()
                JStatus(theme: t, ok: Mailspring.installed, text: Mailspring.installed ? "Mailspring is installed." : "Mailspring isn't installed.")
                JStatus(theme: t, ok: m.mailspringData, text: m.mailspringData ? "He can read your Mailspring mail." : "Needs Full Disk Access to read your mail.")
                Text("He opens a ready draft and, with Accessibility allowed, presses Send for you, then checks it went.").font(.system(size: 11.5)).foregroundStyle(J.mute(t))
            }
        }
        JGroupLabel(theme: t, text: "WhatsApp")
        JCard(theme: t) {
            JStatus(theme: t, ok: WhatsApp.installed, text: WhatsApp.installed ? "WhatsApp for Mac is installed." : "Install WhatsApp from the Mac App Store and sign in.")
            JStatus(theme: t, ok: m.whatsAppData, text: m.whatsAppData ? "He can read your WhatsApp messages." : "Needs Full Disk Access to read WhatsApp.")
            JStatus(theme: t, ok: m.granted[.accessibility] == true, text: m.granted[.accessibility] == true ? "He can press Send in WhatsApp." : "Needs Accessibility to send for you.")
        }
        JGroupLabel(theme: t, text: "iMessage and texts")
        JCard(theme: t) {
            JStatus(theme: t, ok: m.granted[.files] == true, text: m.granted[.files] == true ? "He can read your messages." : "Needs Full Disk Access to read messages.")
            if m.granted[.files] != true { HStack { Spacer(); JButton(theme: t, title: "Open Full Disk Access") { Perm.files.openSettings() } } }
        }
    }

    // MARK: iPhone

    @ViewBuilder private func phonePage(_ t: Theme) -> some View {
        let addrs = m.live ? Companion.addresses() : (local: ["192.168.1.20"], tailscale: [String]())
        let hosts = addrs.tailscale + addrs.local
        let host = hosts.contains(m.companionHost) ? m.companionHost : (hosts.first ?? "")
        JPageTitle(theme: t, title: "iPhone", subtitle: "A small JARVIS app for your phone, served by this Mac. Type or dictate; the answer appears there.")
        JCard(theme: t) {
            JRow(theme: t, title: "Let my iPhone talk to JARVIS", detail: "Only a phone that scanned this code can use it.", symbol: "iphone") {
                toggle(Binding(get: { m.companion }, set: { on in
                    m.companion = on; Settings.shared.companion = on
                    if on {
                        do { try Companion.shared.start(); m.companionStatus = "" }
                        catch { m.companionStatus = error.localizedDescription; m.companion = false; Settings.shared.companion = false }
                    } else { Companion.shared.stop() }
                }), t)
            }
            if !m.companionStatus.isEmpty { JStatus(theme: t, ok: false, text: m.companionStatus) }
        }
        if m.companion {
            JCard(theme: t, padding: 22) {
                if hosts.isEmpty {
                    JStatus(theme: t, ok: false, text: "This Mac isn't on a network right now.")
                } else {
                    if hosts.count > 1 {
                        JRow(theme: t, title: "Address") {
                            JSelect(theme: t, options: hosts.map { ($0.hasPrefix("100.") ? "\($0) · Tailscale, anywhere" : "\($0) · home Wi-Fi", $0) },
                                    selection: Binding(get: { host }, set: { m.companionHost = $0 }), width: 250)
                        }
                    }
                    let url = m.pairing >= 0 ? Companion.shared.url(host: host) : ""
                    HStack(alignment: .top, spacing: 22) {
                        if let img = Companion.qr(url) {
                            Image(nsImage: img).interpolation(.none).resizable().frame(width: 168, height: 168)
                                .padding(10).background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white))
                        }
                        VStack(alignment: .leading, spacing: 12) {
                            step(t, 1, "Point your iPhone's Camera at the code.")
                            step(t, 2, "Open the link in Safari.")
                            step(t, 3, "Share › Add to Home Screen.")
                            Text(host.hasPrefix("100.") ? "With Tailscale on both, it works from anywhere." : "Same Wi-Fi needed. Install Tailscale on both to use it anywhere.")
                                .font(.system(size: 11.5)).foregroundStyle(J.mute(t))
                            JButton(theme: t, title: "New pairing code", symbol: "arrow.triangle.2.circlepath", kind: .quiet) { Companion.shared.newToken(); m.pairing += 1 }
                        }
                    }
                }
            }
        }
    }

    private func step(_ t: Theme, _ n: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(n)").font(.system(size: 11, weight: .bold, design: .rounded)).foregroundStyle(.black.opacity(0.85))
                .frame(width: 18, height: 18).background(Circle().fill(J.cta(t)))
            Text(text).font(.system(size: 13)).foregroundStyle(J.ink(t))
        }
    }
}

/// Speech-recognition permission, asked through the Speech framework.
enum SFSpeechRecognizerShim {
    static func request(_ done: @escaping () -> Void) {
        SFSpeechRecognizer.requestAuthorization { _ in done() }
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
