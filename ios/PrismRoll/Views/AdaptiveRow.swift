import SwiftUI

/// Keep controls in reading order when large text needs a vertical layout.
struct AdaptiveRow<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var size
    var threshold: DynamicTypeSize = .xxLarge
    var horizontal: CGFloat? = 12
    var vertical: CGFloat = 12
    @ViewBuilder let content: Content

    var body: some View {
        let layout = size >= threshold
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: vertical))
            : AnyLayout(HStackLayout(spacing: horizontal))
        layout { content }
    }
}
