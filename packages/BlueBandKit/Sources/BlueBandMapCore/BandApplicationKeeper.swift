import Foundation

/// Decides when the iPhone opens the app on the Band again during navigation (ADR 0027). The Band
/// goes back to its watch face by itself; a rider who leaves the app twice in a row means it.
public struct BandApplicationKeeper: Sendable {
    /// Long enough to read a message on the Band.
    static let patience = 8.0
    /// An open app acknowledges within a second or two, also while a picture is on its way.
    static let silence = 12.0
    static let maximumTries = 3
    static let gapBetweenTries = 20.0
    static let wishSeconds = 60.0

    private var leftAt: Double?
    private var askedAt: Double?
    private var openedAt: Double?
    private var tries = 0
    /// When the app came back after the iPhone had opened it.
    private var returnedAt: Double?
    private var isLeftAlone = false

    public init() {}

    /// A message that needs an answer goes to the Band.
    public mutating func asked(now: Double) { askedAt = askedAt ?? now }

    /// Any answer. A page in the background may still answer, so this does not mean that it is visible.
    public mutating func answered(now: Double) {
        askedAt = nil
        if leftAt == nil, tries > 0 { returned(now: now) }
    }

    /// The page said that the Band shows something else.
    public mutating func left(now: Double) { leftAt = leftAt ?? now }

    /// The page is visible again, or a new one has started.
    public mutating func returned(now: Double) {
        returnedAt = tries > 0 ? now : isLeftAlone ? nil : returnedAt
        isLeftAlone = false
        leftAt = nil
        askedAt = nil
        openedAt = nil
        tries = 0
    }

    /// Whether to open the app now. A true answer counts as done.
    public mutating func shouldOpen(now: Double) -> Bool {
        guard !isLeftAlone, let awaySince = awaySince(now: now) else { return false }
        if let returnedAt, tries == 0, awaySince - returnedAt < Self.wishSeconds {
            isLeftAlone = true
            return false
        }
        guard tries < Self.maximumTries, now - (openedAt ?? -.infinity) >= Self.gapBetweenTries else { return false }
        tries += 1
        openedAt = now
        return true
    }

    private func awaySince(now: Double) -> Double? {
        if let leftAt { return now - leftAt >= Self.patience ? leftAt : nil }
        if let askedAt { return now - askedAt >= Self.silence ? askedAt : nil }
        return nil
    }
}
