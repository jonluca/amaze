import Foundation

struct ProgressData: Codable, Equatable, Sendable {
    var points = 0
    var endlessLevel = 1
    var challengeLevel = 1
    var timedLevel = 1
    var ownedSkinIDs: [String] = ["coral"]
    var selectedSkinID = "coral"
    var hapticsEnabled = true
    var soundEnabled = true
    var perfectFeedbackEnabled = true
    var directionButtonsEnabled = false
    var tutorialDismissed = false
    private(set) var completedLevels = 0
    private(set) var claimedMilestoneIDs: Set<String> = []
    var receivedCoinTransactionIDs: Set<String> = []
    private var pendingLegacySkinMilestoneReward = false
    private var rewardedLevelKeys: Set<String> = []
    private var levelRecords: [String: LevelRecord] = [:]
    private var bonusLevelKeys: Set<String> = []
    private var collectedCoinKeys: Set<String> = []
    private var collectedCoinCounts: [String: Int] = [:]
    private var completedDailyChallengeIDs: Set<String> = []
    private var dailyLogin = DailyStreak()
    private var dailyChallenges = DailyStreak()

    private struct LevelRecord: Codable, Equatable, Sendable {
        let bestMoves: Int
        let hasOptimalCompletion: Bool
        let board: RecordedBoard?
    }

    private struct RecordedBoard: Codable, Equatable, Sendable {
        let width: Int
        let height: Int
        let startIndex: Int
        let masks: [UInt64]

        init?(_ level: MazeLevel) {
            guard level.openCells.contains(level.start),
                  let mask = MazeRouteState.mask(for: level.openCells, width: level.width, height: level.height) else { return nil }
            width = level.width
            height = level.height
            startIndex = level.start.maskIndex
            masks = [mask[0], mask[1], mask[2], mask[3]]
        }
    }

    init() {}

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        // Missing fields keep the same defaults as a new save. Type errors still throw.
        func restore<T: Decodable>(_ key: CodingKeys, _ field: inout T) throws {
            if let value = try values.decodeIfPresent(T.self, forKey: key) { field = value }
        }
        try restore(.points, &points)
        try restore(.endlessLevel, &endlessLevel)
        try restore(.challengeLevel, &challengeLevel)
        try restore(.timedLevel, &timedLevel)
        try restore(.ownedSkinIDs, &ownedSkinIDs)
        try restore(.selectedSkinID, &selectedSkinID)
        try restore(.hapticsEnabled, &hapticsEnabled)
        try restore(.soundEnabled, &soundEnabled)
        try restore(.perfectFeedbackEnabled, &perfectFeedbackEnabled)
        try restore(.directionButtonsEnabled, &directionButtonsEnabled)
        try restore(.tutorialDismissed, &tutorialDismissed)
        try restore(.rewardedLevelKeys, &rewardedLevelKeys)
        try restore(.levelRecords, &levelRecords)
        try restore(.bonusLevelKeys, &bonusLevelKeys)
        try restore(.claimedMilestoneIDs, &claimedMilestoneIDs)
        try restore(.receivedCoinTransactionIDs, &receivedCoinTransactionIDs)
        try restore(.collectedCoinKeys, &collectedCoinKeys)
        try restore(.completedDailyChallengeIDs, &completedDailyChallengeIDs)
        try restore(.dailyLogin, &dailyLogin)
        try restore(.dailyChallenges, &dailyChallenges)

        completedLevels = try values.decodeIfPresent(Int.self, forKey: .completedLevels) ?? rewardedLevelKeys.count
        let legacy = MilestoneChallenge.legacyBallCollector
        pendingLegacySkinMilestoneReward = try values.decodeIfPresent(Bool.self, forKey: .pendingLegacySkinMilestoneReward)
            ?? (legacy.isComplete(in: self) && !claimedMilestoneIDs.contains(legacy.id))
        if let counts = try values.decodeIfPresent([String: Int].self, forKey: .collectedCoinCounts) {
            collectedCoinCounts = counts
        } else {
            // Older saves identify coins by coordinates. Preserve their level's
            // earned allowance when a generator update moves those coordinates.
            for key in collectedCoinKeys {
                guard let separator = key.lastIndex(of: ":") else { continue }
                collectedCoinCounts[String(key[..<separator]), default: 0] += 1
            }
        }
    }

    static let dailyRewards = [25, 30, 35, 40, 45, 50, 55]

    var dailyStreak: Int { dailyLogin.count }
    var lastDailyRewardDate: Date? { dailyLogin.lastClaimedAt }
    var dailyChallengeStreak: Int { dailyChallenges.count }

    var currentMilestones: [MilestoneChallenge] {
        let legacy = MilestoneChallenge.legacyBallCollector
        var milestones = MilestoneChallenge.Track.allCases.map { track in
            // An older save can claim a later tier before an earlier one.
            var tier = 0
            while claimedMilestoneIDs.contains(MilestoneChallenge.make(track: track, tier: tier).id) { tier += 1 }
            return MilestoneChallenge.make(track: track, tier: tier)
        }
        if pendingLegacySkinMilestoneReward && !claimedMilestoneIDs.contains(legacy.id) { milestones.append(legacy) }
        return milestones
    }

    /// Only pickups inside mazes count, regardless of spending, ad rewards, or purchases.
    var collectedMazeCoinCount: Int {
        collectedCoinCounts.values.reduce(0) { total, count in
            let addition = total.addingReportingOverflow(max(0, count))
            return addition.overflow ? Int.max : addition.partialValue
        }
    }

    func hasCompleted(_ level: MazeLevel) -> Bool {
        hasCompleted(number: level.number, mode: level.mode)
    }

    func hasCompleted(number: Int, mode: GameMode) -> Bool {
        rewardedLevelKeys.contains(completionKey(number: number, mode: mode))
    }

    func bestMoves(number: Int, mode: GameMode) -> Int? {
        // Stage bests can come from separate attempts, so adding them would not
        // describe the player's best completed Time Rush round.
        guard mode != .timed else { return nil }
        return levelRecords[completionKey(number: number, mode: mode)]?.bestMoves
    }

    /// Shared scores and proofs require a matching board, including its start.
    private func record(for level: MazeLevel) -> LevelRecord? {
        guard let record = levelRecords[completionKey(for: level)],
              let board = record.board, board == RecordedBoard(level) else { return nil }
        return record
    }

    func bestMoves(for level: MazeLevel) -> Int? {
        level.mode == .timed ? nil : record(for: level)?.bestMoves
    }

    func hasOptimalCompletion(number: Int, mode: GameMode) -> Bool {
        let key = completionKey(number: number, mode: mode)
        return rewardedLevelKeys.contains(key) && isOptimal(key, mode: mode)
    }

    private func isOptimal(_ key: String, mode: GameMode) -> Bool {
        if mode == .timed {
            return (0..<TimeRushCourse.stageCount).allSatisfy { stage in
                levelRecords["\(key):stage:\(stage)"]?.hasOptimalCompletion == true
            }
        }
        return levelRecords[key]?.hasOptimalCompletion == true
    }

    func optimalMoves(for level: MazeLevel) -> Int? {
        guard hasCompleted(level), let record = record(for: level), record.hasOptimalCompletion else { return nil }
        return record.bestMoves
    }

    /// Save evidence from a completed run without awarding completion coins.
    /// Time Rush records each of its five mazes by its zero-based stage index.
    mutating func recordCompletedRun(
        _ run: MazeRun, optimality: MazeOptimality.Result = .undetermined, stageIndex: Int? = nil
    ) {
        guard run.isComplete, run.moves > 0 || run.level.openCells.count == 1 else { return }
        var key = completionKey(for: run.level)
        if run.level.mode == .timed {
            guard let stageIndex, (0..<TimeRushCourse.stageCount).contains(stageIndex) else { return }
            key += ":stage:\(stageIndex)"
        }
        let board = RecordedBoard(run.level)
        let proved = optimality == .optimal
        if !proved, let saved = levelRecords[key], saved.board == board,
           saved.hasOptimalCompletion || saved.bestMoves <= run.moves { return }
        levelRecords[key] = LevelRecord(bestMoves: run.moves, hasOptimalCompletion: proved, board: board)
    }

    func hasClaimedAdBonus(level: MazeLevel) -> Bool {
        bonusLevelKeys.contains(completionKey(for: level))
    }

    func canClaimAdBonus(number: Int, mode: GameMode) -> Bool {
        let key = completionKey(number: number, mode: mode)
        return rewardedLevelKeys.contains(key) && !bonusLevelKeys.contains(key)
    }

    /// The caller awards only a completed run. The ledger survives retries and relaunches.
    @discardableResult
    mutating func completeLevel(_ level: MazeLevel) -> Int {
        let key = completionKey(for: level)
        guard rewardedLevelKeys.insert(key).inserted else { return 0 }
        completedLevels = min(completedLevels, Int.max - 1) + 1
        unlockNextLevel(after: level)
        let award = points > Int.max - 50 ? Int.max - points : 50
        points += award
        return award
    }

    private func levelPath(in mode: GameMode) -> WritableKeyPath<Self, Int> {
        switch mode {
        case .endless: \.endlessLevel
        case .challenge: \.challengeLevel
        case .timed: \.timedLevel
        }
    }

    func unlockedLevel(in mode: GameMode) -> Int { self[keyPath: levelPath(in: mode)] }

    mutating func unlockNextLevel(after level: MazeLevel) {
        let path = levelPath(in: level.mode)
        self[keyPath: path] = max(self[keyPath: path], min(level.number, Int.max - 1) + 1)
    }

    /// Legacy saves can include stage or malformed keys. Only canonical positive
    /// level IDs count towards the journey, milestones and Game Center.
    private func completionKeys(in mode: GameMode) -> some Collection<String> {
        let prefix = "\(mode.rawValue):"
        return rewardedLevelKeys.lazy.filter { key in
            guard key.hasPrefix(prefix) else { return false }
            let suffix = key.dropFirst(prefix.count)
            guard let number = Int(suffix) else { return false }
            return number > 0 && suffix == String(number)
        }
    }

    func completedLevelCount(in mode: GameMode) -> Int {
        completionKeys(in: mode).count
    }

    func completionCounts(in mode: GameMode) -> (total: Int, perfect: Int) {
        completionKeys(in: mode).reduce(into: (total: 0, perfect: 0)) { counts, key in
            counts.total += 1
            if isOptimal(key, mode: mode) { counts.perfect += 1 }
        }
    }

    var completedDailyChallengeCount: Int { completedDailyChallengeIDs.count }

    /// Each level has one collectible allowance, even if a later update changes its layout.
    @discardableResult
    mutating func awardCollectedCoins(for run: MazeRun) -> Int {
        guard !run.level.coinCells.isEmpty else { return 0 }
        let prefix = completionKey(for: run.level)
        var claimed = max(0, collectedCoinCounts[prefix, default: 0])
        guard claimed < MazeLevel.maximumCoinCount else { return 0 }
        var award = 0
        for cell in run.collectedCoinCells.sorted() where claimed < MazeLevel.maximumCoinCount {
            guard points <= Int.max - award - MazeLevel.coinValue else { break }
            let key = "\(prefix):\(cell.row),\(cell.column)"
            if collectedCoinKeys.insert(key).inserted {
                claimed += 1
                award += MazeLevel.coinValue
            }
        }
        if award > 0 { collectedCoinCounts[prefix] = claimed }
        points += award
        return award
    }

    func dailyCurrentStreak(at date: Date = Date(), calendar: Calendar = .current) -> Int {
        dailyLogin.currentCount(at: date, calendar: calendar)
    }

    func canClaimDailyReward(at date: Date = Date(), calendar: Calendar = .current) -> Bool {
        dailyRewardAmount(at: date, calendar: calendar) > 0
    }

    func dailyRewardAmount(at date: Date = Date(), calendar: Calendar = .current) -> Int {
        dailyReward(at: date, calendar: calendar)?.amount ?? 0
    }

    private func dailyReward(at date: Date, calendar: Calendar) -> (streak: DailyStreak, amount: Int)? {
        guard let next = dailyLogin.claiming(at: date, calendar: calendar) else { return nil }
        let amount = Self.dailyRewards[min(next.count, Self.dailyRewards.count) - 1]
        return points <= Int.max - amount ? (next, amount) : nil
    }

    @discardableResult
    mutating func claimDailyReward(at date: Date = Date(), calendar: Calendar = .current) -> Int {
        guard let reward = dailyReward(at: date, calendar: calendar) else { return 0 }
        dailyLogin = reward.streak
        points += reward.amount
        return reward.amount
    }

    func dailyChallengeCurrentStreak(at date: Date = Date(), calendar: Calendar = .current) -> Int {
        dailyChallenges.currentCount(at: date, calendar: calendar)
    }

    func hasCompletedDailyChallenge(_ challenge: DailyChallenge) -> Bool {
        completedDailyChallengeIDs.contains(challenge.id)
    }

    func hasCompletedDailyChallenge(on date: Date, calendar: Calendar = .current) -> Bool {
        completedDailyChallengeIDs.contains(DailyCalendar.dayID(for: date, calendar: calendar))
    }

    /// The app calls this only after finishing today's separate daily run.
    @discardableResult
    mutating func completeDailyChallenge(
        _ challenge: DailyChallenge, at date: Date = Date(), calendar: Calendar = .current
    ) -> Int {
        guard points <= Int.max - challenge.reward,
              let next = dailyChallenges.claiming(at: date, calendar: calendar), challenge.id == next.lastDayID,
              completedDailyChallengeIDs.insert(challenge.id).inserted else { return 0 }
        dailyChallenges = next
        points += challenge.reward
        return challenge.reward
    }

    @discardableResult
    mutating func claimMilestone(id: String) -> Int {
        guard let milestone = currentMilestones.first(where: { $0.id == id }),
              milestone.isComplete(in: self), points <= Int.max - milestone.reward,
              claimedMilestoneIDs.insert(id).inserted else { return 0 }
        points += milestone.reward
        if case .legacyBallCollector = milestone { pendingLegacySkinMilestoneReward = false }
        return milestone.reward
    }

    /// Call only from the ad provider's earned-reward callback, never on dismissal.
    @discardableResult
    mutating func claimAdBonus(level: MazeLevel) -> Int {
        let key = completionKey(for: level)
        guard points <= Int.max - 50, rewardedLevelKeys.contains(key), bonusLevelKeys.insert(key).inserted else { return 0 }
        points += 50
        return 50
    }

    /// Catalog lookup prevents a caller from substituting a discounted skin value.
    @discardableResult
    mutating func purchaseSkin(_ skin: BallSkin) -> Bool {
        guard let item = BallSkin.catalog.first(where: { $0.id == skin.id }) else { return false }
        if !ownedSkinIDs.contains(item.id) {
            guard points >= item.price else { return false }
            points -= item.price
            ownedSkinIDs.append(item.id)
        }
        selectedSkinID = item.id
        return true
    }

    @discardableResult
    mutating func selectSkin(id: String) -> Bool {
        guard ownedSkinIDs.contains(id), BallSkin.catalog.contains(where: { $0.id == id }) else { return false }
        selectedSkinID = id
        return true
    }

    private func completionKey(for level: MazeLevel) -> String {
        completionKey(number: level.number, mode: level.mode)
    }

    private func completionKey(number: Int, mode: GameMode) -> String {
        "\(mode.rawValue):\(number)"
    }
}
