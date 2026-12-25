import XCTest
@testable import BlueBandCore

final class RememberingTrustedRPKStoreTests: XCTestCase {
    private let fingerprint = Data([1, 2, 3])

    func testTheAppOnTheBandMayStartAgainWhileTheIPhoneIsLocked() async throws {
        let keychain = LockableTrustStore(stored: fingerprint), store = RememberingTrustedRPKStore(keychain)
        let unlocked = try await store.trustedRPKFingerprint()
        XCTAssertEqual(unlocked, fingerprint)
        await keychain.lock()
        let locked = try await store.trustedRPKFingerprint()
        XCTAssertEqual(locked, fingerprint)
    }

    func testAFingerprintSavedInThisRunIsRememberedToo() async throws {
        let keychain = LockableTrustStore(stored: nil), store = RememberingTrustedRPKStore(keychain)
        let first = try await store.trustedRPKFingerprint()
        XCTAssertNil(first)
        try await store.saveTrustedRPKFingerprint(fingerprint)
        await keychain.lock()
        let remembered = try await store.trustedRPKFingerprint()
        XCTAssertEqual(remembered, fingerprint)
    }

    func testAResetForgetsTheRememberedFingerprint() async throws {
        let store = RememberingTrustedRPKStore(LockableTrustStore(stored: fingerprint))
        _ = try await store.trustedRPKFingerprint()
        try await store.resetTrustedRPKFingerprint()
        let afterReset = try await store.trustedRPKFingerprint()
        XCTAssertNil(afterReset)
    }

    func testWhatTheKeychainRefusesIsNeitherRememberedNorTakenForMissing() async throws {
        let keychain = LockableTrustStore(stored: fingerprint), store = RememberingTrustedRPKStore(keychain)
        await keychain.lock()
        // A missing fingerprint would make the session trust any package, so a refusal must stay an error.
        do { _ = try await store.trustedRPKFingerprint(); XCTFail("the refusal must reach the session") } catch {}
        do { try await store.saveTrustedRPKFingerprint(Data([9])); XCTFail("the refusal must reach the session") } catch {}
        await keychain.unlock()
        let stored = try await store.trustedRPKFingerprint()
        XCTAssertEqual(stored, fingerprint)
    }

    func testAResetWinsAgainstAReadThatIsStillRunning() async throws {
        let keychain = LockableTrustStore(stored: fingerprint), store = RememberingTrustedRPKStore(keychain)
        await keychain.holdReads()
        let reading = Task { try await store.trustedRPKFingerprint() }
        while await !keychain.isReading { await Task.yield() }
        try await store.resetTrustedRPKFingerprint()
        await keychain.releaseReads()
        _ = try await reading.value
        let afterReset = try await store.trustedRPKFingerprint()
        XCTAssertNil(afterReset)
    }
}

private actor LockableTrustStore: TrustedRPKStore {
    struct Locked: Error {}
    private var stored: Data?
    private var isLocked = false
    private var holdsReads = false
    private var reader: CheckedContinuation<Void, Never>?
    var isReading: Bool { reader != nil }

    init(stored: Data?) { self.stored = stored }
    func lock() { isLocked = true }
    func unlock() { isLocked = false }
    func holdReads() { holdsReads = true }
    func releaseReads() { holdsReads = false; reader?.resume(); reader = nil }

    func trustedRPKFingerprint() async throws -> Data? {
        if isLocked { throw Locked() }
        let value = stored
        if holdsReads { await withCheckedContinuation { reader = $0 } }
        return value
    }
    func saveTrustedRPKFingerprint(_ fingerprint: Data) async throws {
        if isLocked { throw Locked() }
        stored = fingerprint
    }
    func resetTrustedRPKFingerprint() async throws { stored = nil }
}
