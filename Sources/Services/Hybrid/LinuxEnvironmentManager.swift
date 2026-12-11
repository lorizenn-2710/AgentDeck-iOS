import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Combine
import CryptoKit

struct LinuxImageDescriptor: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var engine: String
    var distribution: String
    var architecture: String
    var version: String
    var size: Int64
    var sha256: String
    var url: String
    var note: String
}

struct LinuxEnvironmentManifest: Codable {
    var schema: Int
    var images: [LinuxImageDescriptor]
}

struct InstalledLinuxEnvironment: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var imageID: String
    var distribution: String
    var version: String
    var installedAt: Date
    var isDefault: Bool
    var sizeBytes: Int64? = nil

    var rootRelativePath: String { "environments/\(id)/root" }
}

@MainActor
final class LinuxEnvironmentManager: ObservableObject {
    static let manifestURL = URL(string: "https://github.com/lorizenn-2710/AgentDeck-iOS/releases/download/linux-images-v1/environments.json")!

    @Published private(set) var images: [LinuxImageDescriptor] = []
    @Published private(set) var environments: [InstalledLinuxEnvironment] = []
    @Published private(set) var busyMessage: String?
    @Published private(set) var lastError: String?
    @Published private(set) var downloadFraction: Double = 0
    @Published private(set) var downloadSpeed: Double = 0
    @Published private(set) var downloadRemaining: TimeInterval?

    let baseURL: URL
    let workspaceURL: URL
    let homeURL: URL
    private let fm = FileManager.default
    private var engines: [String: IshEngine] = [:]
    private var downloader: BackgroundDownloader?

    private var environmentsURL: URL { baseURL.appendingPathComponent("environments", isDirectory: true) }
    private var downloadsURL: URL { baseURL.appendingPathComponent("downloads", isDirectory: true) }
    private var exportsURL: URL { baseURL.appendingPathComponent("exports", isDirectory: true) }
    private var installedURL: URL { baseURL.appendingPathComponent("installed.json") }

    init(workspaceURL: URL, homeURL: URL) {
        let documents = fm.urls(for: .documentDirectory, in: .userDomainMask).first!
        self.baseURL = documents.appendingPathComponent("Linux", isDirectory: true)
        self.workspaceURL = workspaceURL
        self.homeURL = homeURL
        ensureDirectories()
        loadInstalled()
        loadBundledManifest()
    }

    private func ensureDirectories() {
        for url in [baseURL, environmentsURL, downloadsURL, exportsURL] {
            try? fm.createDirectory(at: url, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            var mutable = url
            try? mutable.setResourceValues(values)
        }
    }

    private func loadInstalled() {
        guard let data = try? Data(contentsOf: installedURL),
              let decoded = try? JSONDecoder().decode([InstalledLinuxEnvironment].self, from: data) else {
            environments = []
            return
        }
        environments = decoded.sorted { $0.installedAt > $1.installedAt }
    }

    private func saveInstalled() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(environments) {
            try? data.write(to: installedURL, options: .atomic)
        }
    }

    private func loadBundledManifest() {
        guard let url = Bundle.main.url(forResource: "environments", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let manifest = try? JSONDecoder().decode(LinuxEnvironmentManifest.self, from: data) else {
            images = []
            return
        }
        images = manifest.images
    }

    func refreshManifest() async {
        busyMessage = "Đang tải danh mục môi trường…"
        defer { busyMessage = nil }
        do {
            var request = URLRequest(url: Self.manifestURL)
            request.timeoutInterval = 30
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                throw HybridError.engineUnavailable("Máy chủ danh mục trả mã \((response as? HTTPURLResponse)?.statusCode ?? 0).")
            }
            let manifest = try JSONDecoder().decode(LinuxEnvironmentManifest.self, from: data)
            guard !manifest.images.isEmpty else {
                throw HybridError.engineUnavailable("Danh mục rỗng.")
            }
            images = manifest.images
        } catch {
            if images.isEmpty {
                lastError = "Chưa tải được danh mục image: \(error.localizedDescription). Kiểm tra mạng hoặc build lại với Resources/environments.json."
            }
        }
    }

    func availableImages() -> [LinuxImageDescriptor] { images }

    func isInstalled(_ image: LinuxImageDescriptor) -> Bool {
        environments.contains { $0.imageID == image.id || $0.id == image.id }
    }

    func install(_ image: LinuxImageDescriptor) async {
        guard !image.url.isEmpty else {
            lastError = "Image ‘\(image.name)’ chưa có URL trong danh mục."
            return
        }
        guard !isInstalled(image) else { return }
        lastError = nil
        downloadFraction = 0
        downloadSpeed = 0
        downloadRemaining = nil
        busyMessage = "Đang kiểm tra dung lượng trống…"

        let required = max(image.size * 3, 128 * 1024 * 1024)
        let freeBytes = availableDiskBytes()
        guard freeBytes > required else {
            lastError = "Cần khoảng \(ByteCountFormatter.string(fromByteCount: required, countStyle: .file)) nhưng chỉ còn \(ByteCountFormatter.string(fromByteCount: freeBytes, countStyle: .file))."
            busyMessage = nil
            return
        }

        do {
            busyMessage = "Đang tải \(image.name)…"
            let (temporary, downloadedBytes) = try await download(image)
            guard downloadedBytes == image.size || image.size == 0 else {
                throw HybridError.engineUnavailable("Tải thiếu: \(downloadedBytes)/\(image.size) byte.")
            }
            busyMessage = "Đang kiểm SHA-256…"
            let digest = try sha256(of: temporary)
            guard digest.caseInsensitiveCompare(image.sha256) == .orderedSame else {
                try? fm.removeItem(at: temporary)
                throw HybridError.engineUnavailable("SHA-256 không khớp. Image có thể bị hỏng; thử tải lại.")
            }

            busyMessage = "Đang giải nén \(image.name)…"
            let staging = environmentsURL.appendingPathComponent(".staging-\(image.id)", isDirectory: true)
            try? fm.removeItem(at: staging)
            try fm.createDirectory(at: staging, withIntermediateDirectories: true)
            var errorPointer: UnsafeMutablePointer<CChar>?
            let rc = temporary.path.withCString { source in
                staging.path.withCString { destination in
                    agentdeck_untar_gz(source, destination, &errorPointer)
                }
            }
            let message = errorPointer.map { String(cString: $0) }
            if let errorPointer { free(errorPointer) }
            guard rc == 0 else {
                throw HybridError.engineUnavailable("Giải nén thất bại: \(message ?? "lỗi không rõ")")
            }
            let root = staging.appendingPathComponent("root", isDirectory: true)
            try fm.createDirectory(at: root, withIntermediateDirectories: true)
            try fm.moveItem(at: staging.appendingPathComponent("data"), to: root.appendingPathComponent("data"))
            try fm.moveItem(at: staging.appendingPathComponent("meta.db"), to: root.appendingPathComponent("meta.db"))
            try? fm.removeItem(at: staging)

            let identifier = image.id + "-" + String(Int(Date().timeIntervalSince1970))
            let finalRoot = environmentsURL.appendingPathComponent(identifier, isDirectory: true)
            try fm.createDirectory(at: finalRoot, withIntermediateDirectories: true)
            try fm.moveItem(at: root, to: finalRoot.appendingPathComponent("root"))
            let env = InstalledLinuxEnvironment(
                id: identifier,
                name: image.name,
                imageID: image.id,
                distribution: image.distribution,
                version: image.version,
                installedAt: Date(),
                isDefault: environments.isEmpty,
                sizeBytes: image.size
            )
            environments.append(env)
            saveInstalled()
            try? fm.removeItem(at: temporary)
            busyMessage = nil
            downloadFraction = 1
        } catch {
            lastError = error.localizedDescription
            busyMessage = nil
        }
    }

    private func download(_ image: LinuxImageDescriptor) async throws -> (URL, Int64) {
        guard let url = URL(string: image.url) else {
            throw HybridError.engineUnavailable("URL image không hợp lệ.")
        }
        let destination = downloadsURL.appendingPathComponent("\(image.id).tar.gz")
        try? fm.removeItem(at: destination)
        let expected = image.size
        var request = URLRequest(url: url)
        request.timeoutInterval = 120

        return try await withCheckedThrowingContinuation { continuation in
            let downloader = BackgroundDownloader(
                destination: destination,
                expectedBytes: expected,
                progress: { [weak self] fraction, speed, remaining in
                    Task { @MainActor in
                        self?.downloadFraction = fraction
                        self?.downloadSpeed = speed
                        self?.downloadRemaining = remaining
                    }
                },
                completion: { [weak self] result in
                    Task { @MainActor in
                        self?.downloader = nil
                    }
                    continuation.resume(with: result)
                }
            )
            self.downloader = downloader
            downloader.start(request: request)
        }
    }

    private func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let chunk = try handle.read(upToCount: 1024 * 1024) ?? Data()
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    func engine(for environment: InstalledLinuxEnvironment? = nil) -> IshEngine? {
        let target = environment ?? defaultEnvironment
        guard let target else { return nil }
        let root = baseURL.appendingPathComponent(target.rootRelativePath, isDirectory: true)
        guard fm.fileExists(atPath: root.appendingPathComponent("meta.db").path) else { return nil }
        if let existing = engines[target.id] { return existing }
        let engine = IshEngine(id: target.id, rootURL: root, workspaceURL: workspaceURL, homeURL: homeURL)
        engines[target.id] = engine
        return engine
    }

    var defaultEnvironment: InstalledLinuxEnvironment? {
        environments.first(where: \.isDefault) ?? environments.first
    }

    func run(_ command: String, stdin: Data? = nil, cwd: String = "", environment: [String: String] = [:]) async throws -> EngineResult {
        guard let engine = engine() else { throw HybridError.noEnvironment }
        return try await engine.run(command, stdin: stdin, cwd: cwd, environment: environment)
    }

    func hasCommand(_ name: String) async -> Bool {
        guard let engine = engine() else { return false }
        return await engine.pathContains(name)
    }

    func invalidateCommandCache() {
        engines.values.forEach { $0.invalidateCommandCache() }
    }

    func installPackages(_ packages: [String]) async throws -> EngineResult {
        guard let engine = engine() else { throw HybridError.noEnvironment }
        return try await engine.install(packages: packages)
    }

    func setDefault(_ environment: InstalledLinuxEnvironment) {
        for index in environments.indices {
            environments[index].isDefault = environments[index].id == environment.id
        }
        saveInstalled()
    }

    func rename(_ environment: InstalledLinuxEnvironment, to name: String) {
        guard let index = environments.firstIndex(where: { $0.id == environment.id }) else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        environments[index].name = trimmed
        saveInstalled()
    }

    func delete(_ environment: InstalledLinuxEnvironment) async {
        if let engine = engines[environment.id] {
            await engine.shutdown()
        }
        engines[environment.id] = nil
        try? fm.removeItem(at: environmentsURL.appendingPathComponent(environment.id, isDirectory: true))
        environments.removeAll { $0.id == environment.id }
        if !environments.isEmpty && !environments.contains(where: \.isDefault) {
            environments[0].isDefault = true
        }
        saveInstalled()
    }

    func snapshot(_ environment: InstalledLinuxEnvironment) throws -> URL {
        let source = baseURL.appendingPathComponent(environment.rootRelativePath, isDirectory: true)
        let name = "snapshot-\(environment.id)-\(Int(Date().timeIntervalSince1970))"
        let destination = environmentsURL.appendingPathComponent(name, isDirectory: true)
        try fm.copyItem(at: source, to: destination)
        return destination
    }

    func latestSnapshot(for environment: InstalledLinuxEnvironment) -> URL? {
        guard let items = try? fm.contentsOfDirectory(at: environmentsURL, includingPropertiesForKeys: [.contentModificationDateKey]) else {
            return nil
        }
        return items
            .filter { $0.lastPathComponent.hasPrefix("snapshot-\(environment.id)-") }
            .sorted {
                let lhs = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                let rhs = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return lhs > rhs
            }
            .first
    }

    func export(_ environment: InstalledLinuxEnvironment) throws -> URL {
        let source = baseURL.appendingPathComponent(environment.rootRelativePath, isDirectory: true)
        let name = "agentdeck-\(environment.id).tar.gz"
        let destination = exportsURL.appendingPathComponent(name)
        try? fm.removeItem(at: destination)
        var errorPointer: UnsafeMutablePointer<CChar>?
        let rc = source.path.withCString { sourcePointer in
            destination.path.withCString { destinationPointer in
                agentdeck_tar_gz(sourcePointer, destinationPointer, &errorPointer)
            }
        }
        let message = errorPointer.map { String(cString: $0) }
        if let errorPointer { free(errorPointer) }
        guard rc == 0 else {
            throw HybridError.engineUnavailable("Xuất môi trường thất bại: \(message ?? "lỗi không rõ")")
        }
        return destination
    }

    func importArchive(from archive: URL, name: String) throws -> InstalledLinuxEnvironment {
        let accessed = archive.startAccessingSecurityScopedResource()
        defer { if accessed { archive.stopAccessingSecurityScopedResource() } }
        let staging = environmentsURL.appendingPathComponent(".import-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        var errorPointer: UnsafeMutablePointer<CChar>?
        let rc = archive.path.withCString { source in
            staging.path.withCString { destination in
                agentdeck_untar_gz(source, destination, &errorPointer)
            }
        }
        let message = errorPointer.map { String(cString: $0) }
        if let errorPointer { free(errorPointer) }
        guard rc == 0 else {
            try? fm.removeItem(at: staging)
            throw HybridError.engineUnavailable("Nhập môi trường thất bại: \(message ?? "archive không hợp lệ")")
        }
        let root = staging.appendingPathComponent("root", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        do {
            try fm.moveItem(at: staging.appendingPathComponent("data"), to: root.appendingPathComponent("data"))
            try fm.moveItem(at: staging.appendingPathComponent("meta.db"), to: root.appendingPathComponent("meta.db"))
        } catch {
            try? fm.removeItem(at: staging)
            throw HybridError.engineUnavailable("Archive thiếu data/ hoặc meta.db của fakefs iSH.")
        }
        let identifier = "import-" + String(Int(Date().timeIntervalSince1970))
        let finalRoot = environmentsURL.appendingPathComponent(identifier, isDirectory: true)
        try fm.createDirectory(at: finalRoot, withIntermediateDirectories: true)
        try fm.moveItem(at: root, to: finalRoot.appendingPathComponent("root"))
        try? fm.removeItem(at: staging)
        let env = InstalledLinuxEnvironment(
            id: identifier,
            name: name.isEmpty ? "Môi trường nhập" : name,
            imageID: identifier,
            distribution: "alpine",
            version: "?",
            installedAt: Date(),
            isDefault: environments.isEmpty,
            sizeBytes: nil
        )
        environments.append(env)
        saveInstalled()
        return env
    }

    func restore(_ environment: InstalledLinuxEnvironment, from snapshot: URL) throws {
        let root = baseURL.appendingPathComponent(environment.rootRelativePath, isDirectory: true)
        try? fm.removeItem(at: root)
        try fm.copyItem(at: snapshot, to: root)
        engines[environment.id] = nil
    }

    func rootBytes(_ environment: InstalledLinuxEnvironment) -> Int64 {
        let root = baseURL.appendingPathComponent(environment.rootRelativePath, isDirectory: true)
        guard let enumerator = fm.enumerator(at: root, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in enumerator {
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            total += Int64(size)
        }
        return total
    }

    func availableDiskBytes() -> Int64 {
        let values = try? baseURL.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage ?? 0
    }
}

private final class BackgroundDownloader: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let destination: URL
    private let expectedBytes: Int64
    private let progress: (Double, Double, TimeInterval?) -> Void
    private let completion: (Result<(URL, Int64), Error>) -> Void
    private var session: URLSession?
    private var startedAt = Date()
    private var lastUpdate = Date.distantPast
    private var finished = false

    init(destination: URL, expectedBytes: Int64,
         progress: @escaping (Double, Double, TimeInterval?) -> Void,
         completion: @escaping (Result<(URL, Int64), Error>) -> Void) {
        self.destination = destination
        self.expectedBytes = expectedBytes
        self.progress = progress
        self.completion = completion
    }

    func start(request: URLRequest) {
        let configuration = URLSessionConfiguration.background(withIdentifier: "com.astrix.agentdeck.linux-download.\(UUID().uuidString)")
        configuration.isDiscretionary = false
        configuration.sessionSendsLaunchEvents = true
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
        self.session = session
        startedAt = Date()
        session.downloadTask(with: request).resume()
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        let now = Date()
        guard now.timeIntervalSince(lastUpdate) > 0.25 else { return }
        lastUpdate = now
        let expected = expectedBytes > 0 ? expectedBytes : totalBytesExpectedToWrite
        let fraction = expected > 0 ? min(1, Double(totalBytesWritten) / Double(expected)) : 0
        let elapsed = max(0.1, now.timeIntervalSince(startedAt))
        let speed = Double(totalBytesWritten) / elapsed
        let remaining = speed > 0 && expected > totalBytesWritten ? Double(expected - totalBytesWritten) / speed : nil
        progress(fraction, speed, remaining)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard !finished else { return }
        finished = true
        do {
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.moveItem(at: location, to: destination)
            let size = Int64((try? destination.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            completion(.success((destination, size)))
        } catch {
            completion(.failure(error))
        }
        session.finishTasksAndInvalidate()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error, !finished else { return }
        finished = true
        completion(.failure(error))
        session.finishTasksAndInvalidate()
    }
}
