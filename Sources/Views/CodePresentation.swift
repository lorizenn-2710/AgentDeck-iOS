import SwiftUI
import UIKit

enum CodePresentation {
    static func syntaxSpans(_ source: String, language: String) -> [(Range<String.Index>, Color)] {
        let keywords: String
        let comment: String
        switch language.lowercased() {
        case "py", "python", "python3":
            keywords = "def|class|return|import|from|if|else|elif|for|in|while|raise|try|except|await|async|None|True|False|with|yield"
            comment = #"#[^\n]*"#
        case "sh", "shell", "bash", "zsh":
            keywords = "if|then|fi|else|for|in|do|done|while|case|esac|export|echo|local|function"
            comment = #"#[^\n]*"#
        case "json":
            keywords = "true|false|null"
            comment = "(?!)"
        case "c", "cpp", "cc", "cxx", "h", "hpp":
            keywords = "int|char|void|float|double|long|short|unsigned|signed|const|static|struct|enum|union|typedef|sizeof|return|if|else|for|while|do|switch|case|break|continue|class|namespace|template|typename|public|private|protected|auto|bool|true|false|nullptr|include|define"
            comment = #"//[^\n]*"#
        case "sql":
            keywords = "SELECT|FROM|WHERE|INSERT|INTO|VALUES|UPDATE|SET|DELETE|CREATE|TABLE|DROP|ALTER|JOIN|LEFT|RIGHT|INNER|ON|GROUP|BY|ORDER|LIMIT|AS|AND|OR|NOT|NULL|PRIMARY|KEY|INTEGER|TEXT|REAL|BLOB"
            comment = #"--[^\n]*"#
        case "html", "xml", "svg":
            keywords = "DOCTYPE|html|head|body|div|span|script|style|link|meta|title|header|main|footer|section|nav|button|input|form|canvas|svg|img|a|p|h1|h2|h3|ul|li|table|tr|td"
            comment = #"<!--[\s\S]*?-->"#
        case "css":
            keywords = "display|flex|grid|color|background|padding|margin|border|width|height|position|top|left|right|bottom|font|gap|align|justify|transition|transform|opacity|z-index|var|calc|media|keyframes"
            comment = #"/\*[\s\S]*?\*/"#
        case "yaml", "yml":
            keywords = "true|false|null|yes|no"
            comment = #"#[^\n]*"#
        default:
            keywords = "class|let|var|func|return|import|export|interface|type|enum|if|else|for|in|while|throw|try|catch|await|async|const|function|true|false|null|nil|struct|guard|switch|case|default"
            comment = #"//[^\n]*"#
        }
        let strings = #""(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'"#
        let pattern = "(?:" + comment + "|" + strings + #"|\b(?:"# + keywords + #")\b|\b\d+(?:\.\d+)?\b)"#
        let matches = (try? NSRegularExpression(pattern: pattern))?.matches(in: source, range: NSRange(source.startIndex..., in: source)) ?? []
        return matches.compactMap { match in
            guard let range = Range(match.range, in: source) else { return nil }
            let token = String(source[range])
            let color: Color
            if token.hasPrefix("//") || token.hasPrefix("#") || token.hasPrefix("--") || token.hasPrefix("<!--") || token.hasPrefix("/*") { color = .gray }
            else if token.hasPrefix("'") || token.hasPrefix("\"") { color = Color(hex: 0xA8D99B) }
            else if token.first?.isNumber == true { color = Color(hex: 0xFFC58E) }
            else { color = Color(hex: 0xC8A9FF) }
            return (range, color)
        }
    }

    static func syntax(_ source: String, language: String, base: Color) -> AttributedString {
        var output = AttributedString()
        var cursor = source.startIndex
        func append(_ text: String, color: Color) {
            var run = AttributedString(text)
            run.foregroundColor = color
            output += run
        }
        for (range, color) in syntaxSpans(source, language: language) {
            append(String(source[cursor..<range.lowerBound]), color: base)
            append(String(source[range]), color: color)
            cursor = range.upperBound
        }
        append(String(source[cursor...]), color: base)
        return output
    }

    static func ansi(_ source: String, base: Color) -> AttributedString {
        let pattern = "\u{001B}\\[([0-9;]*)([ -/]*)([@-~])"
        let matches = (try? NSRegularExpression(pattern: pattern))?.matches(in: source, range: NSRange(source.startIndex..., in: source)) ?? []
        let colors: [Color] = [Color(hex: 0x25262A), .red, .green, .yellow, Color(hex: 0x7AA2FF), .purple, .cyan, .white]
        var cursor = source.startIndex
        var output = AttributedString()
        var tint = base
        var bold = false
        func append(_ text: String) {
            var run = AttributedString(text.replacingOccurrences(of: "\u{001B}", with: ""))
            run.foregroundColor = tint
            if bold { run.inlinePresentationIntent = .stronglyEmphasized }
            output += run
        }
        for match in matches {
            guard let range = Range(match.range, in: source) else { continue }
            append(String(source[cursor..<range.lowerBound]))
            cursor = range.upperBound
            guard source[range].last == "m", let parameters = Range(match.range(at: 1), in: source) else { continue }
            let values = source[parameters].split(separator: ";", omittingEmptySubsequences: false).map { Int($0) ?? 0 }
            var index = 0
            while index < values.count {
                let value = values[index]
                switch value {
                case 0: tint = base; bold = false
                case 1: bold = true
                case 22: bold = false
                case 39: tint = base
                case 30...37: tint = colors[value - 30]
                case 90...97: tint = colors[value - 90].opacity(0.9)
                case 38 where index + 2 < values.count && values[index + 1] == 5:
                    let n = min(255, max(0, values[index + 2]))
                    if n < 16 { tint = colors[n % 8] }
                    else if n >= 232 {
                        let level = Double(8 + (n - 232) * 10) / 255
                        tint = Color(white: level)
                    } else {
                        let steps = [0.0, 0.37, 0.53, 0.69, 0.84, 1.0]
                        let v = n - 16
                        tint = Color(red: steps[v / 36], green: steps[v / 6 % 6], blue: steps[v % 6])
                    }
                    index += 2
                case 38 where index + 4 < values.count && values[index + 1] == 2:
                    let rgb = values[(index + 2)...(index + 4)].map { Double(min(255, max(0, $0))) / 255 }
                    tint = Color(red: rgb[0], green: rgb[1], blue: rgb[2])
                    index += 4
                default: break
                }
                index += 1
            }
        }
        append(String(source[cursor...]))
        return output
    }
}

struct DiffText: View {
    let text: String
    private let appearance = DeckAppearance()

    init(text: String) { self.text = text }

    var body: some View {
        if text.hasPrefix("--- ") {
            ScrollView(.horizontal) {
                LazyVStack(alignment: .leading, spacing: 1) {
                    ForEach(Array(text.components(separatedBy: "\n").enumerated()), id: \.offset) { _, line in
                        let added = line.hasPrefix("+") && !line.hasPrefix("+++")
                        let removed = line.hasPrefix("-") && !line.hasPrefix("---")
                        Text(verbatim: line)
                            .foregroundStyle(added ? Color(hex: 0x99E9AF) : removed ? Color(hex: 0xFFA9AA) : appearance.text)
                            .padding(.horizontal, 6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(added ? Color.green.opacity(0.12) : removed ? Color.red.opacity(0.13) : .clear)
                    }
                }
            }
            .font(appearance.mono)
            .textSelection(.enabled)
        } else {
            Text(verbatim: text).font(appearance.mono).textSelection(.enabled)
        }
    }
}
