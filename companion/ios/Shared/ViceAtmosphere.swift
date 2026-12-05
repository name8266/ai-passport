import SwiftUI

/// Warm oceanfront dusk and restrained Art Deco neons. Route pink, mint
/// guidance and coral landmarks keep distinct meanings on both iOS surfaces.
enum ViceAtmosphere {
    static func color(_ hex: UInt32) -> Color {
        Color(red: Double((hex >> 16) & 255) / 255,
              green: Double((hex >> 8) & 255) / 255,
              blue: Double(hex & 255) / 255)
    }
    static let ink = color(0x0D1424)
    static let shadow = color(0x08111F)
    static let map = color(0x1B263B)
    static let panel = color(0x171F32)
    static let line = color(0x3D526E)
    static let text = color(0xF7F4E4)
    static let mutedText = color(0xAEBFE0)
    static let route = color(0xFF87CE)
    static let primaryAction = color(0xFF9BCF)
    static let mint = color(0x67F3E1)
    static let coral = color(0xF6A46F)
    static let water = color(0x2E657E)
    static let park = color(0x4C786A)
    static let residence = color(0x886F88)
    static let building = color(0x786A83)
    static let roadCasing = color(0x617A96)
    static let roadCore = color(0x3D5069)
}
