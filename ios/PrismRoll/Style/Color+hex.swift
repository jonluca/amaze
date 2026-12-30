import SwiftUI

extension Color {
    init(hex: String) {
        let rgb = Palette.rgb(hex)
        self.init(.sRGB, red: rgb.red, green: rgb.green, blue: rgb.blue)
    }
}
