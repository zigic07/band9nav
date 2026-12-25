import Foundation
import BlueBandProtocol

public struct BandLogEntry: Equatable, Sendable {
    public let sequence: Int
    public let date: Date
    public let stage: String
    public let detail: String

    public init(sequence: Int, date: Date, stage: String, detail: String) {
        self.sequence = sequence
        self.date = date
        self.stage = stage
        self.detail = detail
    }
}

/// The latest sign-ins and quick-app packets (type 20), kept in memory for the owner to read and
/// export. It holds names, counts, codes and error categories only: never keys, nonces,
/// fingerprints, device identifiers or message contents.
public final class BandLog: @unchecked Sendable {
    public static let capacity = 200

    /// Yields after the log changed. A burst of packets collapses into one element.
    public let changes: AsyncStream<Void>
    private let signal: AsyncStream<Void>.Continuation
    private let lock = NSLock()
    private var entries: [BandLogEntry] = []
    private var lastSequence = 0
    private var messageCounts: [String: Int] = [:]

    init() {
        var made: AsyncStream<Void>.Continuation!
        changes = AsyncStream(bufferingPolicy: .bufferingNewest(1)) { made = $0 }
        signal = made
    }

    deinit { signal.finish() }

    public func snapshot() -> [BandLogEntry] {
        lock.lock()
        defer { lock.unlock() }
        return entries
    }

    func write(_ stage: String, _ detail: String) {
        lock.lock()
        lastSequence += 1
        entries.append(BandLogEntry(sequence: lastSequence, date: Date(), stage: stage, detail: detail))
        if entries.count > Self.capacity { entries.removeFirst(entries.count - Self.capacity) }
        lock.unlock()
        signal.yield()
    }

    func signIn(_ platform: CompanionPlatform, answer: String? = nil, error: Swift.Error? = nil) {
        lock.lock()
        messageCounts.removeAll()
        lock.unlock()
        let result = error.map { "result=failed reason=\(Self.reason($0))" } ?? "result=ok"
        write("signIn", "identity=\(platform) \(result)" + (answer.map { " \($0)" } ?? ""))
    }

    func sent(_ command: BandCommand) { packet("tx", command) }

    func received(_ command: BandCommand) {
        // Our own sign-in is over whenever this runs, so another app on this phone is signing in.
        if command.type == 1, command.subtype == 26 || command.subtype == 27 {
            write("rx 1/\(command.subtype)", "signInAnswer")
            return
        }
        packet("rx", command)
        guard command.type == 20, command.subtype == 0,
              let apps = try? ThirdPartyAppCodec.decodeAppList(command) else { return }
        for app in apps { write("rx 20/0", ThirdPartyAppCodec.summary(app)) }
    }

    func refused(_ command: BandCommand, error: Swift.Error) {
        packet("refused", command, reason: Self.reason(error))
    }

    func failed(_ command: BandCommand, error: Swift.Error) {
        packet("failed", command, reason: Self.reason(error))
    }

    /// App messages (20/8, 20/9) flow many times a second while a map streams, so only number 1,
    /// 10, 100 and every 1000th of a connection gets a line; everything else is always written.
    private func packet(_ direction: String, _ command: BandCommand, reason: String? = nil) {
        guard command.type == 20 else { return }
        let stage = "\(direction) 20/\(command.subtype)"
        var detail = (reason.map { "reason=\($0) " } ?? "") + ThirdPartyAppCodec.summary(command)
        if command.subtype == 8 || command.subtype == 9 {
            lock.lock()
            let count = messageCounts[stage, default: 0] + 1
            messageCounts[stage] = count
            lock.unlock()
            guard [1, 10, 100].contains(count) || count.isMultiple(of: 1_000) else { return }
            detail += " count=\(count)"
        }
        write(stage, detail)
    }

    /// The error's case name. A payload may hold text from the Band, so only status codes are repeated.
    static func reason(_ error: Swift.Error) -> String {
        switch error {
        case let BandAuthenticationError.rejected(status), let BandSessionError.rejected(status):
            return "rejected status=\(status)"
        default:
            let mirror = Mirror(reflecting: error)
            guard mirror.displayStyle == .enum else { return "\(type(of: error))" }
            return mirror.children.first?.label ?? "\(error)"
        }
    }
}
