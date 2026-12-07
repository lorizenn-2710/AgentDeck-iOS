import SwiftUI
import UIKit
import ImageIO
import UniformTypeIdentifiers

enum ApprovalPolicy: String, CaseIterable, Identifiable {
    case auto = "Auto"
    case askOnDestructive = "Ask on Destructive"
    case fullAutonomous = "Full Autonomous"
    var id: Self { self }
}

struct ApprovalRequest: Identifiable {
    let id = UUID()
    let title: String
    let detail: String
}

@MainActor
final class AgentApproval: ObservableObject {
    @Published private(set) var request: ApprovalRequest?
    private var pending: CheckedContinuation<Bool, Never>?
    private var timeout: Task<Void, Never>?
    var canAuthorize: () -> Bool = { true }

    func authorize(title: String, detail: String, always: Bool = false) async -> Bool {
        guard !Task.isCancelled, canAuthorize() else { return false }
        let policy = UserDefaults.standard.string(forKey: "approvalPolicy")
        if policy == ApprovalPolicy.fullAutonomous.rawValue { return true }
        if !always && policy == ApprovalPolicy.auto.rawValue { return true }
        guard UIApplication.shared.applicationState == .active, pending == nil else { return false }
        let prompt = ApprovalRequest(title: title, detail: detail)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard !Task.isCancelled else { continuation.resume(returning: false); return }
                pending = continuation
                request = prompt
                timeout = Task { [weak self] in
                    do {
                        try await Task.sleep(for: .seconds(120))
                        if self?.request?.id == prompt.id { self?.resolve(false) }
                    } catch {}
                }
            }
        } onCancel: {
            Task { @MainActor in
                if self.request?.id == prompt.id { self.resolve(false) }
            }
        }
    }

    func resolve(_ granted: Bool) {
        let continuation = pending
        pending = nil
        request = nil
        timeout?.cancel()
        timeout = nil
        continuation?.resume(returning: granted && canAuthorize() && UIApplication.shared.applicationState == .active)
    }
}

extension WorkspaceStore {
    func saveImage(_ image: UIImage) throws -> ImageAttachment {
        let longest = max(image.size.width, image.size.height)
        guard longest > 0, longest.isFinite else { throw WorkspaceError.encodingFailed }
        let factor = min(1, 1600 / longest)
        let size = CGSize(width: max(1, image.size.width * factor), height: max(1, image.size.height * factor))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let resized = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.black.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        guard let bytes = resized.jpegData(compressionQuality: 0.82), bytes.count <= 3_000_000 else {
            throw WorkspaceError.encodingFailed
        }
        let item = ImageAttachment(id: UUID(), mimeType: "image/jpeg")
        try FileManager.default.createDirectory(at: attachmentsURL, withIntermediateDirectories: true)
        try bytes.write(to: imageURL(item), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        return item
    }

    func saveImageData(_ data: Data) throws -> ImageAttachment {
        guard data.count <= 30_000_000,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 1600
              ] as CFDictionary) else { throw WorkspaceError.encodingFailed }
        return try saveImage(UIImage(cgImage: image))
    }

}
