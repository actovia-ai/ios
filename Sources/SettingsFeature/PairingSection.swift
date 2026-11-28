import AVFoundation
import NetworkingKit
import SwiftUI
import UIKit

/// Settings → Computer. A device reaches Actovia only after it has been paired:
/// the computer shows a QR code (Settings → Devices → Pair a device) carrying a
/// one-time code and the fingerprint of the certificate to trust. A device can be
/// paired with several computers (a home Mac mini with the release, a laptop with a
/// development build): each is a row, a tap makes it the current one, a swipe unpairs it.
struct PairingSection: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var viewModel: PairingViewModel
    @State private var renaming: PairedComputer?
    @State private var isScanning = false
    /// A link the scanner found; acted on once its screen has been popped, so
    /// the result alert isn't presented into a transition and lost.
    @State private var scannedLink: String?
    @State private var cameraDenied = false
    /// The computer whose Unpair is being confirmed.
    @State private var confirmUnpair: PairedComputer?
    /// Paired already, and showing the steps to pair one more.
    @State private var addingComputer = false
    private let style: Style
    private let onChange: () -> Void

    /// `settings`: list rows under a "Computer" header (Settings → Connection). `welcome`: the first screen's call to
    /// action — full-width buttons, Scan prominent, on no row background.
    enum Style { case settings, welcome }

    /// `onChange` fires after pairing or unpairing — the server the rest of
    /// Settings talks to has just changed.
    init(connection: ServerConnection, style: Style = .settings, onChange: @escaping () -> Void) {
        _viewModel = State(
            initialValue: PairingViewModel(connection: connection, deviceName: UIDevice.current.name))
        self.style = style
        self.onChange = onChange
    }

    private var asksToPair: Bool { !viewModel.isPaired || addingComputer }

    var body: some View {
        Section {
            ForEach(viewModel.computers) { computer in
                computerRow(computer)
                if style == .settings {
                    deviceNameRow(computer)
                }
            }
            if viewModel.isWorking {
                HStack(spacing: 12) {
                    ProgressView()
                    Text("ios:settings.pairing.inProgress")
                }
            } else if asksToPair {
                switch style {
                case .settings:
                    if QRScannerView.isSupported {
                        Button("ios:settings.pairing.scanCode") { Task { await openScanner() } }
                            .navigationDestination(isPresented: $isScanning) { scannerScreen }
                    }
                    Button("ios:settings.pairing.pasteLink") {
                        pair(from: UIPasteboard.general.string)
                    }
                case .welcome:
                    welcomeButtons
                }
            } else {
                Button("ios:settings.pairing.pairAnother") { addingComputer = true }
            }
        } header: {
            if style == .settings {
                Text("ios:settings.pairing.sectionTitle")
            }
        } footer: {
            // How to pair goes under the buttons, as a footer reads: the buttons come first.
            if asksToPair && !viewModel.isWorking {
                Text("ios:settings.pairing.instructions")
            } else if viewModel.computers.count > 1 {
                Text("ios:settings.pairing.computersFooter")
            }
        }
        .onChange(of: isScanning) { _, showing in
            if !showing { pairWithScannedLink() }
        }
        .task(id: scenePhase) {
            guard style == .settings, scenePhase == .active else { return }
            while !Task.isCancelled {
                await viewModel.check()
                try? await Task.sleep(for: .seconds(5))
            }
        }
        .sheet(item: $renaming) { computer in
            DeviceNameEditor(name: viewModel.deviceNames[computer.fingerprint] ?? "", computer: computer.name) { name in
                try await viewModel.renameDevice(on: computer.fingerprint, to: name)
            }
        }
        .alert(
            "ios:settings.pairing.unpairedThereTitle",
            isPresented: Binding(
                get: { !viewModel.unpairedThere.isEmpty },
                set: { if !$0 { viewModel.clearUnpairedThere() } })
        ) {
            Button("ios:app.alert.ok", role: .cancel) { onChange() }
        } message: {
            Text(
                String(
                    localized: "ios:settings.pairing.unpairedThereMessage",
                    defaultValue:
                        "\(viewModel.unpairedThere.formatted(.list(type: .and))) removed this iPhone from its devices, so it was unpaired here too. To use it again, pair from its Settings → Devices.",
                    comment:
                        "Settings → Computer, after checking each paired computer. %@ is the computer's name (or several, joined)."
                ))
        }
        .alert(
            unpairTitle,
            isPresented: Binding(get: { confirmUnpair != nil }, set: { if !$0 { confirmUnpair = nil } }),
            presenting: confirmUnpair
        ) { computer in
            Button("ios:settings.pairing.unpair", role: .destructive) {
                viewModel.forget(computer.fingerprint)
                onChange()
            }
            Button("common:action.cancel", role: .cancel) {}
        } message: { _ in
            Text("ios:settings.pairing.unpairConfirmMessage")
        }
        .alert("ios:settings.pairing.cameraDeniedTitle", isPresented: $cameraDenied) {
            Button("ios:settings.pairing.openSystemSettings") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }
            Button("common:action.cancel", role: .cancel) {}
        } message: {
            Text("ios:settings.pairing.cameraDeniedMessage")
        }
        .alert(
            "ios:settings.pairing.failedTitle",
            isPresented: Binding(
                get: { viewModel.errorMessage != nil },
                set: { if !$0 { viewModel.clearError() } })
        ) {
            Button("ios:app.alert.ok", role: .cancel) {}
        } message: {
            // The reason, then the technical detail beneath it — what to report.
            Text(verbatim: [viewModel.errorMessage, viewModel.errorDetail].compactMap { $0 }.joined(separator: "\n\n"))
        }
    }

    /// A paired computer: its name and the address tried first, a check on the current one. A tap switches to it,
    /// a swipe unpairs it.
    private func computerRow(_ computer: PairedComputer) -> some View {
        Button {
            Task { if await viewModel.switchTo(computer.fingerprint) { onChange() } }
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: computer.name)
                        .foregroundStyle(.primary)
                    if viewModel.statuses[computer.fingerprint] == .unreachable {
                        Label("ios:settings.pairing.status.unreachable", systemImage: "wifi.exclamationmark")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    } else if let host = computer.host {
                        Text(verbatim: host)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if computer.isActive {
                    Image(systemName: "checkmark")
                        .foregroundStyle(.tint)
                        .accessibilityLabel(Text("ios:settings.pairing.current"))
                }
            }
            .contentShape(Rectangle())
        }
        .disabled(viewModel.isWorking)
        .accessibilityAddTraits(computer.isActive ? .isSelected : [])
        .swipeActions {
            Button("ios:settings.pairing.unpair", role: .destructive) { confirmUnpair = computer }
        }
        .contextMenu {
            Button("ios:settings.pairing.unpair", role: .destructive) { confirmUnpair = computer }
        }
    }

    private func deviceNameRow(_ computer: PairedComputer) -> some View {
        Button {
            renaming = computer
        } label: {
            LabeledContent {
                HStack(spacing: 6) {
                    if let name = viewModel.deviceNames[computer.fingerprint] {
                        Text(verbatim: name).lineLimit(1)
                    }
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .accessibilityHidden(true)
                }
                .foregroundStyle(.secondary)
            } label: {
                Text("ios:settings.pairing.deviceName").foregroundStyle(.primary)
            }
        }
    }

    private var unpairTitle: String {
        guard let name = confirmUnpair?.name else { return "" }
        return String(
            localized: "ios:settings.pairing.unpairNamedTitle", defaultValue: "Unpair from \(name)?",
            comment: "Settings → Computer, confirming Unpair. %@ is the computer's name.")
    }

    /// The system prompt comes up here, before the scanner screen, not over it.
    private var scannerScreen: some View {
        ScannerScreen { link in
            scannedLink = link
            isScanning = false
        }
    }

    /// Scan is the way to pair, full width and prominent; Paste is the fallback beside a computer's copied link —
    /// prominent itself only where there is no camera to scan with (the Simulator).
    private var welcomeButtons: some View {
        VStack(spacing: 10) {
            if QRScannerView.isSupported {
                Button { Task { await openScanner() } } label: {
                    Text("ios:settings.pairing.scanCode").frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                Button { pair(from: UIPasteboard.general.string) } label: {
                    Text("ios:settings.pairing.pasteLink").frame(maxWidth: .infinity)
                }
                .buttonStyle(.glass)
            } else {
                Button { pair(from: UIPasteboard.general.string) } label: {
                    Text("ios:settings.pairing.pasteLink").frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
            }
        }
        .controlSize(.large)
        .frame(maxWidth: .infinity)
        .navigationDestination(isPresented: $isScanning) { scannerScreen }
        .listRowBackground(Color.clear)
        // Native glass buttons draw a little beyond their label. Keep the row inside the Form's readable bounds so
        // the prominent Paste action is not clipped on a narrow welcome screen.
        .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
    }

    private func openScanner() async {
        guard await AVCaptureDevice.requestAccess(for: .video) else {
            cameraDenied = true
            return
        }
        isScanning = true
    }

    private func pairWithScannedLink() {
        guard let link = scannedLink else { return }
        scannedLink = nil
        pair(from: link)
    }

    private func pair(from text: String?) {
        Task {
            if await viewModel.pair(from: text) {
                addingComputer = false
                onChange()
            }
        }
    }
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
        NavigationStack {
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
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("common:action.cancel") { dismiss() }.disabled(isSaving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("common:action.save") { submit() }.disabled(!canSave)
                }
            }
            .task { nameFocused = true }
        }
        .interactiveDismissDisabled(isSaving)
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
