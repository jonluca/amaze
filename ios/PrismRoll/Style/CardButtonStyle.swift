import SwiftUI

/// Locked cards already communicate availability with a lock or claim status.
/// Leave artwork and prices at full contrast even when the action is disabled.
struct CardButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.72 : 1)
    }
}
