import Foundation
import BlueBandCrypto
import BlueBandProtocol

public typealias BandTransportFactory = @Sendable (any BandLink) -> any BandTransportProtocol

/// Outcome of asking the Band to open the paired quick app.
public enum BandApplicationLaunchResult: Equatable, Sendable {
    /// The app is installed and the launch command was sent; its 20/6 status request follows.
    case launched
    /// The Band answered the app list, but the expected package is not installed.
    case notInstalled
    /// The Band did not answer the app list in time.
    case noAnswer
}

public actor BandSession {
    private let central: any BandCentralProtocol
    private let authenticator: BandAuthenticator
    private let cipher: any AESBlockCipher
    private let trustedRPKStore: any TrustedRPKStore
    private let expectedPackage: String
    private let proofTimeout: Duration
    private let transportFactory: BandTransportFactory
    /// Sign-ins and quick-app packets of this app run, for the Debug log.
    public nonisolated let log = BandLog()
    private var transport: (any BandTransportProtocol)?
    private var keys: SessionKeys?
    private var interconnect: InterconnectSession?
    private var receiverTask: Task<Void, Never>?
    private var currentState: SessionState = .idle
    private var performanceObserver: BandPerformanceObserver?
    private var appListContinuation: AsyncStream<[ThirdPartyAppListEntry]>.Continuation?
    private var installedAppIdentity: ThirdPartyAppIdentity?

    public func setPerformanceObserver(_ observer: BandPerformanceObserver?) async {
        performanceObserver = observer
        await interconnect?.setPerformanceObserver(observer)
        if let measured = transport as? BandTransport { await measured.setPerformanceObserver(observer) }
    }

    public init(
        central: any BandCentralProtocol,
        authenticator: BandAuthenticator,
        cipher: any AESBlockCipher,
        trustedRPKStore: any TrustedRPKStore,
        expectedPackage: String = "dev.lordierclaw.bluebandmap.band",
        proofTimeout: Duration = .seconds(10),
        transportFactory: @escaping BandTransportFactory = { BandTransport(link: $0) }
    ) {
        self.central = central
        self.authenticator = authenticator
        self.cipher = cipher
        self.trustedRPKStore = trustedRPKStore
        self.expectedPackage = expectedPackage
        self.proofTimeout = proofTimeout
        self.transportFactory = transportFactory
    }

    public func state() -> SessionState { currentState }

    /// CoreBluetooth waits for an absent Band without end; `linkLimit` bounds that wait.
    public func connect(candidate: BandCandidate, authKey: AuthKey, linkLimit: Duration? = nil) async throws {
        try await signIn(as: .iOS, candidate: candidate, authKey: authKey, linkLimit: linkLimit)
    }

    /// Signs in once as an Android phone, stays for `hold`, then closes the link. Band 9 firmware
    /// 2.3.98 is reported to open an app that an iPhone installed only after such a session
    /// (ADR 0025). The Band may hang up by itself once it knows the identity; that counts as a
    /// visit. The caller connects again as usual afterwards.
    public func visitAsAndroid(
        candidate: BandCandidate,
        authKey: AuthKey,
        hold: Duration = .seconds(3),
        linkLimit: Duration? = nil
    ) async throws {
        do {
            try await signIn(as: .android, candidate: candidate, authKey: authKey, linkLimit: linkLimit)
        } catch let error as BandAuthenticationError where error == .linkLost || error == .unanswered {
            try Task.checkCancellation()
            log.write("visit", "identity=android result=\(BandLog.reason(error))")
            return
        }
        guard let transport, let keys else { throw BandSessionError.disconnected }
        let cipher = cipher, log = log
        let visit = await withTaskGroup(of: [String]?.self) { group in
            group.addTask { await Self.watchVisit(transport: transport, keys: keys, cipher: cipher, log: log) }
            group.addTask {
                try? await Task.sleep(for: hold)
                return nil
            }
            let endedByBand = await group.next() ?? nil
            // A write that the Band never answers ends only when the transport closes.
            await transport.close()
            group.cancelAll()
            if let endedByBand { return (result: "linkLost", answered: endedByBand) }
            return (result: "held", answered: (await group.next() ?? nil) ?? [])
        }
        await disconnect()
        try Task.checkCancellation()
        let answered = visit.answered.isEmpty ? "none" : visit.answered.joined(separator: ",")
        log.write("visit", "identity=android result=\(visit.result) answered=\(answered)")
    }

    /// Asks what Navil asks right after its Android sign-in (ADR 0025), and returns when the link
    /// ends. Firmware 2.3.98 is reported not to answer 20/0 here, so nothing waits for one,
    /// and a question that cannot be sent does not end the visit. Returns the questions that the
    /// Band answered without an error status, which it does only for a phone that it signed in.
    private static func watchVisit(
        transport: any BandTransportProtocol,
        keys: SessionKeys,
        cipher: any AESBlockCipher,
        log: BandLog
    ) async -> [String] {
        let questions = [ThirdPartyAppCodec.appListRequest, BandCommands.batteryRequest, BandCommands.deviceInfoRequest]
        for command in questions {
            try? await sendLogged(command, transport: transport, keys: keys, cipher: cipher, log: log)
        }
        var answered: [String] = []
        do {
            for try await message in await transport.incoming() {
                guard let plaintext = try? plaintext(of: message, keys: keys, cipher: cipher),
                      let command = try? BandCommand.decode(plaintext) else { continue }
                log.received(command)
                let name = "\(command.type)/\(command.subtype)"
                if questions.contains(where: { $0.type == command.type && $0.subtype == command.subtype }),
                   (command.status ?? 0) == 0, !answered.contains(name) { answered.append(name) }
            }
        } catch {}
        return answered
    }

    private static func plaintext(
        of message: BandTransportMessage,
        keys: SessionKeys,
        cipher: any AESBlockCipher
    ) throws -> Data? {
        guard message.channel == 1 else { return nil }
        switch message.opcode {
        case 1: return message.body
        case 2: return try SessionCrypto.cryptCTR(message.body, key: keys.decryptKey, cipher: cipher)
        default: return nil
        }
    }

    private func signIn(
        as platform: CompanionPlatform,
        candidate: BandCandidate,
        authKey: AuthKey,
        linkLimit: Duration?
    ) async throws {
        guard transport == nil else { throw BandSessionError.alreadyConnected }
        currentState = .connecting
        do {
            for attempt in 0..<2 {
                let link = try await openLink(id: candidate.id, limit: linkLimit)
                currentState = .configuringSpp
                let candidateTransport = transportFactory(link)
                if let measured = candidateTransport as? BandTransport { await measured.setPerformanceObserver(performanceObserver) }
                do {
                    currentState = .authenticating
                    let result = try await authenticator.authenticate(
                        authKey: authKey, transport: candidateTransport, platform: platform,
                        onOtherSignIn: { [log] in log.received($0) }
                    )
                    transport = candidateTransport
                    keys = result.keys
                    currentState = .readingDeviceProof
                    log.signIn(platform, answer: result.answer)
                    return
                } catch BandAuthenticationError.hmacMismatch where attempt == 0 {
                    log.signIn(platform, error: BandAuthenticationError.hmacMismatch)
                    continue
                }
            }
            throw BandAuthenticationError.hmacMismatch
        } catch {
            currentState = .idle
            log.signIn(platform, error: error)
            throw error
        }
    }

    private func openLink(id: UUID, limit: Duration?) async throws -> any BandLink {
        guard let limit else { return try await central.connect(id: id) }
        let connecting = Task { [central] in try await central.connect(id: id) }
        let timer = Task {
            try await Task.sleep(for: limit)
            connecting.cancel()
        }
        defer { timer.cancel() }
        do {
            return try await withTaskCancellationHandler {
                try await connecting.value
            } onCancel: {
                connecting.cancel()
            }
        } catch is CancellationError {
            try Task.checkCancellation()
            throw BandSessionError.unreachable
        }
    }

    public func requestProofData() async throws -> BandSnapshot {
        guard let transport, let keys else { throw BandSessionError.notConnected }
        currentState = .readingDeviceProof
        do {
            let proof = try await withThrowingTaskGroup(of: (snapshot: BandSnapshot, early: [BandCommand]).self) { group in
                let cipher = cipher, log = log
                group.addTask {
                    try await Self.readProofData(transport: transport, keys: keys, cipher: cipher, log: log)
                }
                group.addTask { [proofTimeout] in
                    try await Task.sleep(for: proofTimeout)
                    throw BandSessionError.timeout
                }
                do {
                    guard let result = try await group.next() else { throw BandSessionError.disconnected }
                    group.cancelAll()
                    return result
                } catch {
                    // A write that the Band never answers ends only when the transport closes.
                    await transport.close()
                    throw error
                }
            }
            startInterconnect(transport: transport, keys: keys, early: proof.early)
            currentState = .waitingForRpk
            return proof.snapshot
        } catch {
            log.write("deviceProof", "result=failed reason=\(BandLog.reason(error))")
            await clearAndClose(transport)
            throw error
        }
    }

    public func interconnectEvents() async -> AsyncStream<InterconnectEvent> {
        guard let interconnect else { return AsyncStream { $0.finish() } }
        return await interconnect.events()
    }

    @discardableResult
    public func send(topic: String, body: [String: JSONValue]) async throws -> String {
        guard let interconnect else { throw BandSessionError.notConnected }
        return try await interconnect.send(topic: topic, body: body)
    }

    @discardableResult
    public func sendAwaitingAcknowledgement(topic: String, body: [String: JSONValue]) async throws -> String {
        guard let interconnect else { throw BandSessionError.notConnected }
        return try await interconnect.sendAwaitingAcknowledgement(topic: topic, body: body)
    }

    /// Opens the quick app on the Band, the way the official companion does: list the installed
    /// apps (20/0) once per connection to learn the app's sha, then send 20/4. Subsequent calls
    /// on the same connection reuse the verified identity (from 20/0 or 20/6) and send 20/4
    /// directly so re-opening a closed app needs no extra round trip.
    public func launchApplication(timeout: Duration = .seconds(5)) async throws -> BandApplicationLaunchResult {
        guard let transport, let keys, let session = interconnect else { throw BandSessionError.notConnected }
        if let identity = installedAppIdentity {
            try await sendEncrypted(ThirdPartyAppCodec.launch(identity: identity), transport: transport, keys: keys)
            return .launched
        }
        var made: AsyncStream<[ThirdPartyAppListEntry]>.Continuation!
        let lists = AsyncStream<[ThirdPartyAppListEntry]>(bufferingPolicy: .bufferingNewest(1)) { made = $0 }
        let continuation: AsyncStream<[ThirdPartyAppListEntry]>.Continuation = made
        appListContinuation?.finish()
        appListContinuation = continuation
        let timer = Task {
            try? await Task.sleep(for: timeout)
            continuation.finish()
        }
        defer {
            timer.cancel()
            continuation.finish()
        }
        try await sendEncrypted(ThirdPartyAppCodec.appListRequest, transport: transport, keys: keys)
        var received: [ThirdPartyAppListEntry]?
        for await entries in lists {
            received = entries
            break
        }
        // The wait ends with the connection as well, and that is no silence of the Band.
        guard interconnect === session, !Task.isCancelled else {
            log.write("launch", "result=failed reason=disconnected")
            throw BandSessionError.disconnected
        }
        guard let received else {
            log.write("launch", "result=noAnswer")
            return .noAnswer
        }
        guard let app = received.first(where: { $0.identity.packageName == expectedPackage }) else {
            log.write("launch", "result=notInstalled")
            return .notInstalled
        }
        installedAppIdentity = app.identity
        try await sendEncrypted(ThirdPartyAppCodec.launch(identity: app.identity), transport: transport, keys: keys)
        return .launched
    }

    private static func handle(
        _ command: BandCommand,
        session: InterconnectSession,
        owner: BandSession?,
        log: BandLog
    ) async {
        if command.subtype == 0 {
            do {
                let apps = try ThirdPartyAppCodec.decodeAppList(command)
                // An error status without an app is a refusal, not a Band without apps.
                await owner?.receivedAppList(apps.isEmpty && (command.status ?? 0) != 0 ? nil : apps)
            } catch { log.refused(command, error: error) }
            return
        }
        // Only 20/6 and 20/9 need an answer; the "rx" log line is all other subtypes get.
        guard command.subtype == 6 || command.subtype == 9 else { return }
        do {
            let packet = try ThirdPartyAppCodec.decode(command)
            try await session.receive(packet)
            if case let .statusRequest(identity) = packet {
                await owner?.markApplicationReady(identity: identity, for: session)
            }
        } catch {
            // Reject malformed, unexpected, or untrusted app packets without
            // surrendering the authenticated Band transport.
            log.refused(command, error: error)
        }
    }

    private func receivedAppList(_ entries: [ThirdPartyAppListEntry]?) {
        if let entries { appListContinuation?.yield(entries) }
        appListContinuation?.finish()
        appListContinuation = nil
    }

    private func sendEncrypted(
        _ command: BandCommand,
        transport: any BandTransportProtocol,
        keys: SessionKeys
    ) async throws {
        try await Self.sendLogged(command, transport: transport, keys: keys, cipher: cipher, log: log)
    }

    private static func sendLogged(
        _ command: BandCommand,
        transport: any BandTransportProtocol,
        keys: SessionKeys,
        cipher: any AESBlockCipher,
        log: BandLog
    ) async throws {
        do {
            let encrypted = try SessionCrypto.cryptCTR(command.encode(), key: keys.encryptKey, cipher: cipher)
            try await transport.send(channel: 1, opcode: 2, body: encrypted)
            log.sent(command)
        } catch {
            log.failed(command, error: error)
            throw error
        }
    }

    public func disconnect() async {
        currentState = .disconnecting
        appListContinuation?.finish()
        appListContinuation = nil
        installedAppIdentity = nil
        receiverTask?.cancel()
        receiverTask = nil
        // Before the first suspension, so that nothing that waited takes the session for a live one.
        let activeInterconnect = interconnect
        interconnect = nil
        await activeInterconnect?.disconnect()
        let activeTransport = transport
        transport = nil
        keys = nil
        await activeTransport?.close()
        currentState = .idle
    }

    private func startInterconnect(transport: any BandTransportProtocol, keys: SessionKeys, early: [BandCommand]) {
        guard interconnect == nil else { return }
        let cipher = cipher, log = log
        let session = InterconnectSession(
            expectedPackage: expectedPackage,
            trustedRPKStore: trustedRPKStore,
            performanceObserver: performanceObserver
        ) { command in
            try await Self.sendLogged(command, transport: transport, keys: keys, cipher: cipher, log: log)
        }
        interconnect = session
        receiverTask = Task { [weak self, transport, keys, session, cipher, log] in
            for command in early { await Self.handle(command, session: session, owner: self, log: log) }
            let incoming = await transport.incoming()
            do {
                for try await message in incoming {
                    guard !Task.isCancelled,
                          let plaintext = try Self.plaintext(of: message, keys: keys, cipher: cipher),
                          let command = try? BandCommand.decode(plaintext) else { continue }
                    log.received(command)
                    if command.type == 20 { await Self.handle(command, session: session, owner: self, log: log) }
                }
            } catch {}
            guard !Task.isCancelled else { return }
            await session.transportDisconnected()
            await self?.receiverTerminated(session: session, transport: transport)
        }
    }

    private func markApplicationReady(identity: ThirdPartyAppIdentity, for session: InterconnectSession) {
        guard interconnect === session else { return }
        installedAppIdentity = identity
        currentState = .applicationReady
    }

    private func receiverTerminated(
        session: InterconnectSession,
        transport activeTransport: any BandTransportProtocol
    ) async {
        guard interconnect === session else { return }
        log.write("link", "result=lost")
        appListContinuation?.finish()
        appListContinuation = nil
        installedAppIdentity = nil
        receiverTask = nil
        interconnect = nil
        transport = nil
        keys = nil
        currentState = .idle
        await activeTransport.close()
    }

    private func clearAndClose(_ activeTransport: any BandTransportProtocol) async {
        appListContinuation?.finish()
        appListContinuation = nil
        installedAppIdentity = nil
        receiverTask?.cancel()
        receiverTask = nil
        interconnect = nil
        transport = nil
        keys = nil
        currentState = .idle
        await activeTransport.close()
    }

    /// Also returns the status requests (20/6) that came in between. A Band sends one right after
    /// the sign-in for an app that is already open, and may not repeat it.
    private static func readProofData(
        transport: any BandTransportProtocol,
        keys: SessionKeys,
        cipher: any AESBlockCipher,
        log: BandLog
    ) async throws -> (snapshot: BandSnapshot, early: [BandCommand]) {
        var iterator = await transport.incoming().makeAsyncIterator()
        for command in [BandCommands.deviceInfoRequest, BandCommands.deviceStateRequest, BandCommands.batteryRequest] {
            let encrypted = try SessionCrypto.cryptCTR(command.encode(), key: keys.encryptKey, cipher: cipher)
            try await transport.send(channel: 1, opcode: 2, body: encrypted)
        }
        var snapshot = BandSnapshot()
        var early: [BandCommand] = []
        var hasInfo = false
        var hasBattery = false
        while let message = try await iterator.next() {
            guard let plaintext = try plaintext(of: message, keys: keys, cipher: cipher),
                  let command = try? BandCommand.decode(plaintext) else { continue }
            log.received(command)
            if command.type == 20, command.subtype == 6 { early.append(command) }
            guard command.type == 2 else { continue }
            if let status = command.status, status != 0 { throw BandSessionError.rejected(status: status) }
            switch command.subtype {
            case 1:
                let battery = try BandBattery.decode(command)
                snapshot.batteryLevel = battery.level
                snapshot.batteryState = battery.state
                hasBattery = true
            case 2:
                let info = try BandDeviceInfo.decode(command)
                snapshot.model = info.model
                snapshot.firmware = info.firmware
                hasInfo = true
            default: continue
            }
            if hasInfo && hasBattery { return (snapshot, early) }
        }
        try Task.checkCancellation()
        throw BandSessionError.disconnected
    }
}
