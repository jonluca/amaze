import SwiftUI

struct CoinBadge: View {
    let amount: Int
    var compactDisplay = false
    @ScaledMetric(relativeTo: .subheadline) private var diameter: CGFloat = 18

    var body: some View {
        HStack(spacing: 5) {
            Self.coin(diameter: diameter)
            Text(compactDisplay ? amount.formatted(.number.notation(.compactName)) : amount.formatted())
                .monospacedDigit()
        }
        .font(.system(.subheadline, design: .rounded, weight: .bold))
        .foregroundStyle(Palette.ink)
        .fixedSize(horizontal: true, vertical: false)
    }

    static func coin(diameter: CGFloat) -> some View {
        Circle()
            .fill(LinearGradient(colors: [Color(hex: "FFF2AA"), Palette.gold, Color(hex: "F89C35")],
                                 startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay {
                Circle().strokeBorder(.white.opacity(0.55), lineWidth: 1)
                Image(systemName: "star.fill")
                    .resizable().scaledToFit()
                    .foregroundStyle(Color(hex: "AB5B17"))
                    .padding(diameter * 0.22)
            }
            .frame(width: diameter, height: diameter)
            .accessibilityHidden(true)
    }
}
