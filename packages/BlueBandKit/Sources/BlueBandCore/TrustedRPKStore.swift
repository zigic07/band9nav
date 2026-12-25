import Foundation

public protocol TrustedRPKStore: Sendable {
    func trustedRPKFingerprint() async throws -> Data?
    func saveTrustedRPKFingerprint(_ fingerprint: Data) async throws
    func resetTrustedRPKFingerprint() async throws
}

/// Keeps the fingerprint that this run of the app has read or saved. The Keychain item is unreadable
/// while the iPhone is locked, and just then the app on the Band may start again (ADR 0027).
public actor RememberingTrustedRPKStore: TrustedRPKStore {
    private let store: any TrustedRPKStore
    private var known: Data?
    private var resets = 0

    public init(_ store: any TrustedRPKStore) { self.store = store }

    public func trustedRPKFingerprint() async throws -> Data? {
        if let known { return known }
        let owner = resets
        let stored = try await store.trustedRPKFingerprint()
        if owner == resets { known = stored }
        return stored
    }

    public func saveTrustedRPKFingerprint(_ fingerprint: Data) async throws {
        let owner = resets
        try await store.saveTrustedRPKFingerprint(fingerprint)
        if owner == resets { known = fingerprint }
    }

    public func resetTrustedRPKFingerprint() async throws {
        resets += 1
        known = nil
        try await store.resetTrustedRPKFingerprint()
    }
}

public protocol BlueBandClock: Sendable {
    func sleep(for duration: Duration) async throws
}

public struct ContinuousBlueBandClock: BlueBandClock {
    public init() {}
    public func sleep(for duration: Duration) async throws {
        try await ContinuousClock().sleep(for: duration)
    }
}
