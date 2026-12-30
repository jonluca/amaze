/// Each ball owns a small visual signature and a matching motion profile.
@MainActor
enum BallTrailStyle: String {
    case coral, mint, sunset, tidal, galaxy, orbit
    case ember, frost, jade, nova, aurora, midnight
    case solarFlare = "solar-flare"
    case plasma, supernova, singularity, tesseract, genesis

    init(skin: BallSkin) {
        self = Self(rawValue: skin.id) ?? .coral
    }

    struct Motion {
        let spacing: Float
        let lifetime: Double
        let size: Float
        let rise: Float
        let spread: Float
        let drift: Float
        let spin: Float
        let expansion: Float
    }

    var motion: Motion {
        switch self {
        case .coral:
            Motion(spacing: 0.14, lifetime: 0.58, size: 0.38, rise: 0.28,
                   spread: 0.19, drift: 0.22, spin: 0.7, expansion: 1.5)
        case .mint:
            Motion(spacing: 0.14, lifetime: 0.66, size: 0.35, rise: 0.28,
                   spread: 0.19, drift: 0.22, spin: 0.7, expansion: 1.4)
        case .sunset:
            Motion(spacing: 0.17, lifetime: 0.58, size: 0.30, rise: 0.10,
                   spread: 0.30, drift: 0.14, spin: 3.0, expansion: 1.15)
        case .tidal:
            Motion(spacing: 0.17, lifetime: 0.66, size: 0.30, rise: 0.28,
                   spread: 0.24, drift: 0.08, spin: 0.7, expansion: 1.4)
        case .galaxy:
            Motion(spacing: 0.17, lifetime: 0.52, size: 0.29, rise: 0.18,
                   spread: 0.14, drift: 0.08, spin: 2.2, expansion: 0.55)
        case .orbit:
            Motion(spacing: 0.20, lifetime: 0.52, size: 0.30, rise: 0.18,
                   spread: 0.14, drift: 0.08, spin: 1.5, expansion: 1.3)
        case .ember:
            Motion(spacing: 0.14, lifetime: 0.38, size: 0.25, rise: 0.48,
                   spread: 0.14, drift: 0.22, spin: 0.4, expansion: 0.55)
        case .frost:
            Motion(spacing: 0.17, lifetime: 0.58, size: 0.29, rise: 0.18,
                   spread: 0.24, drift: 0.08, spin: 1.5, expansion: 1.15)
        case .jade:
            Motion(spacing: 0.17, lifetime: 0.66, size: 0.29, rise: 0.10,
                   spread: 0.30, drift: 0.14, spin: 3.0, expansion: 1.15)
        case .nova:
            Motion(spacing: 0.20, lifetime: 0.44, size: 0.29, rise: 0.18,
                   spread: 0.14, drift: 0.08, spin: 2.2, expansion: 0.55)
        case .aurora:
            Motion(spacing: 0.14, lifetime: 0.66, size: 0.35, rise: 0.18,
                   spread: 0.19, drift: 0.14, spin: 1.0, expansion: 1.3)
        case .midnight:
            Motion(spacing: 0.20, lifetime: 0.66, size: 0.30, rise: 0.18,
                   spread: 0.14, drift: 0.08, spin: 1.0, expansion: 1.15)
        case .solarFlare:
            Motion(spacing: 0.17, lifetime: 0.48, size: 0.32, rise: 0.36,
                   spread: 0.16, drift: 0.18, spin: 2.6, expansion: 1.25)
        case .plasma:
            Motion(spacing: 0.17, lifetime: 0.42, size: 0.32, rise: 0.24,
                   spread: 0.16, drift: 0.18, spin: 0.5, expansion: 0.65)
        case .supernova:
            Motion(spacing: 0.22, lifetime: 0.54, size: 0.36, rise: 0.24,
                   spread: 0.16, drift: 0.10, spin: 1.4, expansion: 1.55)
        case .singularity:
            Motion(spacing: 0.22, lifetime: 0.62, size: 0.36, rise: 0.08,
                   spread: 0.10, drift: 0.04, spin: 3.4, expansion: 0.35)
        case .tesseract:
            Motion(spacing: 0.22, lifetime: 0.62, size: 0.38, rise: 0.16,
                   spread: 0.10, drift: 0.04, spin: 1.8, expansion: 0.95)
        case .genesis:
            Motion(spacing: 0.22, lifetime: 0.70, size: 0.40, rise: 0.16,
                   spread: 0.10, drift: 0.04, spin: 1.2, expansion: 1.35)
        }
    }
}
