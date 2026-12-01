import SwiftUI
import JournalPlatform

/// Location capture, AI models (Apple first, then the user's own server) and discovery.
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var settings = IntelligenceSettings.load()
    @State private var apiKey = Keychain.get(IntelligenceSettings.apiKeyAccount) ?? ""
    @State private var urlsText = ""

    var body: some View {
        Form {
            Section {
                Picker("Record", selection: $settings.capture) {
                    Text("Off").tag(CaptureLevel.off)
                    Text("Places only").tag(CaptureLevel.placesOnly)
                    Text("Places and activities").tag(CaptureLevel.placesAndRecording)
                }
                LabeledContent("Stop recording at") {
                    Stepper("\(Int(settings.stopRecordingAtBattery * 100))% battery",
                            value: $settings.stopRecordingAtBattery, in: 0.05...0.5, step: 0.05)
                }
            } header: {
                Text("Location")
            } footer: {
                Text("Places only uses cell and Wi-Fi to note where you stop, with very little battery. It mostly stops without cell signal, so start a multi-day recording for river and backcountry trips; GPS works without signal.")
            }

            Section {
                LabeledContent("Last sent", value: Self.when(model.sync.lastSent))
                LabeledContent("Last received", value: Self.when(model.sync.lastReceived))
                if let problem = model.sync.problem {
                    Label(problem, systemImage: "exclamationmark.icloud").foregroundStyle(.red)
                }
            } header: {
                Text("iCloud sync")
            } footer: {
                Text(model.syncEnabled ? "Since the app opened. Changes go to your other devices while the app is open." : "Sign in to iCloud to sync this journal with your other devices.")
            }

            if HealthWorkouts.isAvailable {
                Section {
                    Toggle("Use workouts from Apple Health", isOn: $settings.useHealthWorkouts)
                        .onChange(of: settings.useHealthWorkouts) { _, on in
                            if on { Task { await HealthWorkouts.requestAuthorization() } }
                        }
                } header: {
                    Text("Apple Health")
                } footer: {
                    Text("Hikes, rides, ski days and paddles you record on Apple Watch fill in the day: the route, distance, climb, heart rate and energy, and the activity. Read only; nothing is written to Health.")
                }
            }

            Section {
                Picker("Look up facts", selection: $settings.discovery) {
                    Text("Automatically").tag(IntelligenceSettings.DiscoveryMode.automatic)
                    Text("Ask first").tag(IntelligenceSettings.DiscoveryMode.askFirst)
                    Text("Off").tag(IntelligenceSettings.DiscoveryMode.off)
                }
            } header: {
                Text("Research")
            } footer: {
                Text("Research sends place names, coordinates, the activity and the date to the sites it searches and to the AI model. It never sends your photos or your writing.")
            }

            Section {
                Toggle("Private Cloud Compute", isOn: $settings.useApplePCC)
                    .disabled(!AppleResearchModel.privateCloudComputeEntitled)
                Toggle("On this device", isOn: $settings.useAppleOnDevice)
            } header: {
                Text("Apple models")
            } footer: {
                if !AppleResearchModel.privateCloudComputeEntitled {
                    Text("Private Cloud Compute isn't enabled for this build yet. Research uses the on-device model, then your model server.")
                }
            }

            Section {
                Toggle("Use my model server", isOn: $settings.useOwnServer)
                if settings.useOwnServer {
                    Toggle("Try my server first", isOn: $settings.preferOwnServer)
                    VStack(alignment: .leading) {
                        Text("Addresses, tried in order").font(.caption).foregroundStyle(.secondary)
                        TextField("Server addresses", text: $urlsText, prompt: Text("http://studio.local:8080"), axis: .vertical)
                            .labelsHidden()
                            .lineLimit(2...4)
                            .autocorrectionDisabled()
                            #if os(iOS)
                            .textInputAutocapitalization(.never)
                            .keyboardType(.URL)
                            #endif
                    }
                    TextField("Model", text: $settings.serverModel)
                        .autocorrectionDisabled()
                    SecureField("API key", text: $apiKey)
                }
            } header: {
                Text("My models")
            } footer: {
                Text("An OpenAI-compatible server such as ai-swap. Put the home network address first and the Tailscale name next (e.g. http://studio.your-tailnet.ts.net:8080) so it still works away from home. The key is kept in iCloud Keychain.")
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Settings")
        .onAppear { urlsText = settings.serverURLs.joined(separator: "\n") }
        .onChange(of: settings) { settings.save() }
        .onChange(of: urlsText) {
            settings.serverURLs = urlsText.split(whereSeparator: \.isNewline).map(String.init).filter { !$0.isEmpty }
        }
        .onChange(of: apiKey) { Keychain.set(apiKey, for: IntelligenceSettings.apiKeyAccount) }
    }

    static func when(_ date: Date?) -> String {
        date.map { $0.formatted(date: .omitted, time: .shortened) } ?? "Not yet"
    }
}
