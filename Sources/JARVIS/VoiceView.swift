#if os(macOS)
import JarvisKit
import SwiftUI

/// Getting his voice and choosing it: downloads Kokoro once (with progress), then each voice is
/// played aloud when picked. Used by setup and by Settings.
@MainActor
@Observable
final class VoiceSetup {
    enum State: Equatable { case notDownloaded, downloading(Double), ready, failed(String) }

    var state: State
    private(set) var playing: String?
    var downloading: Bool { if case .downloading = state { return true } else { return false } }
    let conductor: Conductor

    init(conductor: Conductor) {
        self.conductor = conductor
        state = Kokoro.Model.installed ? .ready : .notDownloaded
    }

    var sample: String {
        let who = conductor.settings.address.isEmpty ? "sir" : conductor.settings.address
        return "Good \(SetupView.partOfDay()), \(who). I'm JARVIS. This is how I'll sound."
    }

    /// Downloads (if needed), loads and plays the chosen voice.
    func get() async {
        state = .downloading(0)
        let r = await Checks.voice(conductor, speak: nil) { [weak self] p in
            Task { @MainActor in
                if case .downloading = self?.state { self?.state = .downloading(p) }
            }
        }
        state = r.ok ? .ready : .failed(r.detail)
        if r.ok { await play(conductor.settings.voice) }
    }

    func choose(_ v: Kokoro.Voice) {
        conductor.settings.voice = v.name
        guard state == .ready else { return }
        Task { await play(v.name) }
    }

    func play(_ name: String) async {
        guard playing == nil else { return }
        playing = name
        _ = await Checks.voice(conductor, speak: sample) { _ in }
        playing = nil
    }
}

/// The voices as a list: pick one to hear it.
struct VoicePicker: View {
    var setup: VoiceSetup
    @Environment(Appearance.self) private var look

    var body: some View {
        let t = look.theme
        VStack(alignment: .leading, spacing: 10) {
            switch setup.state {
            case .notDownloaded:
                Text("His voice runs on this Mac. It's a one-time download of about \(Self.size).")
                    .font(t.body(13)).foregroundStyle(t.c(\.dim))
            case .downloading(let p):
                VStack(alignment: .leading, spacing: 6) {
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            Capsule().fill(t.c(\.hairline))
                            Capsule().fill(t.c(\.him)).frame(width: max(6, g.size.width * p))
                        }
                    }
                    .frame(height: 6)
                    .animation(.easeOut(duration: Design.Motion.quick), value: p)
                    Text(t.label("Downloading his voice · \(Int(p * 100))%")).font(t.mono(11)).tracking(t.labelTracking).foregroundStyle(t.c(\.dim))
                }
            case .failed(let why):
                Label(why, systemImage: "exclamationmark.circle.fill").font(t.body(13)).foregroundStyle(t.c(\.problem))
                    .fixedSize(horizontal: false, vertical: true)
            case .ready:
                EmptyView()
            }
            HStack(spacing: 8) {
                ForEach(Kokoro.voices) { v in
                    let chosen = setup.conductor.settings.voice == v.name
                    Button { setup.choose(v) } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(v.name).font(t.medium(14)).foregroundStyle(t.c(\.text))
                                if setup.playing == v.name {
                                    Image(systemName: "waveform").font(.system(size: 11, weight: .semibold)).foregroundStyle(t.c(\.him))
                                        .symbolEffect(.variableColor.iterative)
                                }
                            }
                            Text(v.blurb).font(t.body(11)).foregroundStyle(t.c(\.dim)).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12).padding(.vertical, 10)
                        .background(RoundedRectangle(cornerRadius: 10).fill(chosen ? t.c(\.him).opacity(0.12) : t.c(\.surface)))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(chosen ? t.c(\.him) : t.c(\.hairline), lineWidth: chosen ? 1.5 : 1))
                    }
                    .buttonStyle(.plain)
                    .help(setup.state == .ready ? "Hear \(v.name)" : v.name)
                }
            }
        }
    }

    static var size: String {
        let mb = Double(Kokoro.Model.totalBytes) / 1_000_000
        return mb > 0 ? "\(Int(mb.rounded())) MB" : "150 MB"
    }
}
#endif
