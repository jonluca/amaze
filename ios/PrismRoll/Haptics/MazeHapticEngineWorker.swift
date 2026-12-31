import Foundation
import OSLog

/// Each engine starts once. All mutations and native callbacks run on the worker queue.
final class MazeHapticEngineWorker: @unchecked Sendable {
    private enum Intent: Equatable, Sendable {
        case idle, rolling, completion(requestedAt: TimeInterval)
    }

    private struct Engine {
        let id = UUID()
        let hardware: any MazeHapticHardware
        var ready = false
    }

    private enum Event: Sendable {
        case prepare, request(Intent), stop, suspend
        case started(UUID, Error?), interrupted(UUID)
    }

    private let queue: DispatchQueue
    private let makeHardware: @Sendable () throws -> any MazeHapticHardware
    private let uptime: @Sendable () -> TimeInterval
    private let logger = Logger(subsystem: "com.jonluca.prismroll", category: "Haptics")
    private var engine: Engine?
    private var sessionID: UUID?
    private var intent = Intent.idle
    private var onAvailability: (@Sendable (UUID, MazeHapticAvailability) -> Void)?
    private var onInterruption: (@Sendable (UUID) -> Void)?

    init(queue: DispatchQueue = DispatchQueue(label: "com.jonluca.prismroll.haptics", qos: .userInteractive),
         makeHardware: @escaping @Sendable () throws -> any MazeHapticHardware = { try CoreMazeHapticHardware() },
         uptime: @escaping @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.queue = queue
        self.makeHardware = makeHardware
        self.uptime = uptime
    }

    func setHandlers(availability: @escaping @Sendable (UUID, MazeHapticAvailability) -> Void,
                     interruption: @escaping @Sendable (UUID) -> Void) {
        queue.async {
            self.onAvailability = availability
            self.onInterruption = interruption
        }
    }

    func prepare(sessionID: UUID) { send(.prepare, sessionID) }
    func stop(sessionID: UUID) { send(.stop, sessionID) }
    func suspend(sessionID: UUID) { send(.suspend, sessionID) }
    func shutdown() { queue.async { self.reset(nil) } }

    func setRolling(_ rolling: Bool, sessionID: UUID) {
        send(.request(rolling ? .rolling : .idle), sessionID)
    }

    func playCompletion(sessionID: UUID) {
        send(.request(.completion(requestedAt: uptime())), sessionID)
    }

    private func send(_ event: Event, _ sessionID: UUID) {
        queue.async {
            if case .prepare = event, self.sessionID != sessionID { self.reset(sessionID) }
            guard self.sessionID == sessionID else { return }
            do { try self.handle(event, sessionID) }
            catch { self.fail(error) }
        }
    }

    private func handle(_ event: Event, _ sessionID: UUID) throws {
        switch event {
        case .suspend:
            return reset(nil)
        case .stop:
            intent = .idle
            try engine?.hardware.stopPlayers()
            return
        case .interrupted(let id):
            guard engine?.id == id else { return }
            reset(sessionID)
            onAvailability?(sessionID, .unavailable)
            onInterruption?(sessionID)
            return
        case .prepare:
            guard engine == nil else { return }
        case .started(let id, let error):
            guard let engine, engine.id == id, !engine.ready else { return }
            if let error { throw error }
            try engine.hardware.preparePlayers()
            self.engine?.ready = true
            onAvailability?(sessionID, .ready)
        case .request(let next):
            if intent == .rolling {
                // A failed roll retries on the next interval, never on every frame.
                guard next != .rolling else { return }
                if let engine, engine.ready {
                    do { try engine.hardware.stopRolling() }
                    catch { fail(error) }
                }
            }
            intent = next
            guard next != .idle else { return }
        }
        try playOrStart(sessionID)
    }

    private func playOrStart(_ sessionID: UUID) throws {
        guard let engine else {
            let engine = Engine(hardware: try makeHardware())
            self.engine = engine
            let id = engine.id
            engine.hardware.setInterruptionHandler { [weak self] in self?.send(.interrupted(id), sessionID) }
            onAvailability?(sessionID, .preparing)
            engine.hardware.start { [weak self] in self?.send(.started(id, $0), sessionID) }
            return
        }
        guard engine.ready else { return }
        switch intent {
        case .idle: break
        case .rolling: try engine.hardware.startRolling()
        case .completion(let time):
            intent = .idle
            if uptime() - time < 0.15 { try engine.hardware.playCompletion() }
        }
    }

    private func fail(_ error: Error) {
        logger.error("Haptic playback failed: \(String(describing: error), privacy: .public)")
        reset(sessionID, intent: intent == .rolling ? .rolling : .idle)
        if let sessionID { onAvailability?(sessionID, .unavailable) }
    }

    private func reset(_ sessionID: UUID?, intent: Intent = .idle) {
        self.sessionID = sessionID
        self.intent = intent
        engine?.hardware.shutdown()
        engine = nil
    }
}
