import Foundation

public struct ThirdPartyAppIdentity: Equatable, Sendable {
    public let packageName: String
    public let fingerprint: Data

    public init(packageName: String, fingerprint: Data) {
        self.packageName = packageName
        self.fingerprint = fingerprint
    }
}

/// One entry of the Band's installed quick-app list (Gadgetbridge `Rpk.rpkList`, command 20/0).
/// `identity.fingerprint` is the entry's `sha`, which the Band also reports in 20/6.
public struct ThirdPartyAppListEntry: Equatable, Sendable {
    public let identity: ThirdPartyAppIdentity
    public let name: String?
    public let versionCode: UInt64?

    public init(identity: ThirdPartyAppIdentity, name: String?, versionCode: UInt64? = nil) {
        self.identity = identity
        self.name = name
        self.versionCode = versionCode
    }
}

public enum ThirdPartyAppPacket: Equatable, Sendable {
    case statusRequest(ThirdPartyAppIdentity)
    case wearMessage(identity: ThirdPartyAppIdentity, content: Data)
}

public enum ThirdPartyAppCodec {
    public enum Error: Swift.Error, Equatable {
        case unexpectedCommand
        case missingField
        case invalidPackage
        case invalidFingerprint
    }

    public static func decode(_ command: BandCommand) throws -> ThirdPartyAppPacket {
        guard command.type == 20, command.bodyField == 22, let body = command.body else {
            throw Error.unexpectedCommand
        }
        let fields = try ProtoReader(data: body).allFields()
        switch command.subtype {
        case 6:
            guard let basicInfo = fields.firstBytes(field: 5) else { throw Error.missingField }
            return .statusRequest(try decodeIdentity(basicInfo))
        case 9:
            guard let rawMessage = fields.firstBytes(field: 9) else { throw Error.missingField }
            let message = try ProtoReader(data: rawMessage).allFields()
            guard let basicInfo = message.firstBytes(field: 1),
                  let content = message.firstBytes(field: 2) else {
                throw Error.missingField
            }
            return .wearMessage(identity: try decodeIdentity(basicInfo), content: content)
        default:
            throw Error.unexpectedCommand
        }
    }

    /// 20/0 with no body: asks the Band for its installed quick apps.
    public static let appListRequest = BandCommand(type: 20, subtype: 0)

    /// Decodes the 20/0 answer: `Rpk.rpkList(1)` holding repeated `RpkInfoList(1)` entries
    /// `{id(1), sha(2), versionCode(3), name(5)}`. Entries without an id or sha are skipped.
    public static func decodeAppList(_ command: BandCommand) throws -> [ThirdPartyAppListEntry] {
        guard command.type == 20, command.subtype == 0 else { throw Error.unexpectedCommand }
        guard command.bodyField == 22, let body = command.body,
              let rawList = try ProtoReader(data: body).allFields().firstBytes(field: 1) else { return [] }
        var entries: [ThirdPartyAppListEntry] = []
        for case let .bytes(number, rawEntry) in try ProtoReader(data: rawList).allFields() where number == 1 {
            guard let identity = try? decodeIdentity(rawEntry) else { continue }
            let fields = try ProtoReader(data: rawEntry).allFields()
            let name = fields.firstBytes(field: 5).flatMap { String(data: $0, encoding: .utf8) }
            entries.append(ThirdPartyAppListEntry(
                identity: identity,
                name: name,
                versionCode: fields.firstVarint(field: 3)
            ))
        }
        return entries
    }

    /// The Band app's start page (`router.entry` in its manifest) as a `LaunchInfo.uri`.
    public static let startPage = "/pages/index"

    /// 20/4 `launch_info(6) = {basic_info(1): {id, sha}, uri(2)}`: opens the quick app on the Band.
    /// The Band answers with 20/6 for the app, the same packet the app sends when the user opens it
    /// by hand. Field 2 is a page, not a package name; see ADR 0024.
    public static func launch(identity: ThirdPartyAppIdentity) -> BandCommand {
        var launch = ProtoWriter()
        launch.putBytes(field: 1, value: encodeIdentity(identity))
        launch.putString(field: 2, value: startPage)

        var thirdPartyApp = ProtoWriter()
        thirdPartyApp.putBytes(field: 6, value: launch.data)
        return BandCommand(type: 20, subtype: 4, bodyField: 22, body: thirdPartyApp.data)
    }

    public static func status(identity: ThirdPartyAppIdentity, connected: Bool) -> BandCommand {
        var phoneStatus = ProtoWriter()
        phoneStatus.putBytes(field: 1, value: encodeIdentity(identity))
        phoneStatus.putVarint(field: 2, value: connected ? 1 : 2)

        var thirdPartyApp = ProtoWriter()
        thirdPartyApp.putBytes(field: 8, value: phoneStatus.data)
        return BandCommand(type: 20, subtype: 7, bodyField: 22, body: thirdPartyApp.data)
    }

    public static func phoneMessage(identity: ThirdPartyAppIdentity, content: Data) -> BandCommand {
        var message = ProtoWriter()
        message.putBytes(field: 1, value: encodeIdentity(identity))
        message.putBytes(field: 2, value: content)

        var thirdPartyApp = ProtoWriter()
        thirdPartyApp.putBytes(field: 9, value: message.data)
        return BandCommand(type: 20, subtype: 8, bodyField: 22, body: thirdPartyApp.data)
    }

    /// One log line about a quick-app packet: names, counts and codes. The fingerprint and the
    /// message contents stay out, and text chosen by the Band is reduced to a safe alphabet.
    public static func summary(_ command: BandCommand) -> String {
        var parts = [summaryNames[command.subtype] ?? "subtype=\(command.subtype)"]
        if let body = command.body {
            parts.append((try? details(of: command.subtype, body: body)) ?? "malformed bytes=\(body.count)")
        }
        if let status = command.status { parts.append("status=\(status)") }
        return parts.joined(separator: " ")
    }

    /// One log line about an installed app; same limits as the packet summary.
    public static func summary(_ app: ThirdPartyAppListEntry) -> String {
        "app package=\(safeText(Data(app.identity.packageName.utf8)))"
            + (app.versionCode.map { " version=\($0)" } ?? "")
            + " shaBytes=\(app.identity.fingerprint.count)"
    }

    private static let summaryNames: [UInt32: String] = [
        0: "appList", 1: "prepareInstall", 2: "installResult", 3: "removeApp", 4: "launchApp",
        5: "permissions", 6: "requestPhoneStatus", 7: "phoneStatus", 8: "phoneMessage", 9: "wearMessage",
    ]

    private static func details(of subtype: UInt32, body: Data) throws -> String {
        let fields = try ProtoReader(data: body).allFields()
        switch subtype {
        case 0:
            guard let list = fields.firstBytes(field: 1) else { break }
            let apps = try ProtoReader(data: list).allFields().filter {
                if case .bytes(number: 1, value: _) = $0 { return true } else { return false }
            }
            return "apps=\(apps.count)"
        case 4:
            guard let launch = try fields.firstBytes(field: 6).map({ try ProtoReader(data: $0).allFields() }) else { break }
            let (package, sha) = try identitySummary(launch.firstBytes(field: 1))
            return "\(package) uri=\(safeText(launch.firstBytes(field: 2))) \(sha)"
        case 6:
            guard let identity = fields.firstBytes(field: 5) else { break }
            let (package, sha) = try identitySummary(identity)
            return "\(package) \(sha)"
        case 7:
            guard let status = try fields.firstBytes(field: 8).map({ try ProtoReader(data: $0).allFields() }) else { break }
            let (package, sha) = try identitySummary(status.firstBytes(field: 1))
            return "\(package) connection=\(status.firstVarint(field: 2).map(String.init) ?? "none") \(sha)"
        case 8, 9:
            guard let message = try fields.firstBytes(field: 9).map({ try ProtoReader(data: $0).allFields() }) else { break }
            return "\(try identitySummary(message.firstBytes(field: 1)).package) bytes=\(message.firstBytes(field: 2)?.count ?? 0)"
        default:
            break
        }
        return "bytes=\(body.count)"
    }

    private static func identitySummary(_ data: Data?) throws -> (package: String, sha: String) {
        let fields = try ProtoReader(data: data ?? Data()).allFields()
        return ("package=\(safeText(fields.firstBytes(field: 1)))", "shaBytes=\(fields.firstBytes(field: 2)?.count ?? 0)")
    }

    /// Package names and page paths need nothing beyond this alphabet, so nothing else is repeated.
    private static func safeText(_ data: Data?) -> String {
        let text = String(decoding: (data ?? Data()).prefix(64), as: UTF8.self)
        guard !text.isEmpty else { return "none" }
        return String(text.map { $0.isASCII && ($0.isLetter || $0.isNumber || "._-/".contains($0)) ? $0 : "?" })
    }

    private static func encodeIdentity(_ identity: ThirdPartyAppIdentity) -> Data {
        var writer = ProtoWriter()
        writer.putString(field: 1, value: identity.packageName)
        writer.putBytes(field: 2, value: identity.fingerprint)
        return writer.data
    }

    private static func decodeIdentity(_ data: Data) throws -> ThirdPartyAppIdentity {
        let fields = try ProtoReader(data: data).allFields()
        guard let packageData = fields.firstBytes(field: 1),
              let packageName = String(data: packageData, encoding: .utf8),
              !packageName.isEmpty else {
            throw Error.invalidPackage
        }
        guard let fingerprint = fields.firstBytes(field: 2), !fingerprint.isEmpty else {
            throw Error.invalidFingerprint
        }
        return ThirdPartyAppIdentity(packageName: packageName, fingerprint: fingerprint)
    }
}
