import SwiftUI

struct PerfectCrown: View {
    let isBroken: Bool
    let breakTrigger: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let animate = isBroken && !reduceMotion
        return Image(systemName: isBroken ? "crown" : "crown.fill")
            .foregroundStyle(isBroken ? Palette.ink.opacity(0.6) : Palette.gold)
            .keyframeAnimator(initialValue: 1.0, trigger: breakTrigger) { crown, phase in
                if animate && phase < 1 {
                    crown.opacity(max(0, (phase - 0.42) / 0.58))
                        .overlay {
                            GeometryReader { geometry in
                                Self.fragments(phase: phase, size: geometry.size)
                            }
                        }
                } else {
                    crown
                }
            } keyframes: { _ in
                MoveKeyframe(0)
                LinearKeyframe(1, duration: 0.56)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    nonisolated private static func fragments(phase: Double, size: CGSize) -> some View {
        // Separate along a common crack, then drop both halves past the outline.
        let spread = 1 - pow(1 - phase, 3)
        let drop = 26 * phase * phase - 16 * phase
        return ZStack {
            ForEach([-1.0, 1.0], id: \.self) { side in
                Image(systemName: "crown.fill")
                    .frame(width: size.width, height: size.height)
                    .foregroundStyle(Palette.gold)
                    .mask(crackMask(side: side, size: size))
                    .scaleEffect(1 + 0.25 * sin(.pi * spread))
                    .rotationEffect(.degrees(side * 38 * phase))
                    .offset(x: side * 6 * spread, y: drop)
                    .opacity(min(1, 1.8 * (1 - phase)))
                ForEach([0.0, 1.0], id: \.self) { index in
                    Rectangle()
                        .fill(index == 0 ? Palette.gold : Color(hex: "FFF0BA"))
                        .frame(width: 2.5, height: 4)
                        .rotationEffect(.degrees(side * (45 + 110 * phase)))
                        .offset(x: side * (6 + 7 * index) * spread,
                                y: (5 * index - 13) * spread + drop)
                        .opacity(1 - phase)
                }
            }
        }
    }

    nonisolated private static func crackMask(side: Double, size: CGSize) -> Path {
        let edge = side < 0 ? 0 : size.width
        return Path { path in
            path.move(to: CGPoint(x: edge, y: 0))
            path.addLine(to: CGPoint(x: size.width * 0.55, y: 0))
            path.addLine(to: CGPoint(x: size.width * 0.42, y: size.height * 0.5))
            path.addLine(to: CGPoint(x: size.width * 0.57, y: size.height * 0.5))
            path.addLine(to: CGPoint(x: size.width * 0.46, y: size.height))
            path.addLine(to: CGPoint(x: edge, y: size.height))
            path.closeSubpath()
        }
    }
}
