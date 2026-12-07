import Foundation
import ImageIO
import Vision
import UIKit

enum VisionOCRService {
    @MainActor
    static func thumbnail(from data: Data) throws -> UIImage {
        guard data.count <= 30_000_000, let source = CGImageSourceCreateWithData(data as CFData, nil),
              let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 3_000
              ] as CFDictionary) else { throw CocoaError(.fileReadCorruptFile) }
        return UIImage(cgImage: cgImage)
    }

    @MainActor
    static func recognizeText(in image: UIImage) async throws -> String {
        let source: UIImage
        let longest = max(image.size.width, image.size.height)
        guard longest.isFinite, longest > 0 else { throw CocoaError(.fileReadCorruptFile) }
        if longest * image.scale > 3_000 || image.cgImage == nil {
            let factor = min(1, 3_000 / longest)
            let size = CGSize(width: max(1, image.size.width * factor), height: max(1, image.size.height * factor))
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            source = UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
        } else {
            source = image
        }
        guard let cgImage = source.cgImage else { throw CocoaError(.fileReadCorruptFile) }
        let orientation: CGImagePropertyOrientation
        switch source.imageOrientation {
        case .up: orientation = .up
        case .down: orientation = .down
        case .left: orientation = .left
        case .right: orientation = .right
        case .upMirrored: orientation = .upMirrored
        case .downMirrored: orientation = .downMirrored
        case .leftMirrored: orientation = .leftMirrored
        case .rightMirrored: orientation = .rightMirrored
        @unknown default: orientation = .up
        }
        let work = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            let supported = try request.supportedRecognitionLanguages()
            let preferred = ["vi-VN", "en-US"].filter { supported.contains($0) }
            if !preferred.isEmpty { request.recognitionLanguages = preferred }
            let handler = VNImageRequestHandler(cgImage: cgImage, orientation: orientation, options: [:])
            try handler.perform([request])
            try Task.checkCancellation()
            return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
        }
        return try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
    }
}
