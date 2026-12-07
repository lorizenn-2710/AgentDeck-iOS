import Foundation

enum AuditCategory: String, Codable, CaseIterable {
    case agent
    case tool
    case plugin
    case camera
    case workspace
    case system
}

struct AuditLogEntry: Codable, Identifiable, Equatable {
    var id: UUID
    var timestamp: Date
    var category: AuditCategory
    var summary: String
    var detail: String
    var isError: Bool

    init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        category: AuditCategory,
        summary: String,
        detail: String = "",
        isError: Bool = false
    ) {
        self.id = id
        self.timestamp = timestamp
        self.category = category
        self.summary = summary
        self.detail = detail
        self.isError = isError
    }
}

enum CameraLensChoice: String, Codable, CaseIterable, Identifiable {
    case backWide = "back_wide"
    case backUltraWide = "back_ultrawide"
    case front = "front"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .backWide: return "Back Wide"
        case .backUltraWide: return "Back Ultra-Wide"
        case .front: return "Front"
        }
    }
}

enum VideoQualityChoice: String, Codable, CaseIterable, Identifiable {
    case hd1080p = "1080p"
    case uhd4K = "4K"

    var id: String { rawValue }
    var label: String { rawValue }
}

struct CameraSettings: Codable, Equatable {
    var lens: CameraLensChoice = .backWide
    var quality: VideoQualityChoice = .hd1080p
    var frameRate: Int = 30
    var recordAudio: Bool = true
    var autoBlackoutOnRecord: Bool = true
    var useProximitySensor: Bool = true
    var autoSaveToPhotos: Bool = false
    var hapticFeedback: Bool = true
    var disablePreviewDuringBlackout: Bool = true
}

struct RecordingItem: Identifiable, Equatable {
    var id: String { url.lastPathComponent }
    var url: URL
    var fileName: String
    var createdAt: Date
    var sizeBytes: Int64
    var durationSeconds: Double
}

struct WorkspaceFileItem: Identifiable, Equatable {
    var id: String { relativePath }
    var relativePath: String
    var name: String
    var isDirectory: Bool
    var sizeBytes: Int64
    var modifiedAt: Date
}
