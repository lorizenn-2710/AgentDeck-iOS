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

    func makeUIView(context: Context) -> LineNumberTextView {
        let view = LineNumberTextView(usingTextLayoutManager: false)
        view.delegate = context.coordinator
        view.backgroundColor = .clear
        view.textContainerInset = UIEdgeInsets(top: 12, left: 48, bottom: 12, right: 10)
        view.keyboardDismissMode = .interactive
        view.autocapitalizationType = .none
        view.autocorrectionType = .no
        view.spellCheckingType = .no
        view.isFindInteractionEnabled = true
        view.accessibilityLabel = "Code editor"
        return view
    }

    func updateUIView(_ view: LineNumberTextView, context: Context) {
        context.coordinator.parent = self
        let font = UIFont(name: fontName, size: pointSize) ?? .monospacedSystemFont(ofSize: pointSize, weight: .regular)
        let style = NSMutableParagraphStyle()
        style.lineSpacing = lineSpacing
        if view.text != text || view.font != font || context.coordinator.baseColor != color || context.coordinator.spacing != lineSpacing {
            let selection = view.selectedRange
            view.font = font
            view.textColor = color
            view.attributedText = NSAttributedString(string: text, attributes: [
                .font: font, .foregroundColor: color, .paragraphStyle: style
            ])
            view.selectedRange = NSRange(location: min(selection.location, text.utf16.count), length: 0)
            view.typingAttributes = [.font: font, .foregroundColor: color, .paragraphStyle: style]
            context.coordinator.spacing = lineSpacing
            context.coordinator.baseColor = color
            context.coordinator.highlight(view)
        }
        view.refreshRuler()
        if context.coordinator.lastFind != findRequest {
            context.coordinator.lastFind = findRequest
            view.findInteraction?.presentFindNavigator(showingReplace: false)
        }
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: VaultCodeEditor
        var lastFind = 0
        var spacing = CGFloat.nan
        var baseColor: UIColor?
        init(_ parent: VaultCodeEditor) { self.parent = parent }
        func textViewDidChange(_ textView: UITextView) {
            parent.text = textView.text
            highlight(textView)
            (textView as? LineNumberTextView)?.refreshRuler()
        }
        func highlight(_ textView: UITextView) {
            let source = textView.text ?? ""
            let storage = textView.textStorage
            guard textView.markedTextRange == nil else { return }
            storage.beginEditing()
            defer { storage.endEditing() }
            storage.addAttribute(.foregroundColor, value: parent.color, range: NSRange(location: 0, length: storage.length))
            guard ["py", "js", "ts", "tsx", "jsx", "json", "swift", "sh", "bash", "c", "cpp", "h", "hpp", "html", "css", "sql", "yaml", "yml"].contains(parent.language),
                  storage.length <= 80_000 else { return }
            for (range, color) in CodePresentation.syntaxSpans(source, language: parent.language) {
                storage.addAttribute(.foregroundColor, value: UIColor(color), range: NSRange(range, in: source))
            }
        }

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            (scrollView as? LineNumberTextView)?.refreshRuler()
        }
    }
}

final class LineNumberTextView: UITextView {
    private lazy var ruler = Ruler(editor: self)

    override func layoutSubviews() {
        super.layoutSubviews()
        if ruler.superview == nil { addSubview(ruler) }
        refreshRuler()
    }

    func refreshRuler() {
        ruler.frame = CGRect(x: bounds.minX, y: bounds.minY, width: 46, height: bounds.height)
        ruler.setNeedsDisplay()
    }

    private final class Ruler: UIView {
        weak var editor: LineNumberTextView?

        init(editor: LineNumberTextView) {
            self.editor = editor
            super.init(frame: .zero)
            isOpaque = false
            isUserInteractionEnabled = false
            accessibilityElementsHidden = true
            contentMode = .redraw
        }

        required init?(coder: NSCoder) { return nil }

        override func draw(_ rect: CGRect) {
            guard let editor, let font = editor.font else { return }
            let layout = editor.layoutManager
            let inset = editor.textContainerInset.top
            let offset = editor.contentOffset.y
            let content = editor.text as NSString
            let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor.secondaryLabel]
            layout.ensureLayout(for: editor.textContainer)
            var index = 0
            var number = 1
            while index < content.length {
                let line = content.lineRange(for: NSRange(location: index, length: 0))
                let glyph = layout.glyphIndexForCharacter(at: index)
                let y = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minY + inset - offset
                if y > bounds.height { break }
                if y + font.lineHeight >= 0 {
                    ("\(number)" as NSString).draw(at: CGPoint(x: 6, y: y), withAttributes: attributes)
                }
                index = NSMaxRange(line)
                number += 1
            }
            if content.length == 0 || content.hasSuffix("\n") {
                let y = layout.extraLineFragmentRect.minY + inset - offset
                ("\(number)" as NSString).draw(at: CGPoint(x: 6, y: y), withAttributes: attributes)
            }
        }
    }
}
