import UIKit

@MainActor
final class BrightnessController {
    private var savedBrightness: CGFloat?

    private var activeScreen: UIScreen? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        if let active = scenes.first(where: { $0.activationState == .foregroundActive }) {
            return active.screen
        }
        return scenes.first?.screen
    }

    func enterBlackout() {
        guard let screen = activeScreen else { return }
        if savedBrightness == nil {
            savedBrightness = screen.brightness
        }
        screen.brightness = 0.0
        UIApplication.shared.isIdleTimerDisabled = true
    }

    func restoreIfNeeded() {
        if let previous = savedBrightness, let screen = activeScreen {
            screen.brightness = previous
        }
        savedBrightness = nil
        UIApplication.shared.isIdleTimerDisabled = false
    }
}
