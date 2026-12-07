import MarkdownUI
import SwiftUI
import UIKit

struct DeckMarkdown: View {
    @EnvironmentObject private var container: AppContainer
    let source: String
    private let appearance = DeckAppearance()

    init(source: String) { self.source = source }

    var body: some View {
        Markdown(source)
            .markdownTextStyle(\.text) { ForegroundColor(appearance.text) }
            .markdownTextStyle(\.link) { ForegroundColor(appearance.accent) }
            .markdownImageProvider(TranscriptImageProvider())
            .markdownInlineImageProvider(TranscriptInlineImageProvider())
            .environment(\.openURL, OpenURLAction { url in
                ["https", "http", "mailto"].contains(url.scheme?.lowercased() ?? "") ? .systemAction : .discarded
            })
            .markdownBlockStyle(\.codeBlock) { configuration in
                codeBlock(language: configuration.language?.lowercased() ?? "", source: configuration.content)
            }
            .textSelection(.enabled)
    }

    private func codeBlock(language: String, source: String) -> some View {
        let supported = ["py", "python", "python3", "sh", "shell", "bash", "zsh", "js", "javascript"].contains(language)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(language.isEmpty ? "Code" : language).font(.caption.monospaced()).foregroundStyle(.secondary)
                Spacer()
                Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = source }
                if supported {
                    Button("Run", systemImage: "play.fill") { container.runSnippet(source, language: language) }
                        .disabled(container.terminalTask != nil)
                }
            }.font(.caption)
            ScrollView(.horizontal) {
                Text(CodePresentation.syntax(source, language: language, base: appearance.text))
                    .font(appearance.mono).lineSpacing(appearance.lineSpacing)
            }
        }
        .padding(10)
        .background(appearance.background, in: RoundedRectangle(cornerRadius: 10))
    }
}

private struct TranscriptImageProvider: ImageProvider {
    func makeImage(url: URL?) -> some View {
        Label("Linked image", systemImage: "photo").font(.caption).foregroundStyle(.secondary)
    }
}

private struct TranscriptInlineImageProvider: InlineImageProvider {
    func image(with url: URL, label: String) async throws -> Image {
        Image(systemName: "photo")
    }
}
