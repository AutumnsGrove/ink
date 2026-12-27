import SwiftUI

extension Color {
    init(hex: UInt32) {
        let red = Double((hex >> 16) & 0xFF) / 255
        let green = Double((hex >> 8) & 0xFF) / 255
        let blue = Double(hex & 0xFF) / 255
        self.init(red: red, green: green, blue: blue)
    }

    // The estate palette from web/src/app.css, so the desktop reader matches the app.
    static let inkBg = Color(hex: 0x15120F)
    static let inkField = Color(hex: 0x15120F)
    static let inkSunk = Color(hex: 0x100D0B)
    static let inkRaised = Color(hex: 0x1C1814)
    static let inkHover = Color(hex: 0x241E18)
    static let inkRule = Color(hex: 0x2C2620)
    static let inkRuleStrong = Color(hex: 0x40362C)
    static let inkText = Color(hex: 0xECE5DA)
    static let inkDim = Color(hex: 0xA99E8F)
    static let inkFaint = Color(hex: 0x8D8274)
    static let inkAccent = Color(hex: 0xD9A066)
    static let inkAccentInk = Color(hex: 0x1B130B)
    static let inkAccentSoft = Color(hex: 0xD9A066).opacity(0.16)
    static let inkAccentLine = Color(hex: 0xD9A066).opacity(0.45)
    static let inkOk = Color(hex: 0x9BB88F)
    static let inkAlert = Color(hex: 0xE08A74)
    static let inkAlertSoft = Color(hex: 0xE08A74).opacity(0.16)
}
