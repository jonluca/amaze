import SwiftUI

/// A still sky keeps the open maze silhouette clear without adding a second
/// animation loop. List screens use the same world colors at lower intensity.
struct MazeBackdrop: View {
    let theme: BoardTheme
    var subdued = false

    var body: some View {
        Canvas { context, size in
            let bounds = Path(CGRect(origin: .zero, size: size))
            let sky = colors
            context.fill(bounds, with: .linearGradient(
                Gradient(stops: [
                    .init(color: sky.night, location: 0),
                    .init(color: sky.night, location: 0.15),
                    .init(color: subdued ? Palette.background : sky.horizon, location: 0.49),
                    .init(color: Palette.background, location: 0.86)
                ]), startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
            let radius = min(size.width, size.height)
            context.fill(bounds, with: .radialGradient(
                Gradient(colors: [sky.light.opacity(subdued ? 0.16 : 0.46), .clear]),
                center: CGPoint(x: size.width * 0.84, y: size.height * (subdued ? 0 : 0.52)),
                startRadius: 0, endRadius: radius * 0.62))
            guard !subdued, theme == .aurora else { return }
            drawAurora(in: context, size: size)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func drawAurora(in context: GraphicsContext, size: CGSize) {
        let width = size.width
        let height = size.height
        for index in 0..<3 {
            let shift = CGFloat(index) * height * 0.036
            var ribbon = Path()
            ribbon.move(to: CGPoint(x: 0, y: height * 0.40 + shift))
            ribbon.addCurve(to: CGPoint(x: width, y: height * 0.60 - shift),
                            control1: CGPoint(x: width * 0.42, y: height * 0.44 + shift),
                            control2: CGPoint(x: width * 0.44, y: height * 0.68 - shift))
            ribbon.addLine(to: CGPoint(x: width, y: height * 0.77))
            ribbon.addLine(to: CGPoint(x: 0, y: height * 0.77))
            ribbon.closeSubpath()
            context.fill(ribbon, with: .linearGradient(
                Gradient(colors: [Palette.cyan.opacity(0.12), Palette.violet.opacity(0.05), .clear]),
                startPoint: CGPoint(x: 0, y: height * 0.4), endPoint: CGPoint(x: 0, y: height * 0.77)))
        }
        for index in 0..<105 {
            let x = CGFloat((index * 37 + 11) % 107) / 107 * width
            let y = (0.24 + CGFloat((index * 61 + 17) % 109) / 215) * height
            if index.isMultiple(of: 13) {
                let radius: CGFloat = index.isMultiple(of: 2) ? 4 : 2.5
                var star = Path()
                let center = CGPoint(x: x, y: y)
                star.move(to: CGPoint(x: x, y: y - radius))
                for point in [CGPoint(x: x + radius, y: y), CGPoint(x: x, y: y + radius),
                              CGPoint(x: x - radius, y: y), CGPoint(x: x, y: y - radius)] {
                    star.addQuadCurve(to: point, control: center)
                }
                context.fill(star, with: .color(.white.opacity(0.62)))
            } else {
                let radius: CGFloat = index.isMultiple(of: 7) ? 1.1 : 0.6
                let dot = CGRect(x: x, y: y, width: radius * 2, height: radius * 2)
                context.fill(Path(ellipseIn: dot), with: .color(.white.opacity(index.isMultiple(of: 3) ? 0.45 : 0.22)))
            }
        }
    }

    private var colors: (night: Color, horizon: Color, light: Color) {
        switch theme {
        case .aurora: (Color(hex: "14132F"), Color(hex: "5148B8"), Color(hex: "BD72FF"))
        case .timber: (Color(hex: "241826"), Color(hex: "694155"), Color(hex: "F79963"))
        case .porcelain: (Color(hex: "122137"), Color(hex: "446D8B"), Color(hex: "7DE7DA"))
        case .midnight: (Color(hex: "0A1024"), Color(hex: "2A3767"), Color(hex: "687EFF"))
        }
    }
}
