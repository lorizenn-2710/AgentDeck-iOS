import Foundation

struct RoutePreferences: Codable {
    var overrides: [String: String] = [:]
    var preferRemote: Bool = false
}

final class RouteStore {
    private let url: URL
    private(set) var preferences = RoutePreferences()

    init(documentsURL: URL) {
        let directory = documentsURL.appendingPathComponent(".agentdeck", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        self.url = directory.appendingPathComponent("route.json")
        if let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode(RoutePreferences.self, from: data) {
            preferences = decoded
        }
    }

    func override(for command: String) -> EngineKind? {
        guard let raw = preferences.overrides[command] else { return nil }
        return EngineKind(rawValue: raw)
    }

    func setOverride(_ kind: EngineKind?, for command: String) {
        if let kind {
            preferences.overrides[command] = kind.rawValue
        } else {
            preferences.overrides.removeValue(forKey: command)
        }
        save()
    }

    func setPreferRemote(_ value: Bool) {
        preferences.preferRemote = value
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(preferences) {
            try? data.write(to: url, options: .atomic)
        }
    }
}

struct RouteDecision {
    let kind: EngineKind
    let reason: String
}

/// Quyết định nơi chạy một lệnh. Không tự chạy lệnh, chỉ trả quyết định.
final class CommandRouter {
    private let store: RouteStore

    init(store: RouteStore) {
        self.store = store
    }

    var preferRemote: Bool { store.preferences.preferRemote }

    func decision(for command: String,
                  builtin: Bool,
                  nativeAvailable: Bool,
                  emulatedAvailable: Bool,
                  remoteAvailable: Bool,
                  interactive: Bool) -> RouteDecision? {
        if builtin {
            return RouteDecision(kind: .native, reason: "builtin")
        }
        if let forced = store.override(for: command) {
            switch forced {
            case .native where nativeAvailable:
                return RouteDecision(kind: .native, reason: "route.json")
            case .emulated where emulatedAvailable:
                return RouteDecision(kind: .emulated, reason: "route.json")
            case .remote where remoteAvailable:
                return RouteDecision(kind: .remote, reason: "route.json")
            default:
                break
            }
        }
        if interactive && emulatedAvailable {
            return RouteDecision(kind: .emulated, reason: "lệnh tương tác cần PTY")
        }
        if nativeAvailable {
            return RouteDecision(kind: .native, reason: "native catalog")
        }
        if emulatedAvailable {
            return RouteDecision(kind: .emulated, reason: "đã cài trong môi trường Linux")
        }
        if remoteAvailable && store.preferences.preferRemote {
            return RouteDecision(kind: .remote, reason: "ưu tiên máy từ xa")
        }
        return nil
    }

    func force(_ kind: EngineKind, for command: String) {
        store.setOverride(kind, for: command)
    }

    func clearOverride(for command: String) {
        store.setOverride(nil, for: command)
    }

    func allOverrides() -> [String: String] {
        store.preferences.overrides
    }

    func setPreferRemote(_ value: Bool) {
        store.setPreferRemote(value)
    }
}
