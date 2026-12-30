# Game Center Duel

Duel uses GameKit peer networking. The current app has no matchmaking button. To connect a Duel screen, use the existing `GameCenterService` for sign-in. Call `findMatch()` after authentication to present Apple's two-player matchmaker and register for accepted invitations. Display `status` for sign-in or connection failures.

Set `onStart` before matchmaking. Its seed and match ID identify a separate, unsaved race on `MazeLevel.generate(number: seed, mode: .endless)`. Call `sendProgress(painted:total:moves:)` at the start and after each move. Send the final progress update before calling `submitCompletion()`. Observe `didWin` for the result. Keep solo progress, rewards and saved games separate.

Call `cancel()` when leaving Duel or entering the background. An interrupted match ends without a win. The connection stays open after a result for reliable delivery. `DuelHandshake.version` sets both the matchmaking group and wire version. Bump it for incompatible generator or protocol changes. Both peers must exchange compatible hello messages before setup.

The lexicographically first Game Center player ID is the host. The host proposes a random seed and UUID, waits for the other peer's readiness, and starts both copies of the maze. The host resolves the first completion it processes and sends that result reliably. Inputs are bounded, tied to the actual GameKit sender and current match, and progress must be monotonic with matching cell counts. This is a casual race. The host can influence results, and network latency affects close finishes.

Before release, enable Game Center for the bundle ID and App Store Connect app, sign the matching entitlement, and test with two distinct authenticated accounts on two devices. Validate invites, automatching, same board, completion, simultaneous finish, disconnect, and background cancellation. Two-account networking is **not verified** by a simulator build or a single-account authentication attempt.
