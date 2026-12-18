import AppKit
import ScadrettoSyntax

/// Source editor colors for each syntax kind. The light and dark variants follow Xcode's default
/// themes, so OpenSCAD reads like other code on the Mac, and each color adapts to the window's
/// appearance as it draws.
@MainActor
enum SyntaxTheme {
    /// The color for `kind`, or nil to draw it in the text color.
    static func color(for kind: SyntaxKind) -> NSColor? {
        switch kind {
        case .comment: comment
        case .string: string
        case .number: number
        case .keyword: keyword
        case .builtinCall: builtinCall
        case .call: call
        case .declaration: declaration
        case .specialVariable: specialVariable
        case .modifier: modifier
        case .identifier, .error: nil
        }
    }

    private static let comment = adaptive(light: 0x5D6C79, dark: 0x6C7986)
    private static let string = adaptive(light: 0xC41A16, dark: 0xFC6A5D)
    private static let number = adaptive(light: 0x1C00CF, dark: 0xD0BF69)
    private static let keyword = adaptive(light: 0x9B2393, dark: 0xFC5FA3)
    /// Xcode's color for system function names.
    private static let builtinCall = adaptive(light: 0x6C36A9, dark: 0xA167E6)
    /// Xcode's color for project function names.
    private static let call = adaptive(light: 0x326D74, dark: 0x67B7A4)
    private static let declaration = adaptive(light: 0x0F68A0, dark: 0x41A1C0)
    private static let specialVariable = adaptive(light: 0x643820, dark: 0xFD8F3F)
    /// Modifiers change what a statement renders, so they stand out from keywords.
    private static let modifier = adaptive(light: 0xC55300, dark: 0xFFA14F)

    private static func adaptive(light: UInt32, dark: UInt32) -> NSColor {
        NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            let rgb = isDark ? dark : light
            return NSColor(srgbRed: CGFloat((rgb >> 16) & 0xFF) / 255, green: CGFloat((rgb >> 8) & 0xFF) / 255,
                           blue: CGFloat(rgb & 0xFF) / 255, alpha: 1)
        }
    }
}
