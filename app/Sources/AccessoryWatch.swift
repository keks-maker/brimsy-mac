import Foundation
import notify

/// Sagt, wenn macOS bei Zubehör mit Akku etwas Neues weiß (Meldungen von
/// powerd), zusammengefasst zu höchstens einem Lauf. Ohne Meldung geschieht nichts.
final class AccessoryWatch {
    var onDue: () -> Void = {}

    /// Wie in der Vorlage (`SETTLE_S`): auf die übrigen Meldungen warten.
    static let settle: TimeInterval = 1
    /// Ein neuer Stand allein kommt, wie in der Vorlage (`wake_round`), erst,
    /// wenn der letzte Lauf alt ist (`STALE_AFTER_S`).
    static let stale: TimeInterval = 60

    /// `urgent`: angesteckt oder Kabel/Laden, das gilt sofort.
    struct Name {
        var name: String
        var urgent: Bool
    }
    static let system = [
        Name(name: "com.apple.system.accpowersources.attach", urgent: true),
        Name(name: "com.apple.system.accpowersources.source", urgent: true),
        Name(name: "com.apple.system.accpowersources.timeremaining", urgent: false),
    ]

    private let names: [Name]
    private var tokens: [Int32] = []
    private var work: DispatchWorkItem?
    private var due: TimeInterval?
    private var last: TimeInterval?

    init(names: [Name] = AccessoryWatch.system) {
        self.names = names
    }

    /// Wann der Lauf zu einer Meldung dran ist (Sekunden seit dem Start des Macs).
    static func time(now: TimeInterval, last: TimeInterval?, urgent: Bool) -> TimeInterval {
        let soon = now + settle
        guard !urgent, let last else { return soon }
        return max(soon, last + stale)
    }

    func start() {
        guard tokens.isEmpty else { return }
        for entry in names {
            var token: Int32 = 0
            let status = notify_register_dispatch(entry.name, &token, .main) { [weak self] _ in
                self?.heard(urgent: entry.urgent)
            }
            if status == UInt32(NOTIFY_STATUS_OK) { tokens.append(token) }
        }
    }

    func stop() {
        tokens.forEach { notify_cancel($0) }
        tokens = []
        work?.cancel()
        (work, due, last) = (nil, nil, nil)
    }

    private func heard(urgent: Bool) {
        let now = ProcessInfo.processInfo.systemUptime
        let at = Self.time(now: now, last: last, urgent: urgent)
        // Ein früher anstehender Lauf deckt diese Meldung mit ab.
        if let due, due <= at { return }
        work?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            (work, due) = (nil, nil)
            last = ProcessInfo.processInfo.systemUptime
            onDue()
        }
        (work, due) = (item, at)
        DispatchQueue.main.asyncAfter(deadline: .now() + (at - now), execute: item)
    }
}
