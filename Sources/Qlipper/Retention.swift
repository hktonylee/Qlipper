import Foundation

struct Retention: Equatable, Sendable {
    var count: Int?
    var days: Int?

    init(count: Int? = nil, days: Int? = nil) {
        self.count = count
        self.days = days
    }

    init(defaults: UserDefaults) {
        let count = defaults.integer(forKey: "historyLimit")
        let days = defaults.integer(forKey: "historyDays")
        self.init(count: count > 0 ? count : nil, days: days > 0 ? days : nil)
    }

    static func parse(count: String, days: String) -> Retention? {
        guard count.isEmpty || (Int(count) ?? 0) > 0,
              days.isEmpty || (Int(days) ?? 0) > 0 else { return nil }
        return Retention(count: Int(count), days: Int(days))
    }

    func save(to defaults: UserDefaults) {
        defaults.set(count, forKey: "historyLimit")
        defaults.set(days, forKey: "historyDays")
    }

    func requiresConfirmation(over old: Retention) -> Bool {
        (count ?? Int.max) < (old.count ?? Int.max) || (days ?? Int.max) < (old.days ?? Int.max)
    }
}
