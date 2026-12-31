import CoreHaptics

enum MazeHapticPatterns {
    static let rollingDuration: TimeInterval = 0.24
    static let completionDuration: TimeInterval = 0.30

    private static func parameters(intensity: Float, sharpness: Float) -> [CHHapticEventParameter] {
        [CHHapticEventParameter(parameterID: .hapticIntensity, value: intensity),
         CHHapticEventParameter(parameterID: .hapticSharpness, value: sharpness)]
    }

    static func rolling() throws -> CHHapticPattern {
        let vibration = CHHapticEvent(eventType: .hapticContinuous,
                                      parameters: parameters(intensity: 0.90, sharpness: 0.30),
                                      relativeTime: 0, duration: rollingDuration)
        return try CHHapticPattern(events: [vibration], parameters: [])
    }

    static func completion() throws -> CHHapticPattern {
        let pulses = (0..<4).map { index in
            CHHapticEvent(eventType: .hapticTransient,
                          parameters: parameters(intensity: 0.30 + Float(index) * 0.17, sharpness: 0.25 + Float(index) * 0.16),
                          relativeTime: Double(index) * completionDuration / 3)
        }
        return try CHHapticPattern(events: pulses, parameters: [])
    }
}
