import SwiftUI

enum DeckTheme: String, CaseIterable, Identifiable {
    case obsidian = "Obsidian OLED"
    case tokyo = "Tokyo Night"
    case mocha = "Catppuccin Mocha"
    case dracula = "Dracula Pro"
    case solarized = "Solarized Dark"

    var id: Self { self }
    var colors: (background: Color, panel: Color, text: Color, accent: Color) {
        switch self {
        case .obsidian: return (Color(hex: 0x07090E), Color(hex: 0x10151E), Color(hex: 0xEEF2F7), Color(hex: 0x34D399))
        case .tokyo: return (Color(hex: 0x1A1B26), Color(hex: 0x24283B), Color(hex: 0xC0CAF5), Color(hex: 0x7AA2F7))
        case .mocha: return (Color(hex: 0x1E1E2E), Color(hex: 0x313244), Color(hex: 0xCDD6F4), Color(hex: 0xCBA6F7))
        case .dracula: return (Color(hex: 0x22212C), Color(hex: 0x454158), Color(hex: 0xF8F8F2), Color(hex: 0xFF80BF))
        case .solarized: return (Color(hex: 0x002B36), Color(hex: 0x073642), Color(hex: 0xD8E5E3), Color(hex: 0x73D5D0))
        }
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 255) / 255, green: Double((hex >> 8) & 255) / 255, blue: Double(hex & 255) / 255)
    }
}

struct DeckAppearance: DynamicProperty {
    @AppStorage("deckTheme") var theme: DeckTheme = .obsidian
    @AppStorage("deckFont") var fontName = "System"
    @AppStorage("deckFontSize") var fontSize = 14.0
    @AppStorage("deckLineSpacing") var lineSpacing = 4.0
    @AppStorage("deckAccent") var accentName = "Theme"
    @AppStorage("deckCompact") var compact = false
    @AppStorage("deckGlass") var glass = true
    @Environment(\.colorScheme) private var colorScheme
    @ScaledMetric(relativeTo: .body) private var scale = 1.0

    private var isLight: Bool { colorScheme == .light }

    /// Light mode uses the system semantic surfaces so Dynamic Type, Increase
    /// Contrast and system materials keep working. The five OLED palettes are
    /// only applied in Dark mode.
    var background: Color { isLight ? Color(.systemGroupedBackground) : theme.colors.background }
    var panel: Color { isLight ? Color(.secondarySystemGroupedBackground) : theme.colors.panel }
    var elevated: Color { isLight ? Color(.systemBackground) : theme.colors.panel.opacity(0.95) }
    var surfaceRaised: Color { isLight ? Color(.tertiarySystemGroupedBackground) : Color(hex: 0x1A2230) }
    var border: Color { isLight ? Color.black.opacity(0.10) : Color.white.opacity(0.08) }
    var borderSubtle: Color { border }
    var danger: Color { Color(hex: 0xFB7185) }
    var warning: Color { Color(hex: 0xFBBF24) }
    var info: Color { Color(hex: 0x38BDF8) }
    var text: Color { isLight ? Color.primary : theme.colors.text }
    var accent: Color {
        switch accentName {
        case "Mint": return .mint
        case "Blue": return Color(hex: 0x82B8FF)
        case "Amber": return Color(hex: 0xFFD48A)
        case "Rose": return Color(hex: 0xFF9BC3)
        default: return theme.colors.accent
        }
    }
    var spacing: CGFloat { compact ? 8 : 15 }
    var pointSize: CGFloat { min(18, max(11, fontSize)) * scale }
    var mono: Font {
        fontName == "System" ? .system(size: pointSize, design: .monospaced) : .custom(fontName, fixedSize: pointSize)
    }
}

struct ExtraKey: Codable, Equatable, Identifiable {
    var id = UUID()
    var label: String
    var insertion: String

    static let defaults: [Self] = [
        .init(label: "/", insertion: "/"), .init(label: "–", insertion: "-"),
        .init(label: "|", insertion: " | "), .init(label: ">", insertion: " > "),
        .init(label: "&&", insertion: " && "), .init(label: "PY", insertion: "python3 "),
        .init(label: "CODEX", insertion: "codex "), .init(label: "AGY", insertion: "agy ")
    ]
}

struct ExtraKeyStorage: DynamicProperty {
    @AppStorage("deckExtraKeys") private var data = Data()
    var keys: [ExtraKey] {
        get { (try? JSONDecoder().decode([ExtraKey].self, from: data)) ?? ExtraKey.defaults }
        nonmutating set {
            if let updated = try? JSONEncoder().encode(newValue) { data = updated }
        }
    }
}

struct DeckSurface: ViewModifier {
    var appearance: DeckAppearance
    var cornerRadius: CGFloat = 20
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        if appearance.glass && !reduceTransparency {
            if #available(iOS 26.0, *) {
                content.glassEffect(.regular, in: .rect(cornerRadius: cornerRadius))
            } else {
                content.background(.regularMaterial, in: RoundedRectangle(cornerRadius: cornerRadius))
            }
        } else {
            content
                .background(appearance.panel, in: RoundedRectangle(cornerRadius: cornerRadius))
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius)
                        .strokeBorder(appearance.border, lineWidth: 0.75)
                )
        }
    }
}
