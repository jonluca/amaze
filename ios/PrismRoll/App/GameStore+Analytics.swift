extension GameStore {
    /// Events describe accepted play. Saved boards produce a resume event on their
    /// next valid move; opening a screen alone does not count as starting a level.
    var gameplayAnalyticsParameters: [String: AnalyticsValue] {
        var parameters: [String: AnalyticsValue] = [
            "game_mode": .text(run.level.mode.rawValue),
            "level": .count(run.level.number),
            "play_context": .text(session.rawValue),
            "moves": .count(run.moves)
        ]
        if isTimeRush { parameters["stage_index"] = .count(timeRushMazeNumber) }
        return parameters
    }

    func recordGameplayEvent(_ name: String, parameters: [String: AnalyticsValue] = [:]) {
        analytics.record(name, parameters: gameplayAnalyticsParameters.merging(parameters) { _, value in value })
    }

    func recordBoardInteraction(previousMoves: Int) {
        guard !analyticsBoardHasMoved else { return }
        analyticsBoardHasMoved = true
        if previousMoves > 0 { return recordGameplayEvent("level_resumed") }
        if isTimeRush {
            recordGameplayEvent("time_rush_maze_started")
            guard timeRushMazeNumber == 1 else { return }
        }
        recordGameplayEvent("level_start")
    }

    func recordCurrencyEarned(_ amount: Int, source: String, parameters: [String: AnalyticsValue] = [:]) {
        guard amount > 0 else { return }
        analytics.record("earn_virtual_currency", parameters: parameters.merging([
            "virtual_currency_name": .text("coins"), "value": .count(amount), "source": .text(source)
        ]) { _, value in value })
    }
}
