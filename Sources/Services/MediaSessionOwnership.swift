@MainActor
final class MediaSessionOwnership {
    enum Owner { case audio, camera }
    private(set) var owner: Owner?

    func acquire(_ requested: Owner) -> Bool {
        guard owner == nil || owner == requested else { return false }
        owner = requested
        return true
    }

    func release(_ previous: Owner) {
        if owner == previous { owner = nil }
    }
}
