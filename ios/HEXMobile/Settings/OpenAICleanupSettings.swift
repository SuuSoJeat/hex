import SwiftUI

struct OpenAICleanupRow: View {
    @State private var showing = false
    @AppStorage(OpenAICleanup.enabledKey, store: KeyboardBridge.sharedDefaults) private var enabled = false

    var body: some View {
        Button { showing = true } label: {
            HStack {
                Text("OpenAI cleanup")
                Spacer()
                Text(enabled ? "On" : "Off").foregroundStyle(HexTheme.textMuted)
                Image(systemName: "chevron.right").font(.footnote)
            }
            .foregroundStyle(HexTheme.textBase)
            .padding(16)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $showing) { OpenAICleanupSettings() }
    }
}

private struct OpenAICleanupSettings: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(OpenAICleanup.enabledKey, store: KeyboardBridge.sharedDefaults) private var enabled = false
    @AppStorage(OpenAICleanup.modelKey, store: KeyboardBridge.sharedDefaults) private var model = OpenAICleanup.defaultModel
    @AppStorage(OpenAICleanup.presetKey, store: KeyboardBridge.sharedDefaults) private var preset = OpenAICleanup.Preset.refined
    @AppStorage(OpenAICleanup.customKey, store: KeyboardBridge.sharedDefaults) private var custom = ""
    @AppStorage(OpenAICleanup.statusKey, store: KeyboardBridge.sharedDefaults) private var status = ""
    @State private var key = ""
    @State private var saved = OpenAICredential.read() != nil
    @State private var error = false

    private var valid: Bool {
        saved && !model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            (preset != .custom || !custom.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("When enabled, Hex sends each final transcript and your prompt to OpenAI for editing. Audio and live previews stay on this iPhone. OpenAI API charges apply.")
                    Toggle("Use OpenAI cleanup", isOn: $enabled)
                        .disabled(!valid && !enabled)
                    if !status.isEmpty { Text(status).font(.footnote) }
                } footer: {
                    Text("Save a key and choose a prompt to enable. OpenAI edits first, then Dictation style formats the result. Verbatim skips cleanup. If OpenAI is unavailable, Hex keeps the local result.")
                }
                Section {
                    SecureField(saved ? "Replacement API key" : "OpenAI API key", text: $key)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button(saved ? "Replace key" : "Save key") {
                        let value = key.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !value.contains(where: { $0.isWhitespace }), OpenAICredential.save(value) else {
                            error = true
                            return
                        }
                        key = ""
                        KeyboardBridge.sharedDefaults?.removeObject(forKey: OpenAICleanup.cachedLuna)
                        KeyboardBridge.sharedDefaults?.removeObject(forKey: OpenAICleanup.checkedLuna)
                        saved = true
                        error = false
                        status = ""
                    }.disabled(key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if saved {
                        Button("Remove key", role: .destructive) {
                            enabled = false
                            error = !OpenAICredential.remove()
                            saved = error
                            key = ""
                            status = ""
                        }
                    }
                    if error { Text("Couldn’t update the key. Check the key and try again.").foregroundStyle(.red) }
                    Link("Manage OpenAI API keys", destination: URL(string: "https://platform.openai.com/api-keys")!)
                } header: { Text("API key") } footer: {
                    Text("Stored in this iPhone’s Keychain and shared with the Hex keyboard. Keyboard requests require Full Access.")
                }
                Section {
                    Menu {
                        ForEach(OpenAICleanup.Model.allCases, id: \.self) { option in
                            Button {
                                model = option.rawValue
                            } label: {
                                if model == option.rawValue {
                                    Label(option.title, systemImage: "checkmark")
                                } else {
                                    Text(option.title)
                                }
                            }
                        }
                    } label: {
                        LabeledContent("Model", value: OpenAICleanup.Model(rawValue: model)?.title ?? "Custom")
                    }
                    TextField("OpenAI model ID", text: $model)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } footer: {
                    if model == OpenAICleanup.Model.latest.rawValue {
                        Text("Latest Luna checks your OpenAI models daily during cleanup. It uses the last known version or GPT-6 Luna if the list is unavailable.")
                    } else {
                        Text("Choose a model or enter a custom model ID. Availability and pricing depend on your OpenAI account.")
                    }
                }
                Section {
                    Picker("Style", selection: $preset) {
                        ForEach(OpenAICleanup.Preset.allCases, id: \.self) { Text($0.rawValue) }
                    }
                    if preset == .custom {
                        TextField("How should Hex edit your words?", text: $custom, axis: .vertical)
                            .lineLimit(4...10)
                    } else {
                        Text(preset.prompt).foregroundStyle(.secondary)
                    }
                } header: { Text("Prompt") } footer: {
                    Text("All styles ask the model to keep the original languages, including mixed Khmer and English. Don’t put secrets in your prompt.")
                }
            }
            .navigationTitle("OpenAI cleanup")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
            .onChange(of: valid) { _, ready in if !ready { enabled = false } }
        }
    }
}
