#if os(macOS)
import JarvisKit
import SwiftUI

struct SettingsView: View {
    @Bindable var settings: Settings
    var conductor: Conductor
    @State private var key = ""
    @State private var keySaved = false

    var body: some View {
        Form {
            Section("Voice") {
                LabeledContent("Gemini key") {
                    HStack {
                        SecureField(settings.geminiKey == nil ? "Paste your key" : "Saved", text: $key)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 260)
                        Button(keySaved ? "Saved" : "Save") {
                            settings.geminiKey = key
                            key = ""
                            keySaved = settings.geminiKey != nil
                            conductor.keyChanged()
                        }
                        .disabled(key.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
                Link("Get a free key from Google AI Studio", destination: URL(string: "https://aistudio.google.com/apikey")!)
                    .font(.callout)
                Text("Free. On Google's free tier, Google may use conversations to improve its products.")
                    .font(.callout).foregroundStyle(.secondary)
                TextField("His voice", text: $settings.voice)
            }
            Section("You") {
                TextField("He calls you", text: $settings.address)
                TextField("Your city", text: $settings.city)
            }
            Section("This Mac") {
                LabeledContent("Echo cancellation", value: conductor.echoCancelling ? "On" : "Off")
                LabeledContent("Claude Code", value: Brain.claudePath() == nil ? "Not installed" : "Installed")
            }
        }
        .formStyle(.grouped)
        .frame(width: 520)
        .fixedSize(horizontal: false, vertical: true)
        .preferredColorScheme(.dark)
    }
}
#endif
