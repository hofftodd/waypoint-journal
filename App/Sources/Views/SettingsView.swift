import SwiftUI
import JournalCore
import JournalPlatform

/// Location capture, AI models (Apple first, then the user's own server) and discovery.
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var settings = IntelligenceSettings.load()
    @State private var apiKey = Keychain.get(IntelligenceSettings.apiKeyAccount) ?? ""
    @State private var urlsText = ""
    @State private var anthropicKey = Keychain.get(IntelligenceSettings.anthropicKeyAccount) ?? ""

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

            Section {
                Button("Update All Days with AI", systemImage: "sparkles") { Task { await model.updateAllDays() } }
                    .disabled(model.updatingAll != nil)
                if let progress = model.updatingAll {
                    ProgressView("Queueing \(progress.done) of \(progress.total) days",
                                 value: Double(progress.done), total: Double(max(progress.total, 1)))
                }
            } header: {
                Text("Journal")
            } footer: {
                Text("Finds each day's night again and redoes its weather, trail, research, title, summary and prompts. Activities, your writing and anything you've entered are kept. The lookups take a while; they carry on in the background.")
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
                Text("Research sends place names, coordinates, the activity and the date to the sites it searches and to the model you choose below. It never sends your photos or your writing.")
            }

            Section {
                ForEach(ModelJob.allCases) { job in
                    Picker(job.title, selection: Binding { settings.choice(for: job) } set: { settings.setChoice($0, for: job) }) {
                        // Private Cloud Compute needs a permission from Apple this app doesn't have.
                        ForEach(ModelChoice.allCases.filter { $0 != .applePCC || AppleResearchModel.privateCloudComputeEntitled }) { choice in
                            Text(label(choice)).tag(choice)
                        }
                    }
                }
                Toggle("If it can't be reached, use the on-device model", isOn: $settings.fallBackToDevice)
            } header: {
                Text("Which model does what")
            } footer: {
                Text("Automatic tries Apple's models and your server in the order set below. A model that isn't set up yet is skipped. With the fallback off, research waits and tries again later; the activity and summary fall back to the app's own rules. A model that answers but is busy is always waited for, never replaced. These choices, and the settings for research and your models, are the same on all your devices through iCloud; location and Apple Health are set on each device.")
            }

            Section {
                if AppleResearchModel.privateCloudComputeEntitled {
                    Toggle("Private Cloud Compute", isOn: $settings.useApplePCC)
                }
                Toggle("On this device", isOn: $settings.useAppleOnDevice)
            } header: {
                Text("Apple models")
            } footer: {
                Text("Free and private. This switch applies to Automatic.")
            }

            Section {
                Toggle("Use my model server", isOn: $settings.useOwnServer)
                if settings.useOwnServer {
                    Toggle("Try my server first", isOn: $settings.preferOwnServer)
                }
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
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                LabeledContent("Context window") {
                    TextField("Tokens", value: $settings.serverContextTokens, format: .number.grouping(.never))
                        .multilineTextAlignment(.trailing)
                        #if os(iOS)
                        .keyboardType(.numberPad)
                        #endif
                }
                SecureField("API key", text: $apiKey)
                ModelTestRow(title: "Test my server") { settings.model(.ownServer) }
            } header: {
                Text("My models")
            } footer: {
                Text("An OpenAI-compatible server such as ai-swap. Put the home network address first and the Tailscale name next (e.g. http://studio.your-tailnet.ts.net:8080) so it still works away from home. Pages are cut to fit the context window, in tokens. The first switch adds the server to Automatic. The key is kept in iCloud Keychain.")
            }

            Section {
                SecureField("Anthropic API key", text: $anthropicKey)
                ModelTestRow(title: "Test Claude Haiku") { settings.model(.claudeHaiku) }
                ModelTestRow(title: "Test Claude Sonnet") { settings.model(.claudeSonnet) }
                ModelTestRow(title: "Test Claude Opus") { settings.model(.claudeOpus) }
                LabeledContent("Spent this month", value: Self.spend(ModelSpend.month()))
                ForEach(ModelSpend.all().dropFirst().prefix(5), id: \.month) { entry in
                    LabeledContent(entry.month, value: Self.spend(entry.spend))
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("Claude (paid)")
            } footer: {
                Text("Claude Haiku, Sonnet or Opus 5.5 through Anthropic's API, billed to your Anthropic account. In the comparison a day cost about half a cent on Haiku, 9 cents on Sonnet and 19 cents on Opus; Opus got every activity and every quote right. Nothing is sent to Anthropic unless you add a key and choose Claude for a job above. It then receives what any research model does: place names, coordinates, the activity, the date and the text of the pages read. Never your photos or your writing. Spend is counted on this device from the API's own token counts, all three models together.")
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Settings")
        .onAppear { urlsText = settings.serverURLs.joined(separator: "\n") }
        .onChange(of: settings) { settings.save() }
        // Model choices made on another device (SettingsSync).
        .onReceive(NotificationCenter.default.publisher(for: SettingsSync.changedElsewhere)) { _ in
            settings = IntelligenceSettings.load()
            urlsText = settings.serverURLs.joined(separator: "\n")
        }
        .onChange(of: urlsText) {
            settings.serverURLs = urlsText.split(whereSeparator: \.isNewline).map(String.init).filter { !$0.isEmpty }
        }
        .onChange(of: apiKey) { Keychain.set(apiKey, for: IntelligenceSettings.apiKeyAccount) }
        .onChange(of: anthropicKey) { Keychain.set(anthropicKey, for: IntelligenceSettings.anthropicKeyAccount) }
    }

    /// A model's name in the pickers, saying so when it isn't set up.
    private func label(_ choice: ModelChoice) -> String {
        choice == .automatic || settings.model(choice) != nil ? choice.title : "\(choice.title) (not set up)"
    }

    static func spend(_ month: ModelSpend.Month) -> String {
        guard month.usage.calls > 0 else { return "Nothing" }
        // Under a cent is the usual case; show enough digits to mean something.
        let dollars = month.dollars < 0.10 ? String(format: "$%.3f", month.dollars) : String(format: "$%.2f", month.dollars)
        return "\(dollars) · \(month.usage.calls) requests"
    }

    static func when(_ date: Date?) -> String {
        date.map { $0.formatted(date: .omitted, time: .shortened) } ?? "Not yet"
    }
}

/// A button that sends one small request to a model and says whether it worked.
private struct ModelTestRow: View {
    let title: String
    let model: () -> (any ResearchModel)?
    @State private var running = false
    @State private var result: (ok: Bool, message: String)?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                running = true
                result = nil
                Task {
                    result = await ModelCheck.run(model())
                    running = false
                }
            } label: {
                HStack {
                    Text(title)
                    if running { ProgressView().controlSize(.small) }
                }
            }
            .disabled(running)
            if let result {
                Label(result.message, systemImage: result.ok ? "checkmark.circle" : "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(result.ok ? .green : .red)
            }
        }
    }
}
