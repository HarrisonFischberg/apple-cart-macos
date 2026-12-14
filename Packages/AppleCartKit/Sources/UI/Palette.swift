import AppKit
import SwiftUI

/// Color roles from DESIGN.md (light, dark). Only the roles used so far.
public enum Palette {
    public static let ground = adaptive(light: 0xF1F3F8, dark: 0x1C1D23)
    public static let tile = adaptive(light: 0xFFFFFF, dark: 0x2D2E36)
    public static let secondary = adaptive(light: 0x515C70, dark: 0xBDBEC9)
    public static let accent = adaptive(light: 0x125ABE, dark: 0x79B4FF)
    /// A surface one step up from the tile, for tiles and cards nested inside a tool card (power flow tiles, the energy list).
    public static let raised = adaptive(light: 0xE7EBF3, dark: 0x40414B)
    /// Top of a lifted tile's vertical gradient (the bottom is `raised`).
    public static let raisedTop = adaptive(light: 0xFFFFFF, dark: 0x3D4251)
    /// Mint energy indicators, independent of the blue control tint.
    public static let flow = adaptive(light: 0x00795D, dark: 0x45D4AE)
    public static let flowLight = adaptive(light: 0x129777, dark: 0x88EAC2)
    /// Darker rounded track under the charge bar.
    public static let track = adaptive(light: 0xDDE3ED, dark: 0x161921)
    /// Amber chip for a held charge (DESIGN.md amber fill / amber text, checked at 5.4:1 or better).
    public static let amberFill = adaptive(light: 0xFFF1D6, dark: 0x2B2008)
    public static let amberText = adaptive(light: 0x5C3600, dark: 0xFFD58A)
    /// Energy colors of the power flow map: charger (amber bar), battery charging (green), battery draining (orange).
    public static let amber = adaptive(light: 0xC77700, dark: 0xF5A524)
    public static let green = adaptive(light: 0x177A3C, dark: 0x4ADE80)
    public static let drain = adaptive(light: 0xD9480F, dark: 0xFF8A4C)
    /// Line of the memory graph on the System view, kept apart from the CPU and GPU blues.
    public static let teal = adaptive(light: 0x0B7A80, dark: 0x5EE6D8)
    /// Critical memory pressure.
    public static let critical = adaptive(light: 0xC0262D, dark: 0xFF6B6B)

    static let onAccent = adaptive(light: 0xFFFFFF, dark: 0x081C39)
    static let wash = adaptive(light: 0xDCEAFF, dark: 0x293F64)
    static func adaptive(light: UInt32, dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil, dynamicProvider: { appearance in
            let hex = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                           green: CGFloat((hex >> 8) & 0xFF) / 255,
                           blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        }))
    }
}
