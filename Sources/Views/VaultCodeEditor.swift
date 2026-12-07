import Runestone
import SwiftUI
import UIKit

struct VaultCodeEditor: UIViewRepresentable {
    @Binding var text: String
    let pointSize: CGFloat
    let fontName: String
    let lineSpacing: CGFloat
    let color: UIColor
    let language: String
    let findRequest: Int

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> Runestone.TextView {
        let view = Runestone.TextView(frame: .zero)
        view.editorDelegate = context.coordinator
        view.backgroundColor = .systemBackground
        view.showLineNumbers = true
        view.lineSelectionDisplayType = .line
        view.isLineWrappingEnabled = true
        view.isFindInteractionEnabled = true
        view.keyboardDismissMode = .interactive
        view.autocapitalizationType = .none
        view.autocorrectionType = .no
        view.spellCheckingType = .no
        view.smartQuotesType = .no
        view.smartDashesType = .no
        view.smartInsertDeleteType = .no
        view.textContainerInset = UIEdgeInsets(top: 10, left: 6, bottom: 16, right: 10)
        view.characterPairs = [
            VaultCharacterPair(leading: "(", trailing: ")"),
            VaultCharacterPair(leading: "{", trailing: "}"),
            VaultCharacterPair(leading: "[", trailing: "]"),
            VaultCharacterPair(leading: "\"", trailing: "\""),
            VaultCharacterPair(leading: "'", trailing: "'")
        ]
        view.accessibilityLabel = "Trình soạn thảo mã"
        applyTypography(to: view, context: context)
        view.text = text
        return view
    }

    func updateUIView(_ view: Runestone.TextView, context: Context) {
        context.coordinator.parent = self
        if context.coordinator.lastFontName != fontName
            || abs(context.coordinator.lastPointSize - pointSize) > 0.25
            || abs(context.coordinator.lastLineSpacing - lineSpacing) > 0.25
        {
            applyTypography(to: view, context: context)
        }
        if !context.coordinator.isUpdatingFromEditor && view.text != text {
            view.text = text
        }
        if context.coordinator.lastFind != findRequest {
            context.coordinator.lastFind = findRequest
            view.findInteraction?.presentFindNavigator(showingReplace: true)
        }
    }

    private func applyTypography(to view: Runestone.TextView, context: Context) {
        let editorFont: UIFont
        if fontName != "System", let custom = UIFont(name: fontName, size: pointSize) {
            editorFont = custom
        } else {
            editorFont = .monospacedSystemFont(ofSize: pointSize, weight: .regular)
        }
        let lineNumberFont = UIFont.monospacedDigitSystemFont(ofSize: max(10, pointSize - 1), weight: .regular)
        view.theme = VaultRunestoneTheme(font: editorFont, lineNumberFont: lineNumberFont)
        view.lineHeightMultiplier = max(1.0, min(2.0, 1.0 + lineSpacing / max(12.0, pointSize)))
        context.coordinator.lastFontName = fontName
        context.coordinator.lastPointSize = pointSize
        context.coordinator.lastLineSpacing = lineSpacing
    }

    final class Coordinator: NSObject, TextViewDelegate {
        var parent: VaultCodeEditor
        var lastFind = 0
        var lastFontName = ""
        var lastPointSize = CGFloat.nan
        var lastLineSpacing = CGFloat.nan
        var isUpdatingFromEditor = false

        init(_ parent: VaultCodeEditor) {
            self.parent = parent
        }

        func textViewDidChange(_ textView: Runestone.TextView) {
            isUpdatingFromEditor = true
            parent.text = textView.text
            isUpdatingFromEditor = false
        }
    }
}

private struct VaultCharacterPair: CharacterPair {
    let leading: String
    let trailing: String
}

private final class VaultRunestoneTheme: Runestone.Theme {
    private let base = DefaultTheme()
    let font: UIFont
    let lineNumberFont: UIFont

    init(font: UIFont, lineNumberFont: UIFont) {
        self.font = font
        self.lineNumberFont = lineNumberFont
    }

    var textColor: UIColor { base.textColor }
    var gutterBackgroundColor: UIColor { base.gutterBackgroundColor }
    var gutterHairlineColor: UIColor { base.gutterHairlineColor }
    var gutterHairlineWidth: CGFloat { base.gutterHairlineWidth }
    var lineNumberColor: UIColor { base.lineNumberColor }
    var selectedLineBackgroundColor: UIColor { base.selectedLineBackgroundColor }
    var selectedLinesLineNumberColor: UIColor { base.selectedLinesLineNumberColor }
    var selectedLinesGutterBackgroundColor: UIColor { base.selectedLinesGutterBackgroundColor }
    var invisibleCharactersColor: UIColor { base.invisibleCharactersColor }
    var pageGuideHairlineColor: UIColor { base.pageGuideHairlineColor }
    var pageGuideHairlineWidth: CGFloat { base.pageGuideHairlineWidth }
    var pageGuideBackgroundColor: UIColor { base.pageGuideBackgroundColor }
    var markedTextBackgroundColor: UIColor { base.markedTextBackgroundColor }
    var markedTextBackgroundCornerRadius: CGFloat { base.markedTextBackgroundCornerRadius }

    func textColor(for highlightName: String) -> UIColor? {
        base.textColor(for: highlightName)
    }

    func font(for highlightName: String) -> UIFont? {
        base.font(for: highlightName)
    }

    func fontTraits(for highlightName: String) -> FontTraits {
        base.fontTraits(for: highlightName)
    }

    func shadow(for highlightName: String) -> NSShadow? {
        base.shadow(for: highlightName)
    }

    @available(iOS 16, *)
    func highlightedRange(forFoundTextRange foundTextRange: NSRange, ofStyle style: UITextSearchFoundTextStyle) -> HighlightedRange? {
        base.highlightedRange(forFoundTextRange: foundTextRange, ofStyle: style)
    }
}
