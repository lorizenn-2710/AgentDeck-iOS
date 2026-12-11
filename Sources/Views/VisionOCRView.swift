import SwiftUI
import PhotosUI
import UIKit

struct VisionOCRView: View {
    @EnvironmentObject private var container: AppContainer
    @State private var photoItem: PhotosPickerItem?
    @State private var sourceImage: UIImage?
    @State private var extractedText = ""
    @State private var isScanning = false
    @State private var scanTask: Task<Void, Never>?
    @State private var errorMessage: String?
    private let appearance = DeckAppearance()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    PhotosPicker(selection: $photoItem, matching: .images) {
                        Label("Chọn Ảnh", systemImage: "photo.on.rectangle")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                            .background(appearance.panel, in: RoundedRectangle(cornerRadius: 12))
                            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(appearance.border, lineWidth: 0.75))
                    }

                    Button {
                        if let clip = UIPasteboard.general.image {
                            photoItem = nil
                            scanImage(clip)
                        } else {
                            errorMessage = "Clipboard hiện chưa có ảnh."
                        }
                    } label: {
                        Label("Dán Ảnh", systemImage: "doc.on.clipboard")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.black)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                            .background(appearance.accent, in: RoundedRectangle(cornerRadius: 12))
                    }
                }

                if let sourceImage {
                    Image(uiImage: sourceImage)
                        .resizable()
                        .scaledToFit()
                        .frame(maxHeight: 220)
                        .frame(maxWidth: .infinity)
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(appearance.border, lineWidth: 0.75))
                }

                if isScanning {
                    HStack(spacing: 8) {
                        ProgressView().tint(appearance.accent)
                        Text("Đang nhận dạng chữ ngoại tuyến bằng Apple Vision (Việt/Anh)…")
                            .font(.caption.monospaced())
                            .foregroundStyle(appearance.accent)
                    }
                }

                if let errorMessage {
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(appearance.danger)
                }

                if !extractedText.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        ViewThatFits(in: .horizontal) {
                            HStack { resultActions }
                            VStack(alignment: .leading) { resultActions }
                        }

                        Text(extractedText)
                            .font(appearance.mono)
                            .foregroundStyle(appearance.text)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                            .background(appearance.background, in: RoundedRectangle(cornerRadius: 10))
                    }
                    .padding(14)
                    .background(appearance.panel, in: RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(appearance.border, lineWidth: 0.75))
                } else if !isScanning && sourceImage == nil {
                    ContentUnavailableView(
                        "Quét chữ OCR ngoại tuyến",
                        systemImage: "text.viewfinder",
                        description: Text("Chọn hoặc dán ảnh để trích xuất văn bản Tiếng Việt, Tiếng Anh và code ngay trên iPhone.")
                    )
                    .padding(.top, 24)
                }
            }
            .padding(14)
        }
        .background(appearance.background)
        .navigationTitle("Quét chữ OCR")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: photoItem) {
            guard let photoItem else { return }
            do {
                guard let data = try await photoItem.loadTransferable(type: Data.self) else { return }
                let image = try VisionOCRService.thumbnail(from: data)
                try Task.checkCancellation()
                scanImage(image)
            } catch {
                if !Task.isCancelled { errorMessage = error.localizedDescription }
            }
        }
        .onDisappear {
            scanTask?.cancel()
            scanTask = nil
            isScanning = false
        }
    }

    @ViewBuilder
    private var resultActions: some View {
        Button("Gửi cho Trợ lý") { sendToAgent(includeImage: false) }
            .buttonStyle(.borderedProminent)
        Menu("Thêm", systemImage: "ellipsis.circle") {
            Button("Gửi cả chữ và ảnh", systemImage: "photo") { sendToAgent(includeImage: true) }
            Button("Sao chép", systemImage: "doc.on.doc") { UIPasteboard.general.string = extractedText }
            Button("Lưu vào Workspace", systemImage: "square.and.arrow.down") {
                let path = "ocr/scan_\(UUID().uuidString.prefix(8)).txt"
                do { try container.workspace.createFile(path, content: extractedText) }
                catch { errorMessage = error.localizedDescription }
            }
        }
    }

    private func sendToAgent(includeImage: Bool) {
        do {
            var image: ImageAttachment?
            if includeImage, let sourceImage {
                guard container.agentDraftImages.count < 4 else {
                    errorMessage = "Bản nháp đã có 4 ảnh."
                    return
                }
                image = try container.workspace.saveImage(sourceImage)
            }
            container.addToAgentDraft("Văn bản OCR:\n\n" + extractedText, image: image)
        } catch { errorMessage = error.localizedDescription }
    }

    private func scanImage(_ image: UIImage) {
        scanTask?.cancel()
        sourceImage = image
        isScanning = true
        extractedText = ""
        errorMessage = nil
        scanTask = Task {
            do {
                let text = try await VisionOCRService.recognizeText(in: image)
                try Task.checkCancellation()
                if text.isEmpty { errorMessage = "Không nhận ra chữ nào." }
                else { extractedText = text }
            } catch {
                if !Task.isCancelled { errorMessage = error.localizedDescription }
            }
            if !Task.isCancelled { isScanning = false; scanTask = nil }
        }
    }
}
