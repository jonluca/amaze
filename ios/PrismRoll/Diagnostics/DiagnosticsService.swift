import Combine
import Foundation

@MainActor
final class DiagnosticsService: ObservableObject, DiagnosticsRecording {
    static let shared = DiagnosticsService()
    static let consentDefaultsKey = SharingPreference.crashReports.rawValue
    static let maximumReportsPerSession = 8

    @Published private(set) var isEnabled: Bool
    @Published private(set) var isAvailable: Bool

    private let defaults: UserDefaults
    private let transport: any DiagnosticsTransport
    private let runtime: DiagnosticsRuntime
    private var isConfigured = false
    private var isCollecting = false
    private var hasAuthorizedPendingReports = false
    private var reportedFailures: Set<DiagnosticFailure> = []

    convenience init() {
        self.init(defaults: .standard, transport: GlitchTipDiagnosticsTransport(), runtime: .current)
    }

    init(defaults: UserDefaults, transport: any DiagnosticsTransport, runtime: DiagnosticsRuntime) {
        self.defaults = defaults
        self.transport = transport
        self.runtime = runtime
        isEnabled = SharingPreference.crashReports.isEnabled(in: defaults)
        isAvailable = transport.isAvailable
    }

    /// Crash sharing covers saved and future reports independently of usage analytics.
    func configure() {
        guard isEnabled, configureTransport() else { return }
        if !hasAuthorizedPendingReports {
            transport.sendPendingReports()
            hasAuthorizedPendingReports = true
        }
        isCollecting = true
    }

    func setEnabled(_ enabled: Bool) {
        defaults.set(enabled, forKey: Self.consentDefaultsKey)
        isEnabled = enabled
        if enabled {
            configure()
        } else {
            // The collector cannot retract a pending-report action already granted
            // this launch. Stop new custom errors and future authorizations only.
            isCollecting = false
        }
    }

    func record(error: Error, operation: DiagnosticOperation) {
        guard isEnabled, isCollecting else { return }
        let failure = DiagnosticFailure(error: error, operation: operation)
        guard reportedFailures.count < Self.maximumReportsPerSession,
              reportedFailures.insert(failure).inserted else { return }
        transport.record(failure)
    }

    /// A deliberate manual smoke test. Release builds contain no crash trigger;
    /// Debug also requires sharing enabled, --diagnostics-debug, and no XCTest runtime.
    func runDebugSmokeCrashIfRequested() async {
        #if DEBUG
        guard isEnabled, isCollecting, runtime.allowsCollection,
              ProcessInfo.processInfo.arguments.contains("--diagnostics-smoke-crash") else { return }
        await transport.waitUntilReadyForSmokeTest()
        guard !Task.isCancelled, isEnabled, isCollecting else { return }
        fatalError("Prism Roll diagnostics smoke test")
        #endif
    }

    private func configureTransport() -> Bool {
        guard runtime.allowsCollection, isAvailable else { return false }
        if !isConfigured {
            guard transport.configure() else {
                isAvailable = false
                return false
            }
            isConfigured = true
        }
        return true
    }
}
