import NetworkingKit
import SwiftUI
import UIKit

/// Settings → Computer: pairing, and the manual address the Simulator uses.
struct ConnectionSettingsPage: View {
    @Environment(\.scenePhase) private var scenePhase
    @Bindable var viewModel: SettingsViewModel
    @Binding var pairingRevision: Int
    @State private var pairing: PairingViewModel?
    @State private var editing: DeviceNameTarget?

    init(viewModel: SettingsViewModel, connection: ServerConnection?, pairingRevision: Binding<Int>) {
        self.viewModel = viewModel
        _pairingRevision = pairingRevision
        _pairing = State(initialValue: connection.map {
            PairingViewModel(connection: $0, deviceName: UIDevice.current.name)
        })
    }

    /// Reads `pairingRevision` so that pairing or unpairing re-evaluates it. The Simulator's only: a device reaches
    /// the computer by pairing — the QR code carries its addresses and port — and a typed address could only fail.
    private var showsManualAddress: Bool {
        #if targetEnvironment(simulator)
            pairing?.isPaired != true
        #else
            false
        #endif
    }

    var body: some View {
        Form {
            if let pairing {
                PairingSection(viewModel: pairing, onEdit: { computer in
                    editing = DeviceNameTarget(
                        fingerprint: computer.fingerprint,
                        computerName: computer.name,
                        deviceName: pairing.deviceNames[computer.fingerprint] ?? ""
                    )
                }) {
                    // A different server from here on: reload what it holds.
                    pairingRevision += 1
                    Task { await viewModel.loadSettings() }
                }
            }

            // The manual address reaches the computer's plain loopback
            // listener — the Simulator's way in. A paired device ignores it.
            if showsManualAddress {
                Section("ios:settings.connection.sectionTitle") {
                    TextField(
                        text: $viewModel.serverURLText,
                        prompt: Text(verbatim: "http://localhost:60223")
                    ) {
                        Text("ios:settings.connection.serverAddress")
                    }
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .onSubmit {
                        // A new address means a different server: reload its provider settings.
                        if viewModel.saveServerURL() {
                            Task { await viewModel.loadSettings() }
                        }
                    }
                }
            }

            SettingsErrorSection(message: viewModel.errorMessage)
        }
        .listSectionSpacing(12)
        .task(id: scenePhase) {
            guard let pairing, scenePhase == .active else { return }
            while !Task.isCancelled {
                await pairing.check()
                try? await Task.sleep(for: .seconds(5))
            }
        }
        .navigationDestination(item: $editing) { target in
            if let pairing {
                DeviceNameEditor(name: target.deviceName, computer: target.computerName) { name in
                    try await pairing.renameDevice(on: target.fingerprint, to: name)
                }
            }
        }
    }
}

struct SettingsErrorSection: View {
    let message: String?

    var body: some View {
        if let message {
            Section {
                Text(message).foregroundStyle(.red)
            }
        }
    }
}

private struct DeviceNameTarget: Hashable {
    let fingerprint: String
    let computerName: String
    let deviceName: String
}

private struct DeviceNameEditor: View {
    @Environment(\.dismiss) private var dismiss
    @FocusState private var nameFocused: Bool
    @State private var draft: String
    @State private var isSaving = false
    @State private var saveFailed = false
    let name: String
    let computer: String
    let save: (String) async throws -> Void

    init(name: String, computer: String, save: @escaping (String) async throws -> Void) {
        self.name = name
        self.computer = computer
        self.save = save
        _draft = State(initialValue: name)
    }

    private var trimmedName: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canSave: Bool {
        !isSaving && !trimmedName.isEmpty && trimmedName != name && trimmedName.utf16.count <= 64
    }

    var body: some View {
        Form {
            Section {
                TextField("ios:settings.pairing.deviceName", text: $draft)
                    .focused($nameFocused)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .onSubmit { submit() }
                    .disabled(isSaving)
            } header: {
                Text(verbatim: computer)
            }
            if saveFailed {
                Section {
                    Text("ios:settings.pairing.renameDeviceFailed").foregroundStyle(.red)
                }
            }
        }
        .navigationTitle(Text("ios:settings.pairing.renameDevice"))
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(isSaving)
        .interactiveDismissDisabled(isSaving)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("common:action.save") { submit() }.disabled(!canSave)
            }
        }
        .task { nameFocused = true }
    }

    private func submit() {
        guard canSave else { return }
        let submitted = trimmedName
        isSaving = true
        saveFailed = false
        Task {
            defer { isSaving = false }
            do {
                try await save(submitted)
                dismiss()
            } catch {
                saveFailed = true
            }
        }
    }
}
