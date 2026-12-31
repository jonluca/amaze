import UIKit

@MainActor
enum BallTrailTexture {
    /// Each row contains two motifs followed by their directional wake.
    enum Sprite: Int, CaseIterable {
        case first, second, wake
    }

    private static let atlas = UIImage(named: "BallTrails")?.cgImage
    private static let side = 96

    static func make(for style: BallTrailStyle) -> [UIImage] {
        let y = style.profile.row * side
        return Sprite.allCases.map { sprite in
            let rect = CGRect(x: sprite.rawValue * side, y: y, width: side, height: side)
            guard let image = atlas?.cropping(to: rect) else {
                preconditionFailure("Missing trail artwork for \(style.rawValue) in BallTrails.png")
            }
            return UIImage(cgImage: image)
        }
    }
}
