import SwiftUI

struct SkinCard: View {
    let skin: BallSkin
    @EnvironmentObject private var store: GameStore
    @State private var showingUnlock = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    private enum Availability: Equatable {
        case equipped, owned, unlock, locked(missing: Int)
    }

    private var availability: Availability {
        let progress = store.progress
        if progress.ownedSkinIDs.contains(skin.id) {
            return progress.selectedSkinID == skin.id ? .equipped : .owned
        }
        let missing = skin.price - max(0, progress.points)
        return missing > 0 ? .locked(missing: missing) : .unlock
    }

    var body: some View {
        let state = availability
        let selected = state == .equipped
        let details = action(for: state)
        Button { details.action?() } label: {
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
                    status(state)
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
        .disabled(details.action == nil)
        .accessibilityLabel("\(skin.name), \(skin.rarity.name), \(details.label)")
        .accessibilityHint(details.hint)
        .accessibilityIdentifier("skin_\(skin.id)")
        .alert("Unlock ball?", isPresented: $showingUnlock) {
            Button("Unlock \(skin.name) for \(skin.price.formatted()) coins") { store.selectSkin(skin) }
                .disabled(store.progress.points < skin.price)
                .accessibilityIdentifier("confirmSkinUnlock")
            Button("Cancel", role: .cancel) {}
                .accessibilityIdentifier("cancelSkinUnlock")
        } message: {
            Text("Spend \(skin.price.formatted()) coins to unlock and equip \(skin.name), a \(skin.rarity.name.lowercased()) ball.")
        }
    }

    @ViewBuilder
    private func status(_ state: Availability) -> some View {
        switch state {
        case .owned, .equipped:
            Image(systemName: state == .equipped ? "checkmark.circle.fill" : "circle")
                .font(.body).foregroundStyle(Palette.violet)
            Text(state == .equipped ? "Equipped" : "Equip")
                .font(.caption.bold()).foregroundStyle(Palette.ink)
        case .unlock:
            CoinBadge(amount: skin.price)
            Text("Unlock").font(.caption.bold()).foregroundStyle(Palette.cyan)
        case let .locked(missing):
            CoinBadge(amount: skin.price)
            HStack(spacing: 4) {
                Image(systemName: "lock.fill")
                Text(store.progress.points > 0 ? "\(missing.formatted()) more" : "Locked")
            }
            .font(.caption.weight(.medium)).foregroundStyle(Palette.ink.opacity(0.8))
        }
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 28, style: .continuous) }
    private var previewSize: CGFloat { horizontalSizeClass == .regular ? 112 : 82 }
    private var isRow: Bool { dynamicTypeSize > .large && !dynamicTypeSize.isAccessibilitySize }

    private var cardLayout: AnyLayout {
        isRow ? AnyLayout(HStackLayout(spacing: 16)) : AnyLayout(VStackLayout(spacing: 4))
    }

    private func action(for state: Availability) -> (label: String, hint: String, action: (() -> Void)?) {
        let equip = { store.selectSkin(skin) }
        let offer = "unlock for \(skin.price.formatted()) coins"
        return switch state {
        case .equipped: ("equipped", "This ball is equipped", equip)
        case .owned: ("owned, tap to equip", "Equip this ball for free", equip)
        case .unlock: (offer, "Shows confirmation before spending coins", { showingUnlock = true })
        case let .locked(missing):
            ("\(offer), \(missing.formatted()) more coins needed", "Earn coins by finishing levels or claiming challenges", nil)
        }
    }
}
