#if os(macOS)
import JarvisKit
import SwiftUI

struct SettingsView: View {
    @Bindable var settings: Settings
    var conductor: Conductor
    var check: MacCheck
    @State private var voiceSetup: VoiceSetup

    init(settings: Settings, conductor: Conductor, check: MacCheck) {
        self.settings = settings
        self.conductor = conductor
        self.check = check
        _voiceSetup = State(initialValue: VoiceSetup(conductor: conductor))
    }

    var body: some View {
        Form {
            Section("His voice") {
                VoicePicker(setup: voiceSetup).padding(.vertical, 4)
                if voiceSetup.state != .ready, !voiceSetup.downloading {
                    Button("Download his voice") { Task { await voiceSetup.get() } }
                }
                LabeledContent("Speed") {
                    Slider(value: $settings.speed, in: 0.8...1.25, step: 0.05).frame(width: 220)
                }
            }
            Section("His mind") {
                Picker("Claude model", selection: $settings.model) {
                    Text("Sonnet: quick").tag("sonnet")
                    Text("Opus: deepest").tag("opus")
                }
                Text("Takes effect the next time JARVIS starts.").font(.callout).foregroundStyle(.secondary)
            }
            Section("His look") {
                ThemePicker().padding(.vertical, 4)
            }
            Section("You") {
                TextField("He calls you", text: $settings.address)
                TextField("Your city", text: $settings.city)
            }
            Section("His hands") {
                HandsAccessView().padding(.vertical, 4)
            }
            Section("This Mac") {
                MacCheckView(check: check)
            }
        }
        .formStyle(.grouped)
        .frame(width: 560)
        .fixedSize(horizontal: false, vertical: true)
        .preferredColorScheme(.dark)
    }
}
#endif
