import Foundation
import UIKit

enum AppIconOption: String, CaseIterable, Identifiable {
    case primary = "Primary"
    case cyber = "IconCyber"
    case terminal = "IconTerminal"
    case stealth = "IconStealth"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .primary: return "Default Emerald"
        case .cyber: return "Cyber Neon"
        case .terminal: return "Black Terminal"
        case .stealth: return "Matte Stealth"
        }
    }

    var systemImageName: String {
        switch self {
        case .primary: return "app.fill"
        case .cyber: return "sparkles.rectangle.stack.fill"
        case .terminal: return "terminal.fill"
        case .stealth: return "moon.fill"
        }
    }

    var alternateIconName: String? {
        self == .primary ? nil : rawValue
    }
}

@MainActor
enum AppIconManager {
    static var supportsAlternateIcons: Bool {
        UIApplication.shared.supportsAlternateIcons
    }

    static func currentOption() -> AppIconOption {
        guard let name = UIApplication.shared.alternateIconName,
              let option = AppIconOption(rawValue: name) else {
            return .primary
        }
        return option
    }

    static func setIcon(_ option: AppIconOption) async throws {
        guard UIApplication.shared.supportsAlternateIcons else {
            throw NSError(
                domain: "AppIconManager",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Alternate icons are disabled on this device or provisioning profile."]
            )
        }
        try await UIApplication.shared.setAlternateIconName(option.alternateIconName)
    }
}
