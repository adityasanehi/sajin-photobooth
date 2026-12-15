import Foundation
import CryptoKit

/// Admin PIN: salted SHA-256 in the Keychain, lockout state in UserDefaults (survives relaunch,
/// so killing the app doesn't reset the counter).
enum AdminPIN {
    static let defaultPIN = "2580"
    static let maxFailures = 5
    static let lockoutSeconds: TimeInterval = 60

    struct Lockout: Codable, Equatable {
        var failures = 0
        var lockedUntil: Date?
        /// Consecutive lockouts since the last success; each doubles the wait (60 s, 2 min, 4 min … 1 h).
        var lockouts = 0

        func remaining(now: Date) -> TimeInterval {
            guard let lockedUntil else { return 0 }
            return max(0, lockedUntil.timeIntervalSince(now))
        }

        mutating func record(success: Bool, now: Date) {
            if success { self = Lockout(); return }
            if remaining(now: now) == 0 { lockedUntil = nil }
            failures += 1
            if failures >= AdminPIN.maxFailures {
                failures = 0
                lockouts += 1
                lockedUntil = now.addingTimeInterval(min(3600, AdminPIN.lockoutSeconds * pow(2, Double(lockouts - 1))))
            }
        }
    }

    struct Record: Codable { var salt: Data; var hash: Data }

    static func hash(_ pin: String, salt: Data) -> Data {
        Data(SHA256.hash(data: salt + Data(pin.utf8)))
    }

    static func makeRecord(_ pin: String) -> Record {
        var salt = Data(count: 16)
        _ = salt.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, 16, $0.baseAddress!) }
        return Record(salt: salt, hash: hash(pin, salt: salt))
    }

    static func matches(_ pin: String, _ record: Record) -> Bool {
        // Constant-time compare.
        let candidate = hash(pin, salt: record.salt)
        guard candidate.count == record.hash.count else { return false }
        return zip(candidate, record.hash).reduce(0) { $0 | ($1.0 ^ $1.1) } == 0
    }

    // MARK: Persistence

    private static var record: Record {
        if let data = Keychain.data("adminPIN"), let r = try? JSONDecoder().decode(Record.self, from: data) { return r }
        let r = makeRecord(defaultPIN)
        store(r)
        return r
    }

    private static func store(_ r: Record) {
        Keychain.set(try? JSONEncoder().encode(r), for: "adminPIN")
    }

    static var lockout: Lockout {
        get { UserDefaults.standard.data(forKey: "admin.lockout").flatMap { try? JSONDecoder().decode(Lockout.self, from: $0) } ?? Lockout() }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: "admin.lockout") }
    }

    enum Result: Equatable { case ok, wrong(attemptsLeft: Int), locked(seconds: Int) }

    static func verify(_ pin: String, now: Date = Date()) -> Result {
        var l = lockout
        let left = l.remaining(now: now)
        if left > 0 { return .locked(seconds: Int(left.rounded(.up))) }
        let ok = matches(pin, record)
        l.record(success: ok, now: now)
        lockout = l
        if ok { return .ok }
        let r = l.remaining(now: now)
        return r > 0 ? .locked(seconds: Int(r.rounded(.up))) : .wrong(attemptsLeft: maxFailures - l.failures)
    }

    static func change(to pin: String) { store(makeRecord(pin)) }

    static var isDefault: Bool { matches(defaultPIN, record) }
}
