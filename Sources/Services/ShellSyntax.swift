import Foundation

enum ShellSyntax {
    enum Token: Equatable {
        case word(String)
        case operation(String)
    }

    struct ParseError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    static func tokenize(_ source: String, environment: [String: String] = [:]) throws -> [Token] {
        let characters = Array(source)
        var tokens: [Token] = []
        var word = ""
        var started = false
        var quote: Character?
        var index = 0

        func flush() {
            if started { tokens.append(.word(word)) }
            word = ""
            started = false
        }

        while index < characters.count {
            let current = characters[index]
            index += 1
            if current == quote {
                quote = nil
                continue
            }
            if quote == nil && (current == "'" || current == "\"") {
                quote = current
                started = true
                continue
            }
            if current == "\\" && quote != "'" {
                guard index < characters.count else { throw ParseError(message: "Unfinished escape.") }
                let next = characters[index]
                if quote == "\"" && !["\\", "\"", "$", "\n"].contains(next) {
                    word.append(current)
                } else {
                    index += 1
                    if next != "\n" { word.append(next) }
                }
                started = true
                continue
            }
            if current == "$" && quote != "'" {
                let braced = index < characters.count && characters[index] == "{"
                let start = braced ? index + 1 : index
                var end = start
                while end < characters.count && (characters[end].isLetter || characters[end].isNumber || characters[end] == "_") {
                    end += 1
                }
                if end > start && (!braced || (end < characters.count && characters[end] == "}")) {
                    word += environment[String(characters[start..<end])] ?? ""
                    index = end + (braced ? 1 : 0)
                    started = true
                    continue
                }
            }
            if quote == nil && ["|", ";", "&", ">", "<", "\n"].contains(current) {
                flush()
                var operation = current == "\n" ? ";" : String(current)
                if [">", "<", "&", "|"].contains(current), index < characters.count, characters[index] == current {
                    operation.append(current)
                    index += 1
                }
                tokens.append(.operation(operation))
            } else if quote == nil && current.isWhitespace {
                flush()
            } else {
                word.append(current)
                started = true
            }
        }
        guard quote == nil else { throw ParseError(message: "Unclosed quote.") }
        flush()
        return tokens
    }

    static func heredoc(_ source: String) throws -> (header: String, input: String)? {
        let lines = source.components(separatedBy: "\n")
        guard let first = lines.first, first.contains("<<") else { return nil }
        let tokens = try tokenize(first)
        guard let marker = tokens.firstIndex(of: .operation("<<")) else { return nil }
        guard marker + 1 < tokens.count, case .word(let delimiter) = tokens[marker + 1], !delimiter.isEmpty,
              let end = lines.dropFirst().firstIndex(of: delimiter),
              lines.dropFirst(end + 1).allSatisfy({ $0.trimmingCharacters(in: .whitespaces).isEmpty }) else {
            throw ParseError(message: "Expected a heredoc delimiter on its own line.")
        }
        let header = tokens.enumerated().filter { $0.offset != marker && $0.offset != marker + 1 }.map { item in
            switch item.element {
            case .word(let word): return quote(word)
            case .operation(let operation): return operation
            }
        }.joined(separator: " ")
        let body = lines[1..<end]
        return (header, body.isEmpty ? "" : body.joined(separator: "\n") + "\n")
    }

    static func quote(_ word: String) -> String {
        "'" + word.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
