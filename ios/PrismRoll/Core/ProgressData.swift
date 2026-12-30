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
        var bestMoves: Int
        var hasOptimalCompletion: Bool
        var board: RecordedBoard?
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

    private enum CodingKeys: String, CodingKey {
        case points, endlessLevel, challengeLevel, timedLevel, ownedSkinIDs, selectedSkinID
        case hapticsEnabled, soundEnabled, completedLevels, claimedMilestoneIDs
        case perfectFeedbackEnabled, directionButtonsEnabled, tutorialDismissed
        case rewardedLevelKeys, bonusLevelKeys, collectedCoinKeys, collectedCoinCounts, completedDailyChallengeIDs
        case levelRecords
        case receivedCoinTransactionIDs, pendingLegacySkinMilestoneReward
        case dailyLogin, dailyChallenges
    }

    init() {}

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        points = try values.decodeIfPresent(Int.self, forKey: .points) ?? 0
        endlessLevel = try values.decodeIfPresent(Int.self, forKey: .endlessLevel) ?? 1
        challengeLevel = try values.decodeIfPresent(Int.self, forKey: .challengeLevel) ?? 1
        timedLevel = try values.decodeIfPresent(Int.self, forKey: .timedLevel) ?? 1
        ownedSkinIDs = try values.decodeIfPresent([String].self, forKey: .ownedSkinIDs) ?? ["coral"]
        selectedSkinID = try values.decodeIfPresent(String.self, forKey: .selectedSkinID) ?? "coral"
        hapticsEnabled = try values.decodeIfPresent(Bool.self, forKey: .hapticsEnabled) ?? true
        soundEnabled = try values.decodeIfPresent(Bool.self, forKey: .soundEnabled) ?? true
        perfectFeedbackEnabled = try values.decodeIfPresent(Bool.self, forKey: .perfectFeedbackEnabled) ?? true
        directionButtonsEnabled = try values.decodeIfPresent(Bool.self, forKey: .directionButtonsEnabled) ?? false
        tutorialDismissed = try values.decodeIfPresent(Bool.self, forKey: .tutorialDismissed) ?? false
        rewardedLevelKeys = try values.decodeIfPresent(Set<String>.self, forKey: .rewardedLevelKeys) ?? []
        levelRecords = try values.decodeIfPresent([String: LevelRecord].self, forKey: .levelRecords) ?? [:]
        bonusLevelKeys = try values.decodeIfPresent(Set<String>.self, forKey: .bonusLevelKeys) ?? []
        completedLevels = try values.decodeIfPresent(Int.self, forKey: .completedLevels) ?? rewardedLevelKeys.count
        claimedMilestoneIDs = try values.decodeIfPresent(Set<String>.self, forKey: .claimedMilestoneIDs) ?? []
        receivedCoinTransactionIDs = try values.decodeIfPresent(Set<String>.self, forKey: .receivedCoinTransactionIDs) ?? []
        pendingLegacySkinMilestoneReward = try values.decodeIfPresent(Bool.self, forKey: .pendingLegacySkinMilestoneReward)
            ?? (Set(ownedSkinIDs).count >= 4 && !claimedMilestoneIDs.contains("skin-collector"))
        collectedCoinKeys = try values.decodeIfPresent(Set<String>.self, forKey: .collectedCoinKeys) ?? []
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
        completedDailyChallengeIDs = try values.decodeIfPresent(Set<String>.self, forKey: .completedDailyChallengeIDs) ?? []
        dailyLogin = try values.decodeIfPresent(DailyStreak.self, forKey: .dailyLogin) ?? DailyStreak()
        dailyChallenges = try values.decodeIfPresent(DailyStreak.self, forKey: .dailyChallenges) ?? DailyStreak()
    }

    static let dailyRewards = [25, 30, 35, 40, 45, 50, 55]

    var dailyStreak: Int { dailyLogin.count }
    var lastDailyRewardDate: Date? { dailyLogin.lastClaimedAt }
    var dailyChallengeStreak: Int { dailyChallenges.count }

    var currentMilestones: [MilestoneChallenge] {
        var milestones = MilestoneChallenge.current(in: self)
        if pendingLegacySkinMilestoneReward && !claimedMilestoneIDs.contains("skin-collector") {
            milestones.append(.legacyBallCollector)
        }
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

    /// Shared scores must describe the exact geometry included in the link.
    func bestMoves(for level: MazeLevel) -> Int? {
        guard level.mode != .timed, let board = RecordedBoard(level),
              let record = levelRecords[completionKey(for: level)], record.board == board else { return nil }
        return record.bestMoves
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

    /// A proof belongs to its exact board, including the starting position.
    func optimalMoves(for level: MazeLevel) -> Int? {
        guard hasCompleted(level), let board = RecordedBoard(level),
              let record = levelRecords[completionKey(for: level)],
              record.hasOptimalCompletion, record.board == board else { return nil }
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
        var record = levelRecords[key].flatMap { $0.board == board ? $0 : nil }
            ?? LevelRecord(bestMoves: run.moves, hasOptimalCompletion: false, board: board)
        if optimality == .optimal {
            record.bestMoves = run.moves
        } else if !record.hasOptimalCompletion {
            record.bestMoves = min(record.bestMoves, run.moves)
        }
        record.hasOptimalCompletion = record.hasOptimalCompletion || optimality == .optimal
        levelRecords[key] = record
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
        if completedLevels < Int.max { completedLevels += 1 }
        unlockNextLevel(after: level)
        let award = points > Int.max - 50 ? Int.max - points : 50
        points += award
        return award
    }

    func unlockedLevel(in mode: GameMode) -> Int {
        switch mode {
        case .endless: endlessLevel
        case .challenge: challengeLevel
        case .timed: timedLevel
        }
    }

    mutating func unlockNextLevel(after level: MazeLevel) {
        let nextLevel = level.number == Int.max ? Int.max : level.number + 1
        switch level.mode {
        case .endless: endlessLevel = max(endlessLevel, nextLevel)
        case .challenge: challengeLevel = max(challengeLevel, nextLevel)
        case .timed: timedLevel = max(timedLevel, nextLevel)
        }
    }

    /// Legacy saves can include stage or malformed keys. Only canonical positive
    /// level IDs count towards the journey, milestones and Game Center.
    private func completionKeys(in mode: GameMode) -> some Sequence<String> {
        let prefix = "\(mode.rawValue):"
        return rewardedLevelKeys.lazy.filter { key in
            guard key.hasPrefix(prefix) else { return false }
            let suffix = key.dropFirst(prefix.count)
            guard let number = Int(suffix) else { return false }
            return number > 0 && suffix == String(number)
        }
    }

    func completedLevelCount(in mode: GameMode) -> Int {
        completionKeys(in: mode).reduce(0) { count, _ in count + 1 }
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
        dailyReward(for: dailyLogin.nextCount(at: date, calendar: calendar))
    }

    private func dailyReward(for streak: Int?) -> Int {
        guard let streak, streak > 0 else { return 0 }
        let award = Self.dailyRewards[min(streak, Self.dailyRewards.count) - 1]
        return points <= Int.max - award ? award : 0
    }

    @discardableResult
    mutating func claimDailyReward(at date: Date = Date(), calendar: Calendar = .current) -> Int {
        var updated = dailyLogin
        let award = dailyReward(for: updated.claim(at: date, calendar: calendar))
        guard award > 0 else { return 0 }
        dailyLogin = updated
        points += award
        return award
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
        guard points <= Int.max - challenge.reward, challenge.id == DailyCalendar.dayID(for: date, calendar: calendar),
              !completedDailyChallengeIDs.contains(challenge.id),
              dailyChallenges.claim(at: date, calendar: calendar) != nil else { return 0 }
        completedDailyChallengeIDs.insert(challenge.id)
        points += challenge.reward
        return challenge.reward
    }

    @discardableResult
    mutating func claimMilestone(id: String) -> Int {
        guard !claimedMilestoneIDs.contains(id),
              let milestone = currentMilestones.first(where: { $0.id == id }),
              milestone.isComplete(in: self) else { return 0 }
        let balance = points.addingReportingOverflow(milestone.reward)
        guard !balance.overflow else { return 0 }
        claimedMilestoneIDs.insert(id)
        points = balance.partialValue
        if id == "skin-collector" { pendingLegacySkinMilestoneReward = false }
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
        if ownedSkinIDs.contains(item.id) {
            selectedSkinID = item.id
            return true
        }
        guard points >= item.price else { return false }
        points -= item.price
        ownedSkinIDs.append(item.id)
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
