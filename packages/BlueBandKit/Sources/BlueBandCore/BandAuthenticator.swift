import Foundation
import BlueBandCrypto
import BlueBandProtocol

public struct AuthDeviceDescriptor: Equatable, Sendable {
    public let apiLevel: Float
    public let phoneName: String
    public let region: String

    public init(apiLevel: Float, phoneName: String, region: String) {
        self.apiLevel = apiLevel
        self.phoneName = phoneName
        self.region = region
    }

    public static var current: Self {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        let localeRegion = Locale.current.region?.identifier.uppercased() ?? "US"
        return Self(
            apiLevel: Float(version.majorVersion),
            phoneName: "BlueBandMap iPhone",
            region: localeRegion.count == 2 ? localeRegion : "US"
        )
    }
}

public struct AuthenticationResult: Equatable, Sendable {
    public let keys: SessionKeys
    /// The Band's own words about the sign-in, for the Debug log (`BandCommands.signInAnswer`).
    public let answer: String?

    public init(keys: SessionKeys, answer: String? = nil) {
        self.keys = keys
        self.answer = answer
    }
}

public enum BandAuthenticationError: Swift.Error, Equatable {
    case randomGenerationFailed
    case invalidPhoneNonce
    case hmacMismatch
    case rejected(status: UInt32)
    case disconnected
    /// The link ended after the phone said who it is and before the Band answered.
    case linkLost
    /// The limit passed after the phone said who it is, and the Band neither answered nor hung up.
    case unanswered
    /// The limit passed before that, for example because another app holds the Band's session.
    case timeout
}

public struct BandAuthenticator: Sendable {
    public typealias NonceGenerator = @Sendable () throws -> Data

    public let timeout: Duration
    public let nonceGenerator: NonceGenerator
    public let device: AuthDeviceDescriptor
    private let cipher: any AESBlockCipher

    public init(
        timeout: Duration = .seconds(10),
        nonceGenerator: NonceGenerator? = nil,
        device: AuthDeviceDescriptor = .current,
        cipher: any AESBlockCipher
    ) {
        self.timeout = timeout
        self.nonceGenerator = nonceGenerator ?? { BandAuthenticator.randomNonce() }
        self.device = device
        self.cipher = cipher
    }

    /// `onOtherSignIn` gets each 1/26 that arrives while our 1/27 waits for its answer. Another app
    /// on this phone is signing in then, and the 1/27 that ends our wait may be the answer to it.
    public func authenticate(
        authKey: AuthKey,
        transport: any BandTransportProtocol,
        platform: CompanionPlatform = .iOS,
        onOtherSignIn: @escaping @Sendable (BandCommand) -> Void = { _ in }
    ) async throws -> AuthenticationResult {
        try await withThrowingTaskGroup(of: AuthenticationResult.self) { group in
            group.addTask { [self] in
                try await runExchange(
                    authKey: authKey, transport: transport, platform: platform, onOtherSignIn: onOtherSignIn
                )
            }
            group.addTask { [timeout] in
                try await Task.sleep(for: timeout)
                throw BandAuthenticationError.timeout
            }
            do {
                guard let result = try await group.next() else { throw BandAuthenticationError.disconnected }
                group.cancelAll()
                return result
            } catch {
                // The group waits for the exchange before it returns, and an exchange that still
                // waits for the Band's session reply ends only when the transport closes.
                await transport.close()
                // One that was already waiting for the answer to 1/27 now ends as a lost link.
                if error as? BandAuthenticationError == .timeout,
                   case .failure(let ended)? = await group.nextResult(),
                   ended as? BandAuthenticationError == .linkLost {
                    throw BandAuthenticationError.unanswered
                }
                throw error
            }
        }
    }

    private func runExchange(
        authKey: AuthKey,
        transport: any BandTransportProtocol,
        platform: CompanionPlatform,
        onOtherSignIn: (BandCommand) -> Void
    ) async throws -> AuthenticationResult {
        try await transport.configure()
        var iterator = await transport.incoming().makeAsyncIterator()
        let phoneNonce = try nonceGenerator()
        guard phoneNonce.count == 16 else { throw BandAuthenticationError.invalidPhoneNonce }
        try await transport.send(channel: 1, opcode: 1, body: BandCommands.phoneNonce(phoneNonce).encode())

        let watch = try await nextWatchNonce(from: &iterator)
        let keys = try SessionCrypto.derive(authKey: authKey, phoneNonce: phoneNonce, watchNonce: watch.nonce)
        guard SessionCrypto.verifyWatchHMAC(watch.hmac, keys: keys, phoneNonce: phoneNonce, watchNonce: watch.nonce) else {
            throw BandAuthenticationError.hmacMismatch
        }

        let proof = SessionCrypto.hmacSHA256(message: phoneNonce + watch.nonce, key: keys.encryptKey)
        let info = BandCommands.authDeviceInfo(
            apiLevel: device.apiLevel,
            phoneName: device.phoneName,
            region: device.region,
            platform: platform
        )
        let encryptedInfo = try SessionCrypto.encryptCCM(
            info,
            key: keys.encryptKey,
            nonce: keys.encryptNonce + Data(repeating: 0, count: 8),
            tagLength: 4,
            cipher: cipher
        )
        try await transport.send(
            channel: 1,
            opcode: 1,
            body: BandCommands.authStep3(encryptedNonces: proof, encryptedDeviceInfo: encryptedInfo).encode()
        )
        let answer = try await waitForSuccess(from: &iterator, onOtherSignIn: onOtherSignIn)
        return AuthenticationResult(keys: keys, answer: answer)
    }

    private func nextWatchNonce(
        from iterator: inout AsyncThrowingStream<BandTransportMessage, Swift.Error>.AsyncIterator
    ) async throws -> WatchNonce {
        while let message = try await iterator.next() {
            guard message.channel == 1, message.opcode == 1,
                  let command = try? BandCommand.decode(message.body),
                  command.type == 1, command.subtype == 26 else { continue }
            return try BandCommands.parseWatchNonce(command)
        }
        try Task.checkCancellation()
        throw BandAuthenticationError.disconnected
    }

    private func waitForSuccess(
        from iterator: inout AsyncThrowingStream<BandTransportMessage, Swift.Error>.AsyncIterator,
        onOtherSignIn: (BandCommand) -> Void
    ) async throws -> String? {
        while true {
            let next: BandTransportMessage?
            do { next = try await iterator.next() } catch { throw BandAuthenticationError.linkLost }
            guard let message = next else {
                try Task.checkCancellation()
                throw BandAuthenticationError.linkLost
            }
            guard message.channel == 1, message.opcode == 1,
                  let command = try? BandCommand.decode(message.body), command.type == 1 else { continue }
            if command.subtype == 26 { onOtherSignIn(command) }
            guard command.subtype == 27 else { continue }
            if let status = try BandCommands.authStatus(command), status != 0 {
                throw BandAuthenticationError.rejected(status: status)
            }
            return BandCommands.signInAnswer(command)
        }
    }

    private static func randomNonce() -> Data {
        var generator = SystemRandomNumberGenerator()
        return Data((0..<16).map { _ in UInt8.random(in: .min ... .max, using: &generator) })
    }
}
