import Foundation

enum BoardTheme: String, CaseIterable, Codable, Identifiable {
    case aurora, timber, porcelain, midnight

    var id: String { rawValue }
    var name: String { rawValue.capitalized }
    var subtitle: String { palette.subtitle }
    var previewHex: String { palette.preview }
    var topHex: String { palette.top }
    var edgeHex: String { palette.edge }

    struct Colors {
        let subtitle, preview, top, side, path, edge, grid: String
    }

    var palette: Colors {
        switch self {
        case .aurora:
            Colors(subtitle: "Violet skies. Neon paths.", preview: "B0A0FF", top: "E6BBFF",
                   side: "710BB5", path: "171831", edge: "F256DB", grid: "545078")
        case .timber:
            Colors(subtitle: "Warm grain. Classic arcade.", preview: "BD8551", top: "CA945A",
                   side: "73401F", path: "63391F", edge: "E7BA7E", grid: "A57950")
        case .porcelain:
            Colors(subtitle: "Cool ceramic. Pure focus.", preview: "E6F2F4", top: "F5FCFF",
                   side: "91B5C4", path: "B9CFD8", edge: "D8F8FF", grid: "7A9DAC")
        case .midnight:
            Colors(subtitle: "Dark chrome. Neon after hours.", preview: "344263", top: "435370",
                   side: "1C2841", path: "0E1526", edge: "8D80FF", grid: "404E77")
        }
    }
}
