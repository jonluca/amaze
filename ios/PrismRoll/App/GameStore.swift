import SwiftUI
import AudioToolbox
import Combine

@MainActor
final class GameStore: ObservableObject {
    enum Session: String { case solo, daily, duel }
    private enum Reward: Equatable { case presenting, coins(UUID) }
    private enum Presentation { case headless, loading, ready }
    private enum Verification: Equatable { case pending(UUID), finished(MazeOptimality.Result) }

    @Published private(set) var progress: ProgressData
    /// Game Center only observes progress after it has been saved successfully.
    @Published private(set) var gameCenterProgress = GameCenterProgressSnapshot.empty
    @Published private(set) var run: MazeRun
    @Published private(set) var session: Session
    var mode: GameMode { saved.mode }
    var timeRushSession: TimeRushSession? { saved.timeRushSession }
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
    @Published private(set) var dailyChallenge: DailyChallenge
    @Published var theme: BoardTheme { didSet { if theme != oldValue { save() } } }
    @Published private(set) var hint: MoveDirection?
    @Published private var pendingHintSource: GameplayReward.Source?
    private var optimalHintTask: Task<Void, Never>? {
        willSet { if (optimalHintTask == nil) != (newValue == nil) { objectWillChange.send() } }
    }
    var isPreparingOptimalHint: Bool { optimalHintTask != nil }
    var isHintPending: Bool { pendingHintSource != nil }
    @Published private(set) var blockedDirection: MoveDirection?
    @Published var notice: String?
    @Published private(set) var earnedPoints = 0
    @Published private var reward: Reward?
    var isRewardPending: Bool { reward != nil }
    let analytics: any AnalyticsRecording
    var analyticsBoardHasMoved = false
    private let defaults: UserDefaults
    private let progressPersistence: ProgressPersistence
    private let dateProvider: () -> Date
    private let uptimeProvider: () -> TimeInterval
    private var saved: GameSnapshot
    private var lastTick: TimeInterval
    private var appActive = true
    private var playVisible = true
    private var modalOpen = false
    private var presentation = Presentation.headless
    var presentationReady: Bool { presentation == .ready }
    private var verification: Verification?
    private var completionTasks: [UUID: Task<MazeOptimality.Result, Never>] = [:]
    private var pendingCompletions: [PendingCompletion] = []
    private let completionVerifier: @Sendable (MazeRun) async -> MazeOptimality.Result
    private let optimalHintSolver: @Sendable (MazeLevel, GridCell, Set<GridCell>) async -> [MoveDirection]?
    private let feedback = UIImpactFeedbackGenerator(style: .soft)

    init(defaults: UserDefaults = .standard, progressFileURL: URL? = nil, now: @escaping () -> Date = Date.init,
         uptime: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         completionVerifier: @escaping @Sendable (MazeRun) async -> MazeOptimality.Result = { run in
             guard let minimum = await MazeMinimumMoveCache.shared.minimumMoves(for: run.level) else {
                 return .undetermined
             }
             return run.moves == minimum ? .optimal : .notOptimal
         },
         optimalHintSolver: @escaping @Sendable (MazeLevel, GridCell, Set<GridCell>) async -> [MoveDirection]? = { level, position, painted in
             await MazeMinimumMoveCache.shared.solution(for: level, position: position, painted: painted)
         }, analytics: (any AnalyticsRecording)? = nil) {
        self.defaults = defaults
        self.analytics = analytics ?? AnalyticsService.shared
        self.optimalHintSolver = optimalHintSolver
        progressPersistence = ProgressPersistence(url: progressFileURL ?? ProgressPersistence.defaultURL(for: defaults))
        dateProvider = now
        uptimeProvider = uptime
        self.completionVerifier = completionVerifier
        let daily = DailyChallenge.generate(for: now())
        let (original, needsMigration) = progressPersistence.restore(from: defaults)
        var state = original
        state.refreshBoards(for: daily)
        progress = state.progress
        gameCenterProgress = GameCenterProgressSnapshot(progress: state.progress)
        dailyChallenge = daily
        session = state.dailyActive ? .daily : .solo
        theme = BoardTheme(rawValue: state.themeID) ?? .aurora
        pendingCompletions = state.pendingCompletions ?? []
        lastTick = uptime()
        if state.dailyActive {
            run = state.dailyRun ?? MazeRun(level: daily.level)
        } else {
            (run, clock) = state.resume(unlocked: state.progress.unlockedLevel(in: state.mode))
        }
        saved = state
        resumeCompletionVerifications()
        startCompletionVerification()
        if needsMigration || saved != original || run.isComplete || pendingCompletions.count != (state.pendingCompletions?.count ?? 0) {
            save()
        }
        startOptimalHintPreparation()
    }

    deinit {
        optimalHintTask?.cancel()
        for task in completionTasks.values { task.cancel() }
    }

    var skin: BallSkin { BallSkin.catalog.first { $0.id == progress.selectedSkinID } ?? BallSkin.catalog[0] }
    var isDaily: Bool { session == .daily }
    var isDuel: Bool { session == .duel }
    var isClassic: Bool { session == .solo && mode == .endless }
    var canUndo: Bool { isClassic && acceptsGameplayInput && run.canUndo }
    var isTimeRush: Bool { session == .solo && mode == .timed }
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
    var canClaimAdBonus: Bool { session == .solo && run.isComplete && hasEnded && progress.hasCompleted(run.level) && !bonusClaimed }
    var currentUnlockedLevel: Int { progress.unlockedLevel(in: mode) }
    var timerText: String {
        let seconds = clock?.displaySeconds ?? 0
        return String(format: "%02lld:%02lld", seconds / 60, seconds % 60)
    }
    var currentStreak: Int { progress.dailyCurrentStreak(at: dateProvider()) }
    var dailyReward: Int { progress.dailyRewardAmount(at: dateProvider()) }
    var dailyChallengeShareMoves: Int? {
        let candidate = isDaily ? run : saved.dailyRun
        guard let candidate, candidate.level == dailyChallenge.level, candidate.isComplete else { return nil }
        return candidate.moves
    }
    private var gameplayActive: Bool {
        appActive && playVisible && presentation != .loading && !modalOpen && !isRewardPending && !run.isComplete && !isFailed
    }
    var clockRunning: Bool { clock?.hasStarted == true && gameplayActive }
    var acceptsGameplayInput: Bool { gameplayActive && notice == nil }

    func tick() {
        if appActive { refreshDaily() }
        let now = uptimeProvider()
        defer { lastTick = now }
        guard clockRunning, var current = clock else { return }
        let previousDisplay = current.displaySeconds
        current.consume(now - lastTick)
        guard current != clock else { return }
        clock = current
        if isFailed { recordGameplayEvent("level_failed", parameters: ["reason": .text("time_expired")]) }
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
        let next: Presentation = ready ? .ready : .loading
        guard presentation != next else { return }
        presentation = next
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
        saved.dailyRun = nil
        if wasDaily { notice = "A new day has started. Today's fresh daily maze is ready in Challenges." }
        save()
    }

    func move(_ direction: MoveDirection) {
        move(direction, for: inputID)
    }

    func move(_ direction: MoveDirection, for inputID: UUID) {
        guard inputID == self.inputID else { return }
        tick()
        guard inputID == self.inputID, acceptsGameplayInput else { return }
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
        let pickupAward = session == .solo ? progress.awardCollectedCoins(for: run) : 0
        if progress.soundEnabled { AudioServicesPlaySystemSound(1104) }
        recordMoveOutcome()
        guard save() else { return }
        recordCurrencyEarned(pickupAward, source: "maze_pickup", parameters: gameplayAnalyticsParameters)
        if run.isComplete, hasEnded {
            recordCurrencyEarned(earnedPoints, source: isDaily ? "daily_maze" : "level_completion",
                                 parameters: gameplayAnalyticsParameters)
        }
    }

    private func recordMoveOutcome() {
        guard run.isComplete else {
            if isFailed { recordGameplayEvent("level_failed", parameters: ["reason": .text("move_limit")]) }
            return
        }
        if isTimeRush { recordGameplayEvent("time_rush_maze_completed") }
        if hasEnded {
            switch session {
            case .solo: earnedPoints = progress.completeLevel(run.level)
            case .daily: earnedPoints = progress.completeDailyChallenge(dailyChallenge, at: dateProvider())
            case .duel: break
            }
            recordGameplayEvent("level_end", parameters: ["success": .count(1)])
        }
        startCompletionVerification()
    }

    func undoMove() {
        guard canUndo, run.undo() else { return }
        // Give the restored board a fresh identity so queued rolls, touches
        // and solver results from the discarded position cannot reach it.
        clearTransientState(continuingRun: true)
    }

    func switchMode(_ next: GameMode) {
        guard next != mode || session != .solo else { return }
        resumeSolo(next)
        recordGameplayEvent("mode_selected")
    }

    func replay() {
        recordGameplayEvent("level_restarted")
        if isTimeRush, let course = timeRushSession?.course {
            (run, clock) = saved.start(course.retimed())
        } else {
            run.reset()
            clock = nil
        }
        clearTransientState()
    }

    func nextLevel() {
        guard session == .solo else { endSpecialSession(); return }
        let following = run.level.number == Int.max ? Int.max : run.level.number + 1
        (run, clock) = saved.start(number: max(following, currentUnlockedLevel))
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
        resumeSolo(mode, number: number)
    }

    private func resumeSolo(_ target: GameMode, number: Int? = nil) {
        tick()
        cacheCurrentRun()
        session = .solo
        saved.mode = target
        (run, clock) = saved.resume(unlocked: currentUnlockedLevel, number: number)
        clearTransientState()
    }

    func openDaily(replayCompleted: Bool = false) {
        tick()
        cacheCurrentRun()
        session = .daily
        run = saved.dailyRun ?? MazeRun(level: dailyChallenge.level)
        if replayCompleted && run.isComplete { run.reset() }
        clock = nil
        clearTransientState()
        recordGameplayEvent("daily_opened", parameters: ["resumed": .count(run.moves > 0 ? 1 : 0)])
    }

    func openDuel(seed: Int) {
        tick()
        cacheCurrentRun()
        session = .duel
        run = MazeRun(level: .generate(number: seed, mode: .endless))
        clock = nil
        clearTransientState()
    }

    func endSpecialSession() {
        cacheCurrentRun()
        session = .solo
        (run, clock) = saved.resume(unlocked: currentUnlockedLevel)
        clearTransientState()
    }

    func showHint(source: GameplayReward.Source = .free) {
        guard !hasEnded, !run.isComplete, !isDuel else { return }
        blockedDirection = nil
        if hasOptimalHint {
            if hint != run.hintDirection { recordGameplayEvent("hint_used", parameters: ["source": .text(source.rawValue)]) }
            hint = run.hintDirection
        } else {
            pendingHintSource = source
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
        let board = (runID, run.moves)
        await optimalHintTask?.value
        return board == (runID, run.moves) && hasOptimalHint
    }

    private func refreshOptimalHintPreparation() {
        optimalHintTask?.cancel()
        optimalHintTask = nil
        pendingHintSource = nil
        startOptimalHintPreparation()
    }

    private func startOptimalHintPreparation() {
        guard !isPreparingOptimalHint, !isFailed, !run.isComplete, !isDuel, !hasOptimalHint else { return }
        // Every accepted move and board replacement cancels the previous task.
        optimalHintTask = Task { [weak self, run, optimalHintSolver] in
            let result = await optimalHintSolver(run.level, run.position, run.painted)
            guard !Task.isCancelled, let self else { return }
            self.optimalHintTask = nil
            let source = self.pendingHintSource
            self.pendingHintSource = nil
            guard let route = result, self.run.installOptimalRoute(route), let source else { return }
            self.showHint(source: source)
        }
    }

    func rewardHandler(for kind: GameplayReward) -> GameplayReward.Grant? {
        let originalRun = runID
        tick()
        guard originalRun == runID, !isDuel else { return nil }
        switch kind {
        case .hint: guard hasOptimalHint else { return nil }
        case .extraTime: guard clock != nil, !run.isComplete else { return nil }
        case .extraMoves: guard run.remainingMoves != nil, !run.isComplete else { return nil }
        case .skip: guard !isDaily, !run.isComplete else { return nil }
        }
        // Each callback owns its one grant. Replays, undo and board changes rotate runID.
        var pending: GameplayReward? = kind
        return { [weak self, moves = run.moves] source in
            guard let self, self.runID == originalRun, let kind = pending else { return }
            pending = nil
            guard kind != .hint || self.run.moves == moves else { return }
            self.applyReward(kind, source: source)
        }
    }

    func beginReward() {
        tick()
        reward = .presenting
        inputID = UUID()
        save()
    }
    func finishReward() {
        reward = nil
        inputID = UUID()
        lastTick = uptimeProvider()
    }

    static let videoCoinReward = 50

    func beginCoinReward() -> UUID? {
        guard !isRewardPending, !isDuel else { return nil }
        let id = UUID()
        beginReward()
        reward = .coins(id)
        return id
    }

    /// Each reward request can credit the wallet once.
    @discardableResult
    func claimCoinReward(_ id: UUID, source: GameplayReward.Source = .video) -> Int {
        guard reward == .coins(id) else { return 0 }
        reward = .presenting
        let (balance, overflow) = progress.points.addingReportingOverflow(Self.videoCoinReward)
        guard !overflow else { return 0 }
        let previous = progress
        progress.points = balance
        guard save() else { progress = previous; return 0 }
        recordCurrencyEarned(Self.videoCoinReward, source: source.rawValue)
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
        recordCurrencyEarned(amount, source: "purchase", parameters: ["item_id": .text(purchase.productID)])
        return .credited(amount)
    }

    private func applyReward(_ kind: GameplayReward, source: GameplayReward.Source) {
        let wasFailed = isFailed
        switch kind {
        case .hint:
            showHint(source: source)
        case .extraTime:
            guard clock != nil, !run.isComplete else { return }
            clock?.extend(by: 30)
        case .extraMoves:
            guard run.grantExtraMoves(count: 3) else { return }
        case .skip:
            recordGameplayEvent("level_skipped", parameters: ["reason": .text(source.rawValue)])
            progress.unlockNextLevel(after: run.level)
            nextLevel()
            return
        }
        let parameters = ["reward_type": AnalyticsValue.text(kind.rawValue)]
        recordGameplayEvent("gameplay_reward_earned", parameters: parameters)
        if wasFailed, !isFailed { recordGameplayEvent("level_revived", parameters: parameters) }
        startOptimalHintPreparation()
        lastTick = uptimeProvider()
        save()
    }

    func claimDaily() {
        refreshDaily()
        let date = dateProvider()
        let amount = claimReward { $0.claimDailyReward(at: date) }
        recordCurrencyEarned(amount, source: "daily_login", parameters: ["streak": .count(currentStreak)])
        if amount > 0 { notice = "+\(amount) coins! Day \(currentStreak) of your streak." }
    }
    func claimMilestone(_ id: String) {
        let amount = claimReward { $0.claimMilestone(id: id) }
        recordCurrencyEarned(amount, source: "milestone", parameters: ["item_id": .text(id)])
        if amount > 0, progress.hapticsEnabled { feedback.impactOccurred() }
    }
    func selectSkin(_ skin: BallSkin) {
        let previous = progress
        if progress.purchaseSkin(skin) {
            guard save() else { progress = previous; notice = "Your ball could not be saved. Please try again."; return }
            let properties: [String: AnalyticsValue] = ["item_id": .text(skin.id), "rarity": .text(skin.rarity.rawValue)]
            if !previous.ownedSkinIDs.contains(skin.id) {
                analytics.record("skin_unlocked", parameters: properties)
                analytics.record("spend_virtual_currency", parameters: properties.merging([
                    "virtual_currency_name": .text("coins"), "value": .count(previous.points - progress.points)
                ]) { _, new in new })
            }
            if previous.selectedSkinID != skin.id { analytics.record("skin_equipped", parameters: properties) }
            if progress.hapticsEnabled { feedback.impactOccurred() }
        } else { notice = "Earn \(max(0, skin.price - progress.points)) more coins to unlock \(skin.name)." }
    }
    func claimAdBonus(for level: MazeLevel) {
        let amount = claimReward { $0.claimAdBonus(level: level) }
        recordCurrencyEarned(amount, source: "completion_bonus", parameters: ["game_mode": .text(level.mode.rawValue), "level": .count(level.number)])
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
        if case let .pending(verificationID) = verification, !pendingCompletions.contains(where: { $0.id == verificationID }) {
            completionTasks[verificationID]?.cancel()
        }
        verification = nil
        runID = UUID()
        inputID = UUID()
        earnedPoints = 0
        hint = nil
        notice = nil
        if !continuingRun { analyticsBoardHasMoved = false }
        blockedDirection = nil
        reward = nil
        lastTick = uptimeProvider()
        if presentation != .headless { presentation = .loading }
        startCompletionVerification()
        refreshOptimalHintPreparation()
        save()
    }

    /// A celebration may use an available proof, but progression must never wait.
    func completedRunOptimalityIfReady(for completedRunID: UUID) -> MazeOptimality.Result? {
        guard completedRunID == runID, case let .finished(result) = verification else { return nil }
        return result
    }

    func completedRunOptimality(for completedRunID: UUID) async -> MazeOptimality.Result {
        guard completedRunID == runID, run.isComplete else { return .incomplete }
        switch verification {
        case .finished(let result): return result
        case .pending(let id): return await completionTasks[id]?.value ?? .undetermined
        case nil: return .undetermined
        }
    }

    private func startCompletionVerification() {
        guard run.isComplete, verification == nil else { return }
        let persists = session == .solo
        let stage = isTimeRush ? timeRushSession?.stageIndex : nil
        let pending = persists ? pendingCompletions.first { $0.run == run && $0.stageIndex == stage } : nil
        let completion = pending ?? PendingCompletion(id: runID, run: run, stageIndex: stage)
        verification = .pending(completion.id)
        if persists {
            // A known minimum needs neither a background task nor a pending save.
            if let minimum = savedMinimum(for: run) {
                let result: MazeOptimality.Result = run.moves == minimum ? .optimal : .notOptimal
                verification = .finished(result)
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
        if verification == .pending(completion.id) { verification = .finished(result) }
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
        saved.timeRushSession = session
        run = MazeRun(level: session.currentLevel)
        clearTransientState()
        return true
    }

    private func cacheCurrentRun() {
        switch session {
        case .daily: saved.dailyRun = run
        case .duel: break
        case .solo:
            saved.runs[mode.rawValue] = run
            saved.clocks[mode.rawValue] = clock
        }
    }

    @discardableResult
    private func save() -> Bool {
        cacheCurrentRun()
        saved.dailyID = dailyChallenge.id
        saved.dailyActive = isDaily
        saved.themeID = theme.rawValue
        saved.pendingCompletions = pendingCompletions.isEmpty ? nil : pendingCompletions
        let previous = saved.progress
        saved.progress = progress
        do {
            defaults.set(try progressPersistence.persist(saved), forKey: "prism.snapshot.v2")
            if previous != progress {
                let report = GameCenterProgressSnapshot(progress: progress)
                if gameCenterProgress != report { gameCenterProgress = report }
            }
            return true
        } catch {
            saved.progress = previous
            return false
        }
    }
}
