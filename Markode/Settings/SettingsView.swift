import AppKit
import MarkodeCore
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model

    @State private var hasScreenRecording = ScreenRecordingPermission.isGranted
    @State private var confirmDeleteDelivered = false

    var body: some View {
        @Bindable var preferences = model.preferences

        Form {
            Section {
                HStack {
                    Toggle("Global shortcut", isOn: $preferences.hotkeyEnabled)
                    Spacer()
                    ShortcutRecorder(shortcut: $preferences.hotkey)
                        .disabled(!preferences.hotkeyEnabled)
                }

                if model.hotkeyRegistrationFailed {
                    Label("This shortcut is taken. Pick another one.", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }

                Toggle("Floating button", isOn: $preferences.floatingButtonEnabled)
            } header: {
                Text("Entry")
            } footer: {
                Text("The menu bar icon is always available.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                LabeledContent("Screen Recording") {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(hasScreenRecording ? Color.green : Color.orange)
                            .frame(width: 8, height: 8)
                        Group {
                            if hasScreenRecording {
                                Text("Granted")
                            } else {
                                Text("Not Granted")
                            }
                        }
                        .foregroundStyle(hasScreenRecording ? Color.primary : Color.secondary)
                    }
                }

                HStack(spacing: 8) {
                    Button("Request Access") {
                        hasScreenRecording = ScreenRecordingPermission.request()
                    }
                    Button("Open System Settings") {
                        ScreenRecordingPermission.openSystemSettings()
                    }
                }
            } header: {
                Text("Permissions")
            } footer: {
                Text("If capture still fails after granting access, quit and reopen Markode.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                Picker("Tivano", selection: $preferences.tivanoTarget) {
                    ForEach(TivanoTarget.allCases, id: \.self) { target in
                        Text(target.displayName).tag(target)
                    }
                }

                Toggle("Bring Tivano to the front after sending", isOn: $preferences.activateTivanoAfterSend)

                Picker("Draft language", selection: $preferences.promptLanguage) {
                    ForEach(PromptLanguageSetting.allCases, id: \.self) { setting in
                        Text(setting.displayName).tag(setting)
                    }
                }

                LabeledContent("Status") {
                    HStack(spacing: 8) {
                        Circle()
                            .fill(tivanoDotColor)
                            .frame(width: 8, height: 8)

                        tivanoStatusText
                            .foregroundStyle(.secondary)

                        Button {
                            Task {
                                await model.refreshTivano()
                            }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                        .buttonStyle(.borderless)
                        .help(String(localized: "Refresh Tivano status"))
                    }
                }
            } header: {
                Text("Delivery")
            }

            Section {
                LabeledContent("Data folder") {
                    HStack(spacing: 8) {
                        Text(model.store.root.path)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)

                        Button("Show in Finder") {
                            NSWorkspace.shared.activateFileViewerSelecting([model.store.root])
                        }
                    }
                }

                HStack {
                    Button("Delete Delivered Items…", role: .destructive) {
                        confirmDeleteDelivered = true
                    }
                    .disabled(model.deliveredCount == 0)

                    Spacer()

                    Text("\(model.deliveredCount) delivered")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("Storage")
            }
        }
        .formStyle(.grouped)
        .frame(width: 520, height: 540)
        .onAppear {
            hasScreenRecording = ScreenRecordingPermission.isGranted
        }
        .task {
            hasScreenRecording = ScreenRecordingPermission.isGranted
            await model.refreshTivano()
            for await _ in NotificationCenter.default.notifications(named: NSApplication.didBecomeActiveNotification) {
                hasScreenRecording = ScreenRecordingPermission.isGranted
            }
        }
        .onChange(of: model.preferences.hotkeyEnabled) { _, _ in
            model.applyEntryPreferences()
        }
        .onChange(of: model.preferences.hotkey) { _, _ in
            model.applyEntryPreferences()
        }
        .onChange(of: model.preferences.floatingButtonEnabled) { _, _ in
            model.applyEntryPreferences()
        }
        .onChange(of: model.preferences.tivanoTarget) { _, _ in
            Task {
                await model.refreshTivano()
            }
        }
        .confirmationDialog(
            "Delete all delivered items?",
            isPresented: $confirmDeleteDelivered,
            titleVisibility: .visible
        ) {
            Button("Delete Delivered Items", role: .destructive) {
                Task {
                    await model.deleteDelivered()
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes delivered items and their saved screenshots from Markode.")
        }
    }

    private var tivanoDotColor: Color {
        switch model.tivano {
        case .unknown:
            .gray
        case .notRunning, .unsupported:
            .orange
        case .ready:
            .green
        }
    }

    @ViewBuilder
    private var tivanoStatusText: some View {
        switch model.tivano {
        case .unknown:
            Text("Checking Tivano…")
        case .notRunning:
            Text("Not running")
        case .unsupported(let edition):
            Text("\(edition.displayName) (no draft support)")
        case .ready(let edition):
            Text("Connected to \(edition.displayName)")
        }
    }
}
