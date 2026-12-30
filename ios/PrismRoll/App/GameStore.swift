import SwiftUI
import AudioToolbox
import Combine

@MainActor
final class GameStore: ObservableObject {
    @Published private(set) var progress: ProgressData
    /// Game Center only observes progress after it has been saved successfully.
    @Published private(set) var gameCenterProgress = GameCenterProgressSnapshot.empty
    private var gameCenterSavedProgress = ProgressData()
    @Published private(set) var run: MazeRun
    @Published private(set) var mode: GameMode
    @Published private(set) var runID = UUID()
    @Published private(set) var inputID = UUID()
    /// Direct delivery preserves every accepted turn between SwiftUI display updates.
    let moveEvents = PassthroughSubject<GameMoveEvent, Never>()
    /// Snapshot the completed board before any next-run state reaches SwiftUI.
    let levelTransitionEvents = PassthroughSubject<UUID, Never>()
    // Retain fractional time for saves without redrawing the entire game on
    // every timer sample. Only the displayed second and start state affect UI.
    private(set) var clock: TimedRunState? {
        willSet {
            if clock?.hasStarted != newValue?.hasStarted || clock?.displaySeconds != newValue?.displaySeconds {
                objectWillChange.send()
            }
        }
    }
    @Published private(set) var timeRushSession: TimeRushSession?
    @Published private(set) var dailyChallenge: DailyChallenge
    @Published private(set) var isDaily = false
    @Published private(set) var duelID: String?
    @Published var theme: BoardTheme { didSet { if theme != oldValue { save() } } }
    @Published var hint: MoveDirection?
    @Published private(set) var isPreparingOptimalHint = false
    @Published private(set) var isHintPending = false
    @Published private(set) var blockedDirection: MoveDirection?
    @Published var notice: String?
    @Published private(set) var earnedPoints = 0
    @Published private(set) var isRewardPending = false
    let analytics: any AnalyticsRecording
    var analyticsBoardHasMoved = false
    private var pendingHintAnalyticsSource = "free"
    private let defaults: UserDefaults
    private let progressPersistence: ProgressPersistence
    private let dateProvider: () -> Date
    private let uptimeProvider: () -> TimeInterval
    private var savedRuns: [String: MazeRun]
    private var savedClocks: [String: TimedRunState]
    private var savedDailyRun: MazeRun?
    private var lastTick: TimeInterval?
    private var appActive = true
    private var playVisible = true
    private var modalOpen = false
    private var presentationReady = true
    private var tracksPresentationReadiness = false
    private var rewardedRequestIDs: Set<UUID> = []
    private var coinRewardRequestID: UUID?
    private var verificationID: UUID?
    private var completionTasks: [UUID: Task<MazeOptimality.Result, Never>] = [:]
    private var pendingCompletions: [PendingCompletion] = []
    private var completedOptimality: MazeOptimality.Result?
    private let completionVerifier: @Sendable (MazeRun) async -> MazeOptimality.Result
    private let optimalHintSolver: @Sendable (MazeLevel, GridCell, Set<GridCell>) async -> MazeNativeOptimizer.Result?
    private var optimalHintTask: Task<Void, Never>?
    private var optimalHintRequestID = UUID()
    private let feedback = UIImpactFeedbackGenerator(style: .soft)

    init(defaults: UserDefaults = .standard, progressFileURL: URL? = nil, now: @escaping () -> Date = Date.init,
         uptime: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         completionVerifier: @escaping @Sendable (MazeRun) async -> MazeOptimality.Result = { run in
             guard let minimum = await MazeMinimumMoveCache.shared.minimumMoves(for: run.level) else {
                 return .undetermined
             }
             return run.moves == minimum ? .optimal : .notOptimal
         },
         optimalHintSolver: @escaping @Sendable (MazeLevel, GridCell, Set<GridCell>) async -> MazeNativeOptimizer.Result? = { level, position, painted in
             await MazeMinimumMoveCache.shared.solution(for: level, position: position, painted: painted)
         }, analytics: (any AnalyticsRecording)? = nil) {
        self.defaults = defaults
        self.analytics = analytics ?? AnalyticsService.shared
        self.optimalHintSolver = optimalHintSolver
        progressPersistence = ProgressPersistence(url: progressFileURL ?? ProgressPersistence.defaultURL(for: defaults))
        dateProvider = now
        uptimeProvider = uptime
        self.completionVerifier = completionVerifier
#if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        let isUITesting = arguments.contains("--uitesting")
        if isUITesting {
            for key in ["prism.snapshot.v2", "prism.progress", "prism.runs", "prism.mode"] { defaults.removeObject(forKey: key) }
            progressPersistence.resetForUITesting()
        }
#endif
        let decoder = JSONDecoder()
        let snapshotData = defaults.data(forKey: "prism.snapshot.v2")
        let snapshot = snapshotData.flatMap { try? decoder.decode(GameSnapshot.self, from: $0) }
        pendingCompletions = snapshot?.pendingCompletions ?? []
        let persistedProgress = try? progressPersistence.load()
        let savedProgress = persistedProgress ?? snapshot?.progress ?? defaults.data(forKey: "prism.progress").flatMap {
            try? decoder.decode(ProgressData.self, from: $0)
        }
        var loadedProgress = savedProgress ?? ProgressData()
#if DEBUG
        // Exercise expensive collection purchases without thousands of UI swipes.
        // A wallet fixture is accepted only alongside the destructive test reset.
        func fixture(_ flag: String, in range: ClosedRange<Int>) -> Int? {
            guard isUITesting, let index = arguments.firstIndex(of: flag),
                  arguments.indices.contains(index + 1), let value = Int(arguments[index + 1]),
                  range.contains(value) else { return nil }
            return value
        }
        if let coins = fixture("--ui-test-coins", in: 0...150_000) { loadedProgress.points = coins }
        if let level = fixture("--ui-test-level", in: 1...1_000) { loadedProgress.endlessLevel = level }
#endif
        var loadedRuns = snapshot?.runs ?? defaults.data(forKey: "prism.runs").flatMap {
            try? decoder.decode([String: MazeRun].self, from: $0)
        } ?? [:]
        var loadedClocks = snapshot?.clocks ?? [:]
        var loadedSession = snapshot?.timeRushSession
        // Persist a successful legacy migration even if the player changes no preferences.
        var needsSave = snapshotData == nil && (savedProgress != nil || !loadedRuns.isEmpty)
        // Older releases saved their generated geometry. Bring only differing
        // grids onto the shared catalog; matching runs retain their exact state.
        for soloMode in [GameMode.endless, .challenge] {
            guard let saved = loadedRuns[soloMode.rawValue] else { continue }
            let canonical = MazeLevel.generate(number: saved.level.number, mode: soloMode)
            if saved.level.mode != soloMode || !saved.level.hasSameGrid(as: canonical) {
                var refreshed = MazeRun(level: canonical)
                refreshed.grantExtraMoves(count: saved.extraMovesGranted)
                loadedRuns[soloMode.rawValue] = refreshed
                loadedClocks.removeValue(forKey: soloMode.rawValue)
                needsSave = true
            }
        }
        if let session = loadedSession, session.isValid {
            let canonical = TimeRushCourse.generate(number: session.course.number)
            if !zip(session.course.levels, canonical.levels).allSatisfy({ $0.hasSameGrid(as: $1) }) {
                loadedSession = TimeRushSession(course: canonical)
                loadedRuns[GameMode.timed.rawValue] = MazeRun(level: canonical.levels[0])
                let extensions = max(0, loadedClocks[GameMode.timed.rawValue]?.rewardedExtensions ?? 0)
                loadedClocks[GameMode.timed.rawValue] = TimedRunState(
                    remainingSeconds: canonical.timeLimit + Double(extensions) * 30,
                    rewardedExtensions: extensions
                )
                needsSave = true
            }
        }
        let loadedMode = snapshot?.mode ?? GameMode(rawValue: defaults.string(forKey: "prism.mode") ?? "endless") ?? .endless
        let daily = DailyChallenge.generate(for: now())
        let resumeDaily = snapshot?.dailyActive == true && snapshot?.dailyID == daily.id
        progress = loadedProgress
        gameCenterProgress = GameCenterProgressSnapshot(progress: loadedProgress)
        gameCenterSavedProgress = loadedProgress
        savedRuns = loadedRuns
        savedClocks = loadedClocks
        timeRushSession = loadedSession
        savedDailyRun = snapshot?.dailyID == daily.id ? snapshot?.dailyRun : nil
        dailyChallenge = daily
        mode = loadedMode
        isDaily = resumeDaily
        theme = BoardTheme(rawValue: snapshot?.themeID ?? "aurora") ?? .aurora
        let frontier = loadedProgress.unlockedLevel(in: loadedMode)
        let loadedRun = resumeDaily ? (snapshot?.dailyRun ?? MazeRun(level: daily.level)) :
            (loadedRuns[loadedMode.rawValue] ?? MazeRun(level: .generate(number: frontier, mode: loadedMode)))
        run = loadedRun
        clock = resumeDaily ? nil : loadedClocks[loadedMode.rawValue] ?? loadedRun.level.timeLimit.map { TimedRunState(remainingSeconds: $0) }
        lastTick = uptime()
        if !resumeDaily && loadedMode == .timed {
            restoreSoloRun()
            if timeRushSession != loadedSession { needsSave = true }
        }
        let pendingCount = pendingCompletions.count
        resumeCompletionVerifications()
        startCompletionVerification()
        if needsSave || run.isComplete || pendingCount != pendingCompletions.count { save() }
        startOptimalHintPreparation()
    }

    deinit {
        optimalHintTask?.cancel()
        for task in completionTasks.values { task.cancel() }
    }

    var skin: BallSkin { BallSkin.catalog.first { $0.id == progress.selectedSkinID } ?? BallSkin.catalog[0] }
    var fraction: Double { Double(run.painted.count) / Double(max(run.level.openCells.count, 1)) }
    var isDuel: Bool { duelID != nil }
    var isClassic: Bool { mode == .endless && !isDaily && !isDuel }
    var canUndo: Bool { isClassic && acceptsGameplayInput && run.canUndo }
    var isTimeRush: Bool { mode == .timed && !isDaily && !isDuel }
    var timeRushMazeNumber: Int { (timeRushSession?.stageIndex ?? 0) + 1 }
    var timeRushMazeCount: Int { timeRushSession?.course.mazeCount ?? TimeRushCourse.stageCount }
    var timeRushMazesCompleted: Int { timeRushMazeNumber - 1 + (run.isComplete ? 1 : 0) }
    var isAwaitingTimeRushMaze: Bool { isTimeRush && run.isComplete && timeRushMazeNumber < timeRushMazeCount }
    var timeExpired: Bool { clock.map { $0.hasStarted && $0.remainingSeconds <= 0 } ?? false }
    var isFailed: Bool { !run.isComplete && (run.isFailed || timeExpired) }
    var hasEnded: Bool { (run.isComplete && !isAwaitingTimeRushMaze) || isFailed }
    var offersIntroductoryHints: Bool {
        isClassic && (1...5).contains(run.level.number)
            && !hasEnded && !progress.hasCompleted(run.level)
    }
    var showsTutorial: Bool { offersIntroductoryHints && run.level.number == 1 && !progress.tutorialDismissed }
    var bonusClaimed: Bool { progress.hasClaimedAdBonus(level: run.level) }
    var canClaimAdBonus: Bool { !isDaily && !isDuel && run.isComplete && hasEnded && progress.hasCompleted(run.level) && !bonusClaimed }
    var currentUnlockedLevel: Int { progress.unlockedLevel(in: mode) }
    var timerText: String {
        let seconds = clock?.displaySeconds ?? 0
        return String(format: "%02lld:%02lld", seconds / 60, seconds % 60)
    }
    var currentStreak: Int { progress.dailyCurrentStreak(at: dateProvider()) }
    var dailyReward: Int { progress.dailyRewardAmount(at: dateProvider()) }
    var dailyChallengeShareMoves: Int? {
        let candidate = isDaily ? run : savedDailyRun
        guard let candidate, candidate.level == dailyChallenge.level, candidate.isComplete else { return nil }
        return candidate.moves
    }
    private var gameplayActive: Bool {
        appActive && playVisible && presentationReady && !modalOpen && !isRewardPending && !run.isComplete && !isFailed
    }
    var clockRunning: Bool { clock?.hasStarted == true && gameplayActive }
    var acceptsGameplayInput: Bool { gameplayActive && notice == nil }

    func tick() {
        if appActive { refreshDaily() }
        let now = uptimeProvider()
        defer { lastTick = now }
        guard let previous = lastTick, clockRunning, var current = clock else { return }
        let previousDisplay = current.displaySeconds
        current.consume(now - previous)
        guard current != clock else { return }
        clock = current
        if isFailed { recordGameplayEvent("level_failed", parameters: ["reason": "time_expired"]) }
        if previousDisplay != current.displaySeconds { save() }
    }

    func setActivity(active: Bool? = nil, visible: Bool? = nil, modal: Bool? = nil) {
        tick()
        let active = active ?? appActive
        let visible = visible ?? playVisible
        let modal = modal ?? modalOpen
        guard active != appActive || visible != playVisible || modal != modalOpen else { return }
        appActive = active
        playVisible = visible
        modalOpen = modal
        inputID = UUID()
        lastTick = uptimeProvider()
        save()
    }

    /// The UI opts into readiness tracking; headless consumers have no scene to wait for.
    func setPresentationReady(_ ready: Bool, for runID: UUID) {
        guard runID == self.runID else { return }
        tick()
        guard runID == self.runID else { return }
        tracksPresentationReadiness = true
        guard presentationReady != ready else { return }
        presentationReady = ready
        inputID = UUID()
        lastTick = uptimeProvider()
        save()
    }

    func refreshDaily() {
        let date = dateProvider()
        let calendar = Calendar.current
        guard calendar.startOfDay(for: date) != dailyChallenge.date,
              DailyCalendar.dayID(for: date, calendar: calendar) != dailyChallenge.id else { return }
        let wasDaily = isDaily
        if wasDaily { endSpecialSession() }
        dailyChallenge = DailyChallenge.generate(for: date)
        savedDailyRun = nil
        if wasDaily { notice = "A new day has started. Today's fresh daily maze is ready in Challenges." }
        save()
    }

    func move(_ direction: MoveDirection) {
        move(direction, for: inputID)
    }

    func move(_ direction: MoveDirection, for inputID: UUID) {
        guard inputID == self.inputID else { return }
        let originalRun = runID
        tick()
        guard inputID == self.inputID, originalRun == runID, acceptsGameplayInput else { return }
        let start = run.position
        let previousMoves = run.moves
        let path = run.move(direction, recomputeFallbackHint: false, recordUndo: isClassic)
        guard !path.isEmpty else {
            blockedDirection = direction
            hint = nil
            if progress.hapticsEnabled { feedback.impactOccurred(intensity: 0.25) }
            return
        }
        recordBoardInteraction(previousMoves: previousMoves)
        blockedDirection = nil
        moveEvents.send(GameMoveEvent(runID: runID, start: start, path: path, run: run))
        clock?.hasStarted = true
        lastTick = uptimeProvider()
        hint = nil
        refreshOptimalHintPreparation()
        let pickupAward = !isDaily && !isDuel ? progress.awardCollectedCoins(for: run) : 0
        if progress.soundEnabled { AudioServicesPlaySystemSound(1104) }
        if run.isComplete {
            if !isAwaitingTimeRushMaze {
                earnedPoints = isDuel ? 0 : isDaily ? progress.completeDailyChallenge(dailyChallenge, at: dateProvider()) : progress.completeLevel(run.level)
            }
            startCompletionVerification()
            if isTimeRush { recordGameplayEvent("time_rush_maze_completed") }
            if !isAwaitingTimeRushMaze { recordGameplayEvent("level_end", parameters: ["success": 1]) }
        } else if isFailed {
            recordGameplayEvent("level_failed", parameters: ["reason": "move_limit"])
        }
        if save() {
            recordCurrencyEarned(pickupAward, source: "maze_pickup", parameters: gameplayAnalyticsParameters)
            if run.isComplete, !isAwaitingTimeRushMaze {
                recordCurrencyEarned(earnedPoints, source: isDaily ? "daily_maze" : "level_completion",
                                     parameters: gameplayAnalyticsParameters)
            }
        }
    }

    func undoMove() {
        guard canUndo, run.undo() else { return }
        // Give the restored board a fresh identity so queued rolls, touches
        // and solver results from the discarded position cannot reach it.
        clearTransientState(continuingRun: true)
    }

    func switchMode(_ next: GameMode) {
        guard next != mode || isDaily || isDuel else { return }
        tick(); cacheCurrentRun()
        isDaily = false; duelID = nil; mode = next
        restoreSoloRun()
        clearTransientState()
        recordGameplayEvent("mode_selected")
    }

    func replay() {
        recordGameplayEvent("level_restarted")
        if isTimeRush, let previous = timeRushSession {
            let session = TimeRushSession(course: previous.course.retimed())
            timeRushSession = session
            run = MazeRun(level: session.currentLevel)
            clock = freshClock(limit: session.course.timeLimit)
        } else {
            run.reset()
            clock = freshClock(limit: run.level.timeLimit)
        }
        clearTransientState()
    }

    func nextLevel() {
        if isDaily || isDuel { endSpecialSession(); return }
        let following = run.level.number == Int.max ? Int.max : run.level.number + 1
        let number = max(following, currentUnlockedLevel)
        if isTimeRush { startTimeRush(number: number) }
        else {
            run = MazeRun(level: .generate(number: number, mode: mode))
            clock = freshClock(limit: run.level.timeLimit)
        }
        clearTransientState()
    }

    /// A rendered completion or ad callback can advance only its own finished run.
    @discardableResult
    func advanceCompletedLevel(for completedRunID: UUID) -> Bool {
        guard completedRunID == runID, run.isComplete, hasEnded, !isDuel else { return false }
        levelTransitionEvents.send(completedRunID)
        nextLevel()
        return true
    }

    func openLevel(_ number: Int) {
        guard number >= 1, number <= currentUnlockedLevel else { return }
        tick(); cacheCurrentRun()
        isDaily = false; duelID = nil
        if isTimeRush {
            if let session = timeRushSession, session.isValid, session.course.number == number,
               let saved = savedRuns[mode.rawValue], saved.level == session.currentLevel,
               !saved.isComplete || session.stageIndex < session.course.mazeCount - 1 {
                restoreSoloRun()
            } else {
                startTimeRush(number: number)
            }
        } else if let saved = savedRuns[mode.rawValue], saved.level.number == number, !saved.isComplete {
            run = saved
            clock = savedClocks[mode.rawValue] ?? saved.level.timeLimit.map { TimedRunState(remainingSeconds: $0) }
        } else {
            run = MazeRun(level: .generate(number: number, mode: mode))
            clock = run.level.timeLimit.map { TimedRunState(remainingSeconds: $0) }
        }
        clearTransientState()
    }

    func openDaily(replayCompleted: Bool = false) {
        tick(); cacheCurrentRun()
        isDaily = true; duelID = nil
        run = savedDailyRun ?? MazeRun(level: dailyChallenge.level)
        if replayCompleted && run.isComplete { run.reset() }
        clock = nil
        clearTransientState()
        recordGameplayEvent("daily_opened", parameters: ["resumed": run.moves > 0 ? 1 : 0])
    }

    func openDuel(seed: Int, id: String) {
        tick(); cacheCurrentRun()
        isDaily = false; duelID = id
        run = MazeRun(level: .generate(number: seed, mode: .endless))
        clock = nil
        clearTransientState()
    }

    func endSpecialSession() {
        cacheCurrentRun()
        isDaily = false; duelID = nil
        restoreSoloRun()
        clearTransientState()
    }

    func showHint(source: String = "free") {
        guard !hasEnded, !run.isComplete, !isDuel else { return }
        blockedDirection = nil
        if hasOptimalHint {
            if hint != run.hintDirection { recordGameplayEvent("hint_used", parameters: ["source": source]) }
            hint = run.hintDirection
        } else {
            isHintPending = true
            pendingHintAnalyticsSource = source
            startOptimalHintPreparation()
        }
    }

    var hasOptimalHint: Bool {
        !hasEnded && !isDuel && run.hintIsOptimal && run.hintDirection != nil
    }

    /// Await the current board's proof without blocking animation or input.
    @discardableResult
    func prepareOptimalHint() async -> Bool {
        startOptimalHintPreparation()
        let requestID = optimalHintRequestID
        await optimalHintTask?.value
        return requestID == optimalHintRequestID && hasOptimalHint
    }

    private func refreshOptimalHintPreparation() {
        optimalHintTask?.cancel()
        optimalHintTask = nil
        optimalHintRequestID = UUID()
        isPreparingOptimalHint = false
        isHintPending = false
        startOptimalHintPreparation()
    }

    private func startOptimalHintPreparation() {
        guard optimalHintTask == nil, !hasEnded, !run.isComplete, !isDuel, !hasOptimalHint else { return }
        let requestID = optimalHintRequestID
        let solvingRunID = runID
        let snapshot = run
        let solver = optimalHintSolver
        isPreparingOptimalHint = true
        optimalHintTask = Task { [weak self] in
            let result = await solver(snapshot.level, snapshot.position, snapshot.painted)
            guard !Task.isCancelled, let self,
                  self.optimalHintRequestID == requestID, self.runID == solvingRunID,
                  self.run.position == snapshot.position, self.run.painted == snapshot.painted else { return }
            self.optimalHintTask = nil
            self.isPreparingOptimalHint = false
            if case let .optimal(moves, route) = result, moves == route.count {
                _ = self.run.installOptimalRoute(route)
            }
            if self.isHintPending, self.hasOptimalHint {
                self.hint = self.run.hintDirection
                self.recordGameplayEvent("hint_used", parameters: ["source": self.pendingHintAnalyticsSource])
            }
            self.isHintPending = false
        }
    }

    func rewardRequest(_ kind: GameplayReward) -> GameplayRewardRequest? {
        let originalRun = runID
        tick()
        guard originalRun == runID, !isDuel else { return nil }
        switch kind {
        case .hint: guard hasOptimalHint else { return nil }
        case .extraTime: guard clock != nil, !run.isComplete else { return nil }
        case .extraMoves: guard run.remainingMoves != nil, !run.isComplete else { return nil }
        case .skip: guard !isDaily, !run.isComplete else { return nil }
        }
        return GameplayRewardRequest(id: UUID(), runID: runID, kind: kind, position: run.position, moves: run.moves)
    }

    func beginReward() { tick(); isRewardPending = true; inputID = UUID(); save() }
    func finishReward() { isRewardPending = false; coinRewardRequestID = nil; inputID = UUID(); lastTick = uptimeProvider() }

    static let videoCoinReward = 50

    func beginCoinReward() -> UUID? {
        guard !isRewardPending, !isDuel else { return nil }
        let id = UUID()
        beginReward()
        coinRewardRequestID = id
        return id
    }

    /// Each reward request can credit the wallet once.
    @discardableResult
    func claimCoinReward(_ id: UUID, source: String = "rewarded_video") -> Int {
        guard isRewardPending, coinRewardRequestID == id else { return 0 }
        coinRewardRequestID = nil
        let (balance, overflow) = progress.points.addingReportingOverflow(Self.videoCoinReward)
        guard !overflow else { return 0 }
        let previous = progress
        progress.points = balance
        guard save() else { progress = previous; return 0 }
        recordCurrencyEarned(Self.videoCoinReward, source: source)
        return Self.videoCoinReward
    }

    /// Finish a verified consumable only after its balance and receipt ID have
    /// reached the same atomic file. Replayed StoreKit deliveries are harmless.
    func deliverCoinPurchase(_ purchase: CoinPurchase) throws -> CoinDeliveryResult {
        guard progressPersistence.supportsDurablePurchases else { throw CoinDeliveryError.storageUnavailable }
        guard let amount = purchase.coins else { throw CoinDeliveryError.invalidPurchase }
        if progress.receivedCoinTransactionIDs.contains(purchase.transactionID) {
            try progressPersistence.persist(progress)
            return .alreadyDelivered
        }
        let (balance, balanceOverflow) = progress.points.addingReportingOverflow(amount)
        guard !balanceOverflow else { throw CoinDeliveryError.balanceLimit }
        var credited = progress
        credited.points = balance
        credited.receivedCoinTransactionIDs.insert(purchase.transactionID)
        try progressPersistence.persist(credited)
        progress = credited
        save()
        recordCurrencyEarned(amount, source: "purchase", parameters: ["item_id": purchase.productID])
        return .credited(amount)
    }

    func applyReward(_ request: GameplayRewardRequest, source: String = "rewarded_video") {
        guard request.runID == runID, rewardedRequestIDs.insert(request.id).inserted else { return }
        let wasFailed = isFailed
        switch request.kind {
        case .hint:
            guard request.position == run.position, request.moves == run.moves else { return }
            showHint(source: source)
        case .extraTime:
            guard clock != nil, !run.isComplete else { return }
            clock?.extend(by: 30)
        case .extraMoves:
            guard run.grantExtraMoves(count: 3) else { return }
        case .skip:
            recordGameplayEvent("level_skipped", parameters: ["reason": source])
            progress.unlockNextLevel(after: run.level)
            nextLevel()
            return
        }
        let parameters = ["reward_type": request.kind.rawValue]
        recordGameplayEvent("gameplay_reward_earned", parameters: parameters)
        if wasFailed, !isFailed { recordGameplayEvent("level_revived", parameters: parameters) }
        startOptimalHintPreparation()
        lastTick = uptimeProvider(); save()
    }

    func claimDaily() {
        refreshDaily()
        let date = dateProvider()
        let amount = claimReward { $0.claimDailyReward(at: date) }
        recordCurrencyEarned(amount, source: "daily_login", parameters: ["streak": currentStreak])
        if amount > 0 { notice = "+\(amount) coins! Day \(currentStreak) of your streak." }
    }
    func claimMilestone(_ id: String) {
        let amount = claimReward { $0.claimMilestone(id: id) }
        recordCurrencyEarned(amount, source: "milestone", parameters: ["item_id": id])
        if amount > 0, progress.hapticsEnabled { feedback.impactOccurred() }
    }
    func selectSkin(_ skin: BallSkin) {
        let previous = progress
        if progress.purchaseSkin(skin) {
            guard save() else { progress = previous; notice = "Your ball could not be saved. Please try again."; return }
            let properties: [String: Any] = ["item_id": skin.id, "rarity": skin.rarity.rawValue]
            if !previous.ownedSkinIDs.contains(skin.id) {
                analytics.record("skin_unlocked", parameters: properties)
                analytics.record("spend_virtual_currency", parameters: properties.merging([
                    "virtual_currency_name": "coins", "value": previous.points - progress.points
                ]) { _, new in new })
            }
            if previous.selectedSkinID != skin.id { analytics.record("skin_equipped", parameters: properties) }
            if progress.hapticsEnabled { feedback.impactOccurred() }
        } else { notice = "Earn \(max(0, skin.price - progress.points)) more coins to unlock \(skin.name)." }
    }
    func claimAdBonus(for level: MazeLevel) {
        let amount = claimReward { $0.claimAdBonus(level: level) }
        recordCurrencyEarned(amount, source: "completion_bonus", parameters: ["game_mode": level.mode.rawValue, "level": level.number])
    }
    private func claimReward(_ claim: (inout ProgressData) -> Int) -> Int {
        let previous = progress
        let amount = claim(&progress)
        guard amount > 0 else { return 0 }
        guard save() else {
            progress = previous
            notice = "Your reward could not be saved. Please try again."
            return 0
        }
        return amount
    }

    func setHaptics(_ enabled: Bool) { setPreference(\.hapticsEnabled, enabled) }
    func setSound(_ enabled: Bool) { setPreference(\.soundEnabled, enabled) }
    func setPerfectFeedback(_ enabled: Bool) { setPreference(\.perfectFeedbackEnabled, enabled) }
    func setDirectionButtons(_ enabled: Bool) { setPreference(\.directionButtonsEnabled, enabled) }
    func dismissTutorial() { setPreference(\.tutorialDismissed, true) }

    private func setPreference(_ key: WritableKeyPath<ProgressData, Bool>, _ value: Bool) {
        guard progress[keyPath: key] != value else { return }
        progress[keyPath: key] = value
        save()
    }

    private func clearTransientState(continuingRun: Bool = false) {
        // Special-session results have no saved crown once their board is gone.
        // Cancel the actual native owner, not just its awaiting presentation task.
        if let verificationID, !pendingCompletions.contains(where: { $0.id == verificationID }) {
            completionTasks[verificationID]?.cancel()
        }
        verificationID = nil
        runID = UUID(); inputID = UUID(); earnedPoints = 0; hint = nil; notice = nil
        if !continuingRun { analyticsBoardHasMoved = false }
        completedOptimality = nil
        blockedDirection = nil
        isRewardPending = false; coinRewardRequestID = nil; rewardedRequestIDs.removeAll(); lastTick = uptimeProvider()
        if tracksPresentationReadiness { presentationReady = false }
        startCompletionVerification()
        refreshOptimalHintPreparation()
        save()
    }

    /// A celebration may use an available proof, but progression must never wait.
    func completedRunOptimalityIfReady(for completedRunID: UUID) -> MazeOptimality.Result? {
        completedRunID == runID ? completedOptimality : nil
    }

    func completedRunOptimality(for completedRunID: UUID) async -> MazeOptimality.Result {
        guard completedRunID == runID, run.isComplete else { return .incomplete }
        if let completedOptimality { return completedOptimality }
        guard let verificationID, let task = completionTasks[verificationID] else { return .undetermined }
        return await task.value
    }

    private func startCompletionVerification() {
        guard run.isComplete, verificationID == nil else { return }
        let persists = !isDaily && !isDuel
        let stage = isTimeRush ? timeRushSession?.stageIndex : nil
        let pending = persists ? pendingCompletions.first { $0.run == run && $0.stageIndex == stage } : nil
        let completion = pending ?? PendingCompletion(id: runID, run: run, stageIndex: stage)
        verificationID = completion.id
        if persists {
            // A known minimum needs neither a background task nor a pending save.
            if let minimum = savedMinimum(for: run) {
                let result: MazeOptimality.Result = run.moves == minimum ? .optimal : .notOptimal
                completedOptimality = result
                progress.recordCompletedRun(run, optimality: result, stageIndex: stage)
                return
            }
            progress.recordCompletedRun(run, stageIndex: stage)
            if pending == nil { pendingCompletions.append(completion) }
        }
        launchCompletionVerification(completion, persists: persists)
    }

    private func savedMinimum(for run: MazeRun) -> Int? {
        MazePerfectMoveCatalog.minimumMoves(for: run.level) ?? progress.optimalMoves(for: run.level)
    }

    private func resumeCompletionVerifications() {
        var seen: Set<UUID> = []
        let saved = pendingCompletions
        pendingCompletions.removeAll()
        for completion in saved {
            let finished = completion.run
            let level = finished.level
            guard finished.isComplete, finished.moves > 0 || level.openCells.count == 1,
                  level.mode != .timed || completion.stageIndex.map({ (0..<TimeRushCourse.stageCount).contains($0) }) == true,
                  level.mode != .endless || !(1...1_000).contains(level.number)
                    || MazePerfectMoveCatalog.minimumMoves(for: level) != nil,
                  seen.insert(completion.id).inserted else { continue }
            if let minimum = savedMinimum(for: finished) {
                progress.recordCompletedRun(finished, optimality: finished.moves == minimum ? .optimal : .notOptimal,
                                            stageIndex: completion.stageIndex)
            } else {
                pendingCompletions.append(completion)
                launchCompletionVerification(completion, persists: true)
            }
        }
    }

    private func launchCompletionVerification(_ completion: PendingCompletion, persists: Bool) {
        guard completionTasks[completion.id] == nil else { return }
        let verifier = completionVerifier
        completionTasks[completion.id] = Task.detached(priority: .userInitiated) { [weak self] in
            let proof = Task.isCancelled ? .undetermined : await verifier(completion.run)
            let result = Task.isCancelled ? MazeOptimality.Result.undetermined : proof
            await self?.finishVerification(completion, result: result, persists: persists)
            return result
        }
    }

    private func finishVerification(_ completion: PendingCompletion, result: MazeOptimality.Result, persists: Bool) {
        completionTasks[completion.id] = nil
        if verificationID == completion.id { completedOptimality = result }
        guard persists else { return }
        // The player may already be on a different board when the proof arrives.
        progress.recordCompletedRun(completion.run, optimality: result, stageIndex: completion.stageIndex)
        guard result == .optimal || result == .notOptimal else { return }
        pendingCompletions.removeAll { $0.id == completion.id }
        if !save() { pendingCompletions.append(completion) }
    }

    /// Advance only after the previous maze's final movement has been presented.
    /// Loading and presentation are excluded from the player's shared time budget.
    @discardableResult
    func advanceTimeRushMaze(after completedRunID: UUID) -> Bool {
        guard completedRunID == runID, isAwaitingTimeRushMaze,
              var session = timeRushSession, session.isValid,
              (clock?.remainingSeconds ?? 0) > 0 else { return false }
        levelTransitionEvents.send(completedRunID)
        session.stageIndex += 1
        timeRushSession = session
        run = MazeRun(level: session.currentLevel)
        clearTransientState()
        return true
    }

    private func startTimeRush(number: Int) {
        let session = TimeRushSession(course: .generate(number: number))
        timeRushSession = session
        run = MazeRun(level: session.currentLevel)
        clock = freshClock(limit: session.course.timeLimit)
    }

    private func restoreSoloRun() {
        let saved = savedRuns[mode.rawValue]
        if mode == .timed {
            if let session = timeRushSession, session.isValid,
               let saved, saved.level == session.currentLevel {
                run = saved
                clock = savedClocks[mode.rawValue] ?? freshClock(limit: session.course.timeLimit)
                if session.stageIndex == 0, clock?.hasStarted == false,
                   saved.moves == 0, saved.position == session.currentLevel.start,
                   saved.painted == [session.currentLevel.start], saved.extraMovesGranted == 0 {
                    // A round that has never started adopts the current pace. Keep
                    // time already earned from ads, even before the first swipe.
                    let course = session.course.retimed()
                    guard course != session.course else { return }
                    let previousBudget = freshClock(limit: session.course.timeLimit)?.remainingSeconds ?? session.course.timeLimit
                    let earnedTime = max(0, (clock?.remainingSeconds ?? 0) - previousBudget)
                    let extensions = clock?.rewardedExtensions ?? 0
                    timeRushSession = TimeRushSession(course: course)
                    run = MazeRun(level: course.levels[0])
                    clock = freshClock(limit: course.timeLimit)
                    clock?.remainingSeconds += earnedTime
                    clock?.rewardedExtensions = extensions
                }
            } else {
                // Legacy single-maze saves start the new course at the same round.
                // The wallet, unlocks, and completion ledger remain unchanged.
                startTimeRush(number: saved?.level.number ?? currentUnlockedLevel)
            }
        } else {
            run = saved ?? MazeRun(level: .generate(number: currentUnlockedLevel, mode: mode))
            clock = savedClocks[mode.rawValue] ?? freshClock(limit: run.level.timeLimit)
        }
    }

    private func freshClock(limit: TimeInterval?) -> TimedRunState? {
        guard let limit else { return nil }
#if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--short-timer") { return TimedRunState(remainingSeconds: 2) }
#endif
        return TimedRunState(remainingSeconds: limit)
    }
    private func cacheCurrentRun() {
        if isDuel { return }
        if isDaily { savedDailyRun = run; return }
        savedRuns[mode.rawValue] = run
        savedClocks[mode.rawValue] = clock
    }
    @discardableResult
    private func save() -> Bool {
        cacheCurrentRun()
        let snapshot = GameSnapshot(progress: progress, runs: savedRuns, clocks: savedClocks, mode: mode,
                                    dailyRun: savedDailyRun, dailyID: dailyChallenge.id, dailyActive: isDaily, themeID: theme.rawValue,
                                    timeRushSession: timeRushSession,
                                    pendingCompletions: pendingCompletions.isEmpty ? nil : pendingCompletions)
        do {
            let data = try progressPersistence.persist(snapshot)
            defaults.set(data, forKey: "prism.snapshot.v2")
            if gameCenterSavedProgress != progress {
                let reportedProgress = GameCenterProgressSnapshot(progress: progress)
                if gameCenterProgress != reportedProgress { gameCenterProgress = reportedProgress }
                gameCenterSavedProgress = progress
            }
            return true
        } catch {
            return false
        }
    }
}
