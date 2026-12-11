import Foundation
let docs = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("router-test-\(UUID().uuidString)")
try FileManager.default.createDirectory(at: docs, withIntermediateDirectories: true)
let store = RouteStore(documentsURL: docs)
let router = CommandRouter(store: store)
func expect(_ actual: EngineKind?, _ expected: EngineKind?, _ label: String) {
    if actual != expected { print("FAIL \(label): \(String(describing: actual)) != \(String(describing: expected))"); exit(1) }
}
expect(router.decision(for: "ls", builtin: true, nativeAvailable: true, emulatedAvailable: true, remoteAvailable: true, interactive: false)?.kind, .native, "builtin")
expect(router.decision(for: "awk", builtin: false, nativeAvailable: true, emulatedAvailable: true, remoteAvailable: true, interactive: false)?.kind, .native, "native")
expect(router.decision(for: "gcc", builtin: false, nativeAvailable: false, emulatedAvailable: true, remoteAvailable: true, interactive: false)?.kind, .emulated, "emulated")
expect(router.decision(for: "htop", builtin: false, nativeAvailable: false, emulatedAvailable: true, remoteAvailable: true, interactive: true)?.kind, .emulated, "interactive")
expect(router.decision(for: "missing", builtin: false, nativeAvailable: false, emulatedAvailable: false, remoteAvailable: true, interactive: false)?.kind, nil, "missing")
router.force(.emulated, for: "awk")
expect(router.decision(for: "awk", builtin: false, nativeAvailable: true, emulatedAvailable: true, remoteAvailable: true, interactive: false)?.kind, .emulated, "override")
router.setPreferRemote(true)
expect(router.decision(for: "gcc", builtin: false, nativeAvailable: false, emulatedAvailable: false, remoteAvailable: true, interactive: false)?.kind, .remote, "remote")
print("ROUTER_TESTS_OK")
