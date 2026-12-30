import SwiftUI

enum Palette {
    static func rgb(_ hex: String, fallback: UInt64 = 0) -> (red: Double, green: Double, blue: Double) {
        let value = UInt64(hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted), radix: 16) ?? fallback
        return (Double((value >> 16) & 255) / 255, Double((value >> 8) & 255) / 255, Double(value & 255) / 255)
    }

    static let background = Color(hex: "0C1222")
    static let ink = Color(hex: "F5F6FF")
    static let secondary = Color(hex: "91A0BE")
    static let accent = Color(hex: "FF8068")
    static let mint = Color(hex: "23304A")
    static let line = Color(hex: "2A3650")
    static let paper = Color(hex: "151F34")
    static let violet = Color(hex: "A492FF")
    static let cyan = Color(hex: "76E5EC")
    static let gold = Color(hex: "FFD16E")
    static let button = LinearGradient(colors: [Color(hex: "9A80FF"), Color(hex: "7162EA")], startPoint: .topLeading, endPoint: .bottomTrailing)
}
