import SwiftUI
import UIKit

struct ChallengeShareSheet: UIViewControllerRepresentable {
    let challenge: SharedChallenge

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let text = challenge.senderMoves.map { "I painted \(challenge.title) in \($0) moves in Prism Roll. Can you match my score?" }
            ?? "Try \(challenge.title) in Prism Roll. Paint every path!"
        let renderer = ImageRenderer(content: ChallengeShareCard(challenge: challenge))
        renderer.scale = 1
        let items: [Any?] = [text, renderer.uiImage, challenge.url]
        let controller = UIActivityViewController(activityItems: items.compactMap { $0 }, applicationActivities: nil)
        controller.completionWithItemsHandler = { _, completed, _, _ in
            guard completed else { return }
            DispatchQueue.main.async {
                AnalyticsService.shared.record("share", parameters: ["content_type": .text("maze_challenge"), "method": .text("system_sheet")])
            }
        }
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
