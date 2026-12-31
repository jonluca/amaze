import SwiftUI
import Combine
import StoreKit

struct RootView: View {
    private let analytics = AnalyticsService.shared
    @EnvironmentObject private var store: GameStore
    @EnvironmentObject private var ads: AdService
    @EnvironmentObject private var duel: DuelService
    @EnvironmentObject private var gameCenter: GameCenterService
    @EnvironmentObject private var gameActivities: GameCenterActivityCoordinator
    @EnvironmentObject private var purchases: PurchaseService
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.requestReview) private var requestReview
    @State private var reviewPrompts = ReviewPromptStore()
    @State private var sharedChallenge: SharedChallenge?
    @State private var pendingSharedChallenge: SharedChallenge?
    private enum Tab: String { case play, challenges, collection, levels }
    private enum Sheet: String, Identifiable {
        case settings, coinShop = "coin_shop"
        var id: Self { self }
    }
    private enum Advance: Equatable { case settled(UUID), advertising(UUID), ready(UUID) }

    @State private var tab = Tab.play
    @State private var sheet: Sheet?
    @State private var sheetPresented = false
    @State private var gameCenterOpen = false
    @State private var challengeShareOpen = false
    @State private var restartRunID: UUID?
    @State private var advance: Advance?

    private var tabsWithGameplayInput: some View {
        TabView(selection: $tab) {
            navigationPage("Prism Roll", isPlay: true) {
                PlayView(isActive: playSceneActive, onRestart: requestRestart,
                         onCompletionReady: completedLevel, onReady: store.setPresentationReady)
                .alert(store.isTimeRush ? "Restart this round?" : "Restart this level?", isPresented: isPresent($restartRunID), presenting: restartRunID) { runID in
                    Button(store.isTimeRush ? "Restart round" : "Restart level", role: .destructive) {
                        guard runID == store.runID else { return }
                        store.replay()
                    }
                    .accessibilityIdentifier("confirmRestart")
                    Button("Keep playing", role: .cancel) {}
                        .accessibilityIdentifier("cancelRestart")
                } message: { _ in
                    Text(store.isTimeRush
                         ? "Restarting returns to maze 1 of \(store.timeRushMazeCount) and resets the round timer, including extra time. Earned coins are kept."
                         : "Restarting clears this run's paint and extra time or moves. Earned coins are kept.")
                }
            }
                .tabItem { Label("Play", systemImage: "square.grid.3x3.fill").accessibilityIdentifier("tab_play") }
                .tag(Tab.play)
            navigationPage("Challenges") {
                ChallengesView(onSharePresentationChanged: setChallengeSharing, onShowGameCenter: openGameCenter) { tab = .play }
                    .navigationDestination(isPresented: $gameCenterOpen) { GameCenterView() }
            }
                .tabItem { Label("Challenges", systemImage: "trophy.fill").accessibilityIdentifier("tab_challenges") }
                .tag(Tab.challenges)
            navigationPage("Collection") { CollectionView { sheet = .coinShop } }
                .tabItem { Label("Collection", systemImage: "circle.hexagongrid.fill").accessibilityIdentifier("tab_collection") }
                .tag(Tab.collection)
            navigationPage("Levels") { JourneyView(onSharePresentationChanged: setChallengeSharing) { tab = .play } }
                .tabItem { Label("Levels", systemImage: "square.grid.2x2.fill").accessibilityIdentifier("tab_journey") }
                .tag(Tab.levels)
        }
        .tint(Palette.violet)
        .gameplaySwipes(
            enabled: playSceneActive && store.presentationReady && store.acceptsGameplayInput
                && !(store.isDuel && duel.didWin != nil),
            sessionID: store.inputID,
            onSwipe: store.move
        )
    }

    private var contentWithPresentations: some View {
        tabsWithGameplayInput
        .sheet(item: $sheet, onDismiss: { sheetPresented = false }) { page in
            Group {
                switch page {
                case .settings: SettingsView(onShowGameCenter: openGameCenter)
                case .coinShop: CoinShopView()
                }
            }
            .onAppear { sheetPresented = true }
        }
        .fullScreenCover(item: $gameCenter.presentation, onDismiss: gameCenter.presentationDidDismiss) {
            GameCenterControllerView(presentation: $0).ignoresSafeArea()
        }
        .fullScreenCover(item: $sharedChallenge, onDismiss: { syncModalState(); prepareAds() }) { challenge in
            SharedChallengeView(challenge: challenge).id(challenge.id)
        }
        .onOpenURL(perform: receiveChallenge)
        .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
            if let url = activity.webpageURL { receiveChallenge(url) }
        }
        .alert("Prism Roll", isPresented: isPresent($store.notice)) {
            Button("Got it", role: .cancel) { store.notice = nil }
        } message: { Text(store.notice ?? "") }
    }

    private var contentWithLifecycle: some View {
        contentWithPresentations
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            store.refreshDaily()
        }
        .task(id: store.clockRunning) {
            while store.clockRunning {
                do { try await Task.sleep(for: .milliseconds(100)) }
                catch { return }
                store.tick()
            }
        }
        .onAppear {
            reviewPrompts.recordEngagement()
            analytics.screen(tab.rawValue)
            store.setPresentationReady(store.presentationReady, for: store.runID)
            store.setActivity(active: scenePhase == .active, visible: tab == .play)
            gameCenter.observe(store.gameCenterProgress)
            gameActivities.setAuthenticated(gameCenter.authenticated)
            gameActivities.start()
            syncModalState()
            gameCenter.start()
            prepareAds()
            duel.onStart = { seed in
                guard scenePhase == .active, !ads.isBusy else {
                    duel.cancel()
                    return
                }
                sheet = nil
                store.notice = nil
                store.openDuel(seed: seed)
                tab = .play
                duel.sendProgress(painted: store.run.painted.count, total: store.run.level.openCells.count, moves: 0)
            }
        }
        .task {
            purchases.configureCoinDelivery { try store.deliverCoinPurchase($0) }
            await purchases.load()
        }
        .onChange(of: scenePhase) { _, phase in
            store.setActivity(active: phase == .active)
            if phase == .active {
                gameCenter.refresh()
                reviewPrompts.recordEngagement()
                syncModalState()
                store.refreshDaily()
                prepareAds()
                Task { await purchases.recoverUnfinishedPurchases() }
            }
            else if phase == .background, duel.isMatching || duel.isPlaying || store.isDuel {
                duel.cancel()
                if store.isDuel { store.endSpecialSession() }
            }
            updateGameCenterPresentationGate()
        }
        .onChange(of: tab) { _, newTab in
            analytics.screen(tab.rawValue)
            store.setActivity(visible: newTab == .play)
            if newTab == .challenges { store.refreshDaily() }
            if newTab != .play, store.isDuel { duel.cancel(); store.endSpecialSession() }
            if newTab != .play { requestReviewAtRest() }
            syncModalState()
        }
        .onChange(of: duel.matchID) { _, id in
            if id == nil, store.isDuel {
                let message = duel.status
                store.endSpecialSession()
                store.notice = message
            }
        }
    }

    private var contentWithModalChanges: some View {
        contentWithLifecycle
        .onChange(of: modalPresented) { _, _ in syncModalState() }
        .onChange(of: gameCenter.authenticated) { _, authenticated in
            gameActivities.setAuthenticated(authenticated)
        }
        .onChange(of: store.gameCenterProgress) { _, progress in gameCenter.observe(progress) }
        .onChange(of: gameActivities.pendingDestination) { _, _ in syncModalState() }
        .onChange(of: store.mode) { _, _ in syncModalState() }
        .onChange(of: store.session) { _, _ in syncModalState() }
        .onChange(of: store.isFailed) { _, failed in
            if failed { gameActivities.finish() }
        }
        .onChange(of: sheet) { _, page in analytics.screen(page?.rawValue ?? tab.rawValue) }
        .onChange(of: sharedChallenge) { _, challenge in
            analytics.screen(challenge == nil ? tab.rawValue : "shared_challenge")
        }
        .onChange(of: store.isRewardPending) { _, _ in syncModalState() }
    }

    var body: some View {
        contentWithModalChanges
        .onChange(of: playSceneActive) { _, active in
            gameActivities.setPlaying(active)
            if active { advanceCompletedLevelIfReady() }
        }
        .onChange(of: store.presentationReady) { _, ready in
            if ready { advanceCompletedLevelIfReady() }
        }
        .onChange(of: store.runID) { _, id in
            restartRunID = nil
            if advance != .settled(id) { advance = nil }
            updateGameCenterPresentationGate()
        }
        .onChange(of: store.progress.soundEnabled) { _, enabled in ads.setSoundEnabled(enabled) }
        .onChange(of: purchases.removesAds) { _, removed in ads.interstitialsDisabled = removed }
        .onChange(of: store.run.moves) { _, _ in
            updateGameCenterPresentationGate()
            if store.isDuel {
                duel.sendProgress(painted: store.run.painted.count, total: store.run.level.openCells.count, moves: store.run.moves)
                if store.run.isComplete { duel.submitCompletion() }
            }
        }
    }

    private func isPresent<Value>(_ value: Binding<Value?>) -> Binding<Bool> {
        Binding(get: { value.wrappedValue != nil }, set: { if !$0 { value.wrappedValue = nil } })
    }

    private var playSceneActive: Bool { tab == .play && scenePhase == .active && !modalPresented }

    private var modalPresented: Bool {
        sheet != nil || sheetPresented || restartRunID != nil
            || challengeShareOpen || sharedChallenge != nil || gameCenterIsPresenting || duel.isMatching
            || ads.isBusy || store.notice != nil
    }

    private var gameCenterIsPresenting: Bool {
        gameCenter.presentation != nil || gameCenter.presentationAwaitingDismissal
    }

    private var isUITesting: Bool {
#if DEBUG
        ProcessInfo.processInfo.arguments.contains("--uitesting")
#else
        false
#endif
    }

    private func requestRestart() {
        if store.run.moves > 0 || store.run.extraMovesGranted > 0
            || (store.isTimeRush && store.timeRushMazeNumber > 1)
            || (store.clock?.remainingSeconds ?? 0) > (store.run.level.timeLimit ?? 0) {
            restartRunID = store.runID
        } else {
            store.replay()
        }
    }

    private func completedLevel(_ runID: UUID) {
        guard store.runID == runID, store.run.isComplete, !store.isDuel else { return }
        if store.hasEnded { gameActivities.finish() }
        advance = .settled(runID)
        advanceCompletedLevelIfReady()
    }

    private func advanceCompletedLevelIfReady() {
        let id = store.runID
        guard store.run.isComplete, !store.isDuel, playSceneActive, store.presentationReady,
              !store.isRewardPending, advance == .settled(id) || advance == .ready(id) else { return }
        if store.advanceTimeRushMaze(after: id) { return }
        guard store.hasEnded else { return }
        if store.isDaily || advance == .ready(id) {
            store.advanceCompletedLevel(for: id)
            return
        }
        advance = .advertising(id)
        ads.presentInterstitial {
            guard advance == .advertising(id) else { return }
            advance = .ready(id)
            syncModalState()
            advanceCompletedLevelIfReady()
        }
    }

    private func syncModalState() {
        presentPendingChallengeIfReady()
        launchPendingGameActivityIfReady()
        updateGameCenterPresentationGate()
        store.setActivity(modal: modalPresented)
        gameActivities.setPlaying(playSceneActive)
        gameActivities.setContext(store.session, mode: store.mode)
    }

    private func openGameCenter() {
        sheet = nil
        tab = .challenges
        gameCenterOpen = true
    }

    private var canPresentOutsideGameplay: Bool {
        scenePhase == .active && !modalPresented && !store.isDuel && !store.isRewardPending
    }

    private func updateGameCenterPresentationGate() {
        // A delayed sign-in response waits until the player leaves an active maze.
        gameCenter.setPresentationAllowed(canPresentOutsideGameplay
            && (tab != .play || store.run.moves == 0 || store.hasEnded))
    }

    private func launchPendingGameActivityIfReady() {
        guard let destination = gameActivities.pendingDestination, canPresentOutsideGameplay else { return }
        store.openGameCenterActivity(destination)
        gameCenterOpen = false
        tab = .play
        gameActivities.didLaunchPendingActivity()
    }

    private func setChallengeSharing(_ open: Bool) {
        challengeShareOpen = open
        syncModalState()
    }

    private func receiveChallenge(_ url: URL) {
        do {
            let challenge = try ChallengeLink.decode(url)
            if sharedChallenge != nil { sharedChallenge = challenge }
            else { pendingSharedChallenge = challenge }
            syncModalState()
        } catch {
            store.notice = "This challenge link is invalid or needs a newer version of Prism Roll."
        }
    }

    private func presentPendingChallengeIfReady() {
        guard let pending = pendingSharedChallenge, canPresentOutsideGameplay else { return }
        pendingSharedChallenge = nil
        sharedChallenge = pending
    }

    /// Request at a player-selected pause after sustained progress, never mid-maze.
    private func requestReviewAtRest() {
        guard canPresentOutsideGameplay, !gameCenterOpen, !isUITesting,
              reviewPrompts.consumeRequest(completedLevels: store.progress.completedLevels) else { return }
        analytics.record("review_prompt_requested", parameters: [:])
        requestReview()
    }

    private func prepareAds() {
        guard sharedChallenge == nil, !gameCenterIsPresenting else { return }
        ads.setSoundEnabled(store.progress.soundEnabled)
        ads.interstitialsDisabled = purchases.removesAds
        ads.prepare()
    }

    private func navigationPage<Content: View>(_ title: String, isPlay: Bool = false, @ViewBuilder content: () -> Content) -> some View {
        NavigationStack {
            content()
                .scrollContentBackground(.hidden)
                .background {
                    if !isPlay {
                        MazeBackdrop(theme: store.theme, subdued: true).ignoresSafeArea()
                    }
                }
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    if isPlay && !dynamicTypeSize.isAccessibilitySize {
                        ToolbarItem(placement: .principal) {
                            HStack(spacing: 5) {
                                Image(systemName: "cube.fill")
                                    .symbolRenderingMode(.palette)
                                    .foregroundStyle(Palette.cyan, Palette.violet, Color(hex: "7765E8"))
                                    .accessibilityHidden(true)
                                Text(title)
                                    .font(.system(.headline, design: .rounded, weight: .heavy))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)
                                    .accessibilityAddTraits(.isHeader)
                            }
                            .foregroundStyle(Palette.ink)
                        }
                    }
                    if !dynamicTypeSize.isAccessibilitySize {
                        ToolbarItem(placement: .topBarLeading) {
                            let streak = store.currentStreak
                            Button { tab = .challenges } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: "flame.fill")
                                        .foregroundStyle(Palette.accent.gradient)
                                    Text("\(streak)").monospacedDigit()
                                }
                                .font(.system(.subheadline, design: .rounded, weight: .bold))
                                .foregroundStyle(Palette.ink)
                            }
                            .accessibilityLabel(streak == 1 ? "Daily streak, 1 day" : "Daily streak, \(streak) days")
                            .accessibilityIdentifier("dailyStreak")
                        }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { sheet = .coinShop } label: {
                            CoinBadge(amount: store.progress.points, compactDisplay: true)
                                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        }
                        .accessibilityLabel("\(store.progress.points) coins")
                        .accessibilityHint("Opens the coin shop")
                        .accessibilityIdentifier("pointsBalance")
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { sheet = .settings } label: {
                            Label("Settings", systemImage: "gearshape")
                                .foregroundStyle(Palette.ink)
                        }
                        .accessibilityLabel("Settings")
                    }
                }
        }
    }
}
