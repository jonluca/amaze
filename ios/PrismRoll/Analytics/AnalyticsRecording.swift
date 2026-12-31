@MainActor
protocol AnalyticsRecording {
    func record(_ name: String, parameters: [String: AnalyticsValue])
    func recordAdRevenue(value: Double, currency: String, precision: Int, format: PaidAdFormat, occurredAt: ContinuousClock.Instant)
}
