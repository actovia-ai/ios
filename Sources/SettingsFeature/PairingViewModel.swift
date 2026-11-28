import Foundation
import Models
import NetworkingKit
import Observation

/// Pairing this device with the computer: takes what the camera or the
/// clipboard produced, and drives `ServerConnection`.
@MainActor
@Observable
public final class PairingViewModel {
    public private(set) var isPaired: Bool
    public private(set) var computerName: String?
    /// Every paired computer, the current one marked.
    public private(set) var computers: [PairedComputer]
    /// What asking each computer found (`check()`), by fingerprint; absent while not asked yet.
    public private(set) var statuses: [String: ServerConnection.PairingStatus] = [:]
    public private(set) var deviceNames: [String: String] = [:]
    public private(set) var isChecking = false
    private var deviceNameRevision = 0
    /// Computers that had unpaired this device on their side, found by the last `check()` and forgotten here.
    public private(set) var unpairedThere: [String] = []
    public private(set) var isWorking = false
    /// Shown in an alert; nil when there is nothing to report.
    public private(set) var errorMessage: String?
    /// The underlying error, for the alert's second paragraph — the thing to
    /// quote when asking for help. Not localized: it is a code, not copy.
    public private(set) var errorDetail: String?

    private let connection: ServerConnection
    private let deviceName: String
    private let session: URLSession?

    /// `session` is for tests; by default pairing goes through the connection's
    /// own pinned session.
    public init(connection: ServerConnection, deviceName: String, session: URLSession? = nil) {
        self.connection = connection
        self.deviceName = deviceName
        self.session = session
        self.isPaired = connection.isPaired
        self.computerName = connection.serverName
        self.computers = connection.pairedComputers
    }

    /// `text` is whatever was scanned or pasted. Returns whether pairing succeeded.
    @discardableResult
    public func pair(from text: String?) async -> Bool {
        guard let text, let link = PairingLink(string: text) else {
            fail(
                String(
                    localized: "ios:settings.pairing.notAPairingCode", defaultValue: "That is not an Actovia pairing code.",
                    comment: "Error: the scanned or pasted text is not a pairing link from the Actovia desktop app. Actovia is the app's name."),
                detail: nil)
            return false
        }
        isWorking = true
        defer { isWorking = false }
        do {
            try await connection.pair(link, deviceName: deviceName, session: session)
            refresh()
            return true
        } catch let error as HTTPError {
            fail(error.message, detail: "HTTP \(error.statusCode) \(error.code)")
        } catch let error as CredentialError {
            // The credential needs a passcode-protected Keychain item to live in.
            fail(
                String(
                    localized: "ios:settings.pairing.passcodeRequired",
                    defaultValue: "Set a passcode on this device to pair with your computer.",
                    comment: "Error: pairing stores a credential that iOS only allows on a device with a passcode."),
                detail: String(describing: error))
        } catch {
            let nsError = error as NSError
            fail(
                String(
                    localized: "ios:settings.pairing.unreachable",
                    defaultValue: "Could not reach your computer. Make sure both devices are on the same network.",
                    comment: "Error: none of the computer's addresses answered while pairing."),
                detail: "\(nsError.domain) \(nsError.code): \(nsError.localizedDescription)")
        }
        return false
    }

    public func clearError() {
        errorMessage = nil
        errorDetail = nil
    }

    private func fail(_ message: String, detail: String?) {
        errorMessage = message
        errorDetail = detail
    }

    /// Tells the computer, then forgets it here (`ServerConnection.leave`).
    /// Forgotten at once; the returned task tells the computer (see `ServerConnection.leave`).
    @discardableResult
    public func unpair() -> Task<Void, Never>? {
        let telling = connection.leave(session: session)
        refresh()
        return telling
    }

    /// Unpairs one computer — the current one or another (`ServerConnection.forget`).
    @discardableResult
    public func forget(_ fingerprint: String) -> Task<Void, Never>? {
        let telling = connection.forget(fingerprint: fingerprint, session: session)
        refresh()
        return telling
    }

    /// Talks to another paired computer from now on. Returns whether it switched.
    @discardableResult
    public func switchTo(_ fingerprint: String) async -> Bool {
        guard computers.contains(where: { $0.fingerprint == fingerprint && !$0.isActive }) else { return false }
        isWorking = true
        defer { isWorking = false }
        do {
            try connection.switchTo(fingerprint: fingerprint)
        } catch {
            fail(
                String(
                    localized: "ios:settings.pairing.switchFailed",
                    defaultValue: "Could not switch to that computer.",
                    comment: "Error: saving which paired computer is the current one failed."),
                detail: String(describing: error))
            return false
        }
        refresh()
        return true
    }

    func renameDevice(on fingerprint: String, to name: String) async throws {
        let savedName = try await connection.renameDevice(on: fingerprint, to: name)
        deviceNameRevision += 1
        if computers.contains(where: { $0.fingerprint == fingerprint }) {
            deviceNames[fingerprint] = savedName
        }
    }

    /// Asks every paired computer whether this device is still paired with it; those that unpaired it are forgotten
    /// here and named in `unpairedThere`.
    public func check() async {
        guard !isChecking, !computers.isEmpty else { return }
        let names = Dictionary(computers.map { ($0.fingerprint, $0.name) }, uniquingKeysWith: { a, _ in a })
        let revision = deviceNameRevision
        isChecking = true
        defer { isChecking = false }
        let found = await connection.checkPairings()
        guard !Task.isCancelled else { return }
        statuses = found.mapValues(\.status)
        let revoked = found.filter { $0.value.status == .revoked }.compactMap { names[$0.key] }
        if !revoked.isEmpty { unpairedThere = (unpairedThere + revoked).sorted() }
        refresh()
        if revision == deviceNameRevision {
            for computer in computers {
                if let name = found[computer.fingerprint]?.deviceName {
                    deviceNames[computer.fingerprint] = name
                }
            }
        }
    }

    public func clearUnpairedThere() { unpairedThere = [] }

    private func refresh() {
        isPaired = connection.isPaired
        computerName = connection.serverName
        computers = connection.pairedComputers
        let fingerprints = Set(computers.map(\.fingerprint))
        deviceNames = deviceNames.filter { fingerprints.contains($0.key) }
    }
}
