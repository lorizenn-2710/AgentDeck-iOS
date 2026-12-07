import SwiftUI
import PhotosUI
import UIKit

struct VisionOCRView: View {
    @EnvironmentObject private var container: AppContainer
    @State private var photoItem: PhotosPickerItem?
    @State private var sourceImage: UIImage?
    @State private var extractedText = ""
    @State private var isScanning = false
    @State private var errorMessage: String?
    private var appearance = DeckAppearance()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    PhotosPicker(selection: $photoItem, matching: .images) {
                        Label("Pick Photo", systemImage: "photo.on.rectangle")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                            .background(appearance.panel, in: RoundedRectangle(cornerRadius: 12))
                            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(appearance.border, lineWidth: 0.75))
                    }

                    Button {
                        if let clip = UIPasteboard.general.image {
                            scanImage(clip)
                        } else {
                            errorMessage = "Clipboard does not contain an image."
                        }
                    } label: {
                        Label("Paste Image", systemImage: "doc.on.clipboard")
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
                        Text("Running offline Apple Vision OCR (VN/EN)...")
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
                        HStack {
                            Text("EXTRACTED TEXT")
                                .font(.caption2.monospaced().weight(.bold))
                                .foregroundStyle(appearance.info)
                            Spacer()
                            Button("Copy") { UIPasteboard.general.string = extractedText }
                                .font(.caption.weight(.semibold))
                            Button("Save to Workspace") {
                                let name = "ocr/scan_\(Int(Date().timeIntervalSince1970)).txt"
                                try? container.workspace.writeFile(name, content: extractedText)
                                errorMessage = "Saved to \(name)"
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(appearance.accent)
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
                } else if !isScanning {
                    ContentUnavailableView(
                        "Offline Neural Engine OCR",
                        systemImage: "text.viewfinder",
                        description: Text("Pick a screenshot/photo or paste from clipboard to extract code, documents, or Vietnamese/English text completely offline.")
                    )
                    .padding(.top, 24)
                }
            }
            .padding(16)
        }
        .background(appearance.background)
        .navigationTitle("Vision OCR")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: photoItem) { _, newItem in
            guard let newItem else { return }
            Task {
                if let data = try? await newItem.loadTransferable(type: Data.self),
                   let img = UIImage(data: data) {
                    scanImage(img)
                }
                photoItem = nil
            }
        }
    }

    private func scanImage(_ image: UIImage) {
        sourceImage = image
        isScanning = true
        errorMessage = nil
        Task {
            defer { isScanning = false }
            do {
                let text = try await VisionOCRService.recognizeText(in: image)
                extractedText = text.isEmpty ? "(No text detected)" : text
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
