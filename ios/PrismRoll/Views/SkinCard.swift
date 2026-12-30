import SwiftUI

struct SkinCard: View {
    let skin: BallSkin
    let owned: Bool
    let selected: Bool
    let coinBalance: Int
    let action: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    var body: some View {
        Button(action: action) {
            cardLayout {
                BallSceneView(skin: skin)
                    .allowsHitTesting(false)
                    .frame(width: previewSize, height: previewSize)
                    .background {
                        let radius = previewSize * 0.62
                        RadialGradient(colors: [Color(hex: skin.accentHex).opacity(0.32), .clear],
                                       center: .center, startRadius: 0, endRadius: radius)
                            .frame(width: radius * 2, height: radius * 2)
                    }
                    .accessibilityHidden(true)
                VStack(alignment: isRow ? .leading : .center, spacing: 5) {
                    Text(skin.name)
                        .font(.system(dynamicTypeSize > .large ? .headline : .subheadline, design: .rounded, weight: .bold))
                        .foregroundStyle(Palette.ink)
                    status
                }
                .multilineTextAlignment(isRow ? .leading : .center)
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 12)
            .padding(.horizontal, dynamicTypeSize > .large ? 14 : 5)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: isRow ? .leading : .center)
            .background(selected ? Palette.violet.opacity(0.2) : Color.clear)
            .background(Palette.paper)
            .clipShape(shape)
            .overlay {
                shape.strokeBorder(selected ? Palette.violet : Color.white.opacity(0.1), lineWidth: selected ? 2 : 1)
            }
            .contentShape(shape)
        }
        .buttonStyle(CardButtonStyle())
        .disabled(!owned && coinsNeeded > 0)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityHint(selected ? "This ball is equipped" : owned ? "Equip this ball for free" : coinsNeeded == 0 ? "Shows confirmation before spending coins" : "Earn coins by finishing levels or claiming challenges")
        .accessibilityIdentifier("skin_\(skin.id)")
    }

    @ViewBuilder
    private var status: some View {
        if owned {
            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                .font(.body).foregroundStyle(Palette.violet)
            Text(selected ? "Equipped" : "Equip")
                .font(.caption.bold()).foregroundStyle(Palette.ink)
        } else {
            CoinBadge(amount: skin.price)
            if coinsNeeded == 0 {
                Text("Unlock").font(.caption.bold()).foregroundStyle(Palette.cyan)
            } else {
                HStack(spacing: 4) {
                    Image(systemName: "lock.fill")
                    Text(coinBalance > 0 ? "\(coinsNeeded.formatted()) more" : "Locked")
                }
                .font(.caption.weight(.medium)).foregroundStyle(Palette.ink.opacity(0.8))
            }
        }
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 28, style: .continuous) }
    private var previewSize: CGFloat { horizontalSizeClass == .regular ? 112 : 82 }
    private var coinsNeeded: Int { max(0, skin.price - max(0, coinBalance)) }
    private var isRow: Bool { dynamicTypeSize > .large && !dynamicTypeSize.isAccessibilitySize }

    private var cardLayout: AnyLayout {
        isRow ? AnyLayout(HStackLayout(spacing: 16)) : AnyLayout(VStackLayout(spacing: 4))
    }

    private var accessibilityLabel: String {
        let name = "\(skin.name), \(skin.rarity.name)"
        if selected { return "\(name), equipped" }
        if owned { return "\(name), owned, tap to equip" }
        let offer = "\(name), unlock for \(skin.price.formatted()) coins"
        return coinsNeeded == 0 ? offer : "\(offer), \(coinsNeeded.formatted()) more coins needed"
    }
}
