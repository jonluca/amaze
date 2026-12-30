import SwiftUI

struct CollectionView: View {
    var onGetCoins: () -> Void = {}
    @EnvironmentObject private var store: GameStore
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var skinToUnlock: BallSkin?
    @State private var selectedRarity: BallRarity?

    var body: some View {
        List {
            Section {
                worldPicker
            }
            .listRowBackground(LinearGradient(colors: [Color(hex: store.theme.previewHex).opacity(0.24), Palette.paper],
                                               startPoint: .topLeading, endPoint: .bottomTrailing))

            Section {
                collectionControls
                    .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                    .listRowBackground(Palette.paper)
            } header: {
                headerLayout {
                    Text("Balls").font(.system(.title2, design: .rounded, weight: .bold))
                        .foregroundStyle(Palette.ink)
                    if !dynamicTypeSize.isAccessibilitySize { Spacer() }
                    Text("\(ownedCount) of \(BallSkin.catalog.count) owned")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(Palette.cyan)
                }
                .textCase(nil)
            } footer: {
                Text("Earn 50 coins for each new level.")
            }

            ForEach(visibleRarities) { rarity in
                raritySection(rarity)
            }
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(14)
        .contentMargins(.top, 12, for: .scrollContent)
        .alert("Unlock ball?", isPresented: Binding(
            get: { skinToUnlock != nil },
            set: { if !$0 { skinToUnlock = nil } }
        ), presenting: skinToUnlock) { skin in
            Button("Unlock \(skin.name) for \(skin.price.formatted()) coins") {
                store.selectSkin(skin)
            }
            .disabled(store.progress.points < skin.price)
            .accessibilityIdentifier("confirmSkinUnlock")
            Button("Cancel", role: .cancel) { }
                .accessibilityIdentifier("cancelSkinUnlock")
        } message: { skin in
            Text("Spend \(skin.price.formatted()) coins to unlock and equip \(skin.name), a \(skin.rarity.name.lowercased()) ball.")
        }
    }

    private static let skinsByRarity = Dictionary(grouping: BallSkin.catalog, by: \.rarity)

    private var worldPicker: some View {
        Picker(selection: $store.theme) {
            ForEach(BoardTheme.allCases) { theme in
                Text(theme.name)
                    .tag(theme)
                    .accessibilityIdentifier("theme_\(theme.id)")
            }
        } label: {
            HStack(spacing: 12) {
                if !dynamicTypeSize.isAccessibilitySize {
                    Image(systemName: "square.3.layers.3d")
                        .font(.system(size: 36, weight: .semibold))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(Color(hex: store.theme.topHex), Color(hex: store.theme.edgeHex), Color(hex: store.theme.previewHex))
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text("World").font(.system(.headline, design: .rounded, weight: .bold))
                    Text(store.theme.subtitle)
                        .font(.caption).foregroundStyle(Palette.ink.opacity(0.8))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .pickerStyle(.navigationLink)
        .accessibilityIdentifier("worldPicker")
    }

    private var collectionControls: some View {
        headerLayout {
            Picker("Rarity", selection: $selectedRarity) {
                Text("All rarities").tag(nil as BallRarity?)
                ForEach(BallRarity.allCases) { rarity in
                    Label(rarity.name, systemImage: rarity.symbol).tag(Optional(rarity))
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .accessibilityIdentifier("rarityPicker")
            if !dynamicTypeSize.isAccessibilitySize { Spacer() }
            Button(action: onGetCoins) {
                Label("Get coins", systemImage: "plus.circle.fill")
                    .frame(minHeight: 44)
            }
            .buttonStyle(.borderless)
            .foregroundStyle(Palette.gold)
            .accessibilityIdentifier("collectionGetCoins")
        }
        .font(.system(.subheadline, design: .rounded, weight: .semibold))
    }

    private func raritySection(_ rarity: BallRarity) -> some View {
        let skins = Self.skinsByRarity[rarity, default: []]
        let count = skins.lazy.filter { store.progress.ownedSkinIDs.contains($0.id) }.count
        return Section {
            if dynamicTypeSize > .large {
                ForEach(skins) { skin in
                    skinCard(skin)
                        .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                }
            } else {
                HStack(spacing: 8) {
                    ForEach(skins) { skin in skinCard(skin) }
                }
                .fixedSize(horizontal: false, vertical: true)
                .listRowInsets(EdgeInsets())
            }
        } header: {
            headerLayout {
                Label(rarity.name, systemImage: rarity.symbol)
                    .font(.system(.headline, design: .rounded, weight: .bold))
                    .foregroundStyle(Color(hex: rarity.hex))
                if !dynamicTypeSize.isAccessibilitySize { Spacer() }
                Text("\(count) of \(skins.count) owned").font(.subheadline)
            }
            .textCase(nil)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("rarity_\(rarity.id)")
        } footer: {
            if rarity == visibleRarities.last {
                Text("Unlocking a ball equips it immediately. Switch between owned balls for free.")
            }
        }
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
    }

    private func skinCard(_ skin: BallSkin) -> some View {
        let owned = store.progress.ownedSkinIDs.contains(skin.id)
        return SkinCard(skin: skin, owned: owned, selected: store.progress.selectedSkinID == skin.id,
                        coinBalance: store.progress.points) {
            if owned {
                store.selectSkin(skin)
            } else if store.progress.points >= skin.price {
                skinToUnlock = skin
            }
        }
    }

    private var visibleRarities: [BallRarity] {
        selectedRarity.map { [$0] } ?? BallRarity.allCases
    }

    private var headerLayout: AnyLayout {
        dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout())
    }

    private var ownedCount: Int {
        BallSkin.catalog.lazy.filter { store.progress.ownedSkinIDs.contains($0.id) }.count
    }
}
