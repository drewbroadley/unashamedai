import Foundation

// MARK: - What gets logged
// Field names match the web app's JSON exactly, so a backup from one restores in the other.

public struct FoodEntry: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var icon: String
    public var name: String
    /// Minutes since midnight.
    public var min: Int
    public var tags: [String]

    public init(id: String = UUID().uuidString, icon: String, name: String, min: Int, tags: [String]) {
        self.id = id
        self.icon = icon
        self.name = name
        self.min = min
        self.tags = tags
    }
}

public struct TummyEntry: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var min: Int
    /// 0 happy, 1 grumbly, 2 grumpy, 3 volcanic.
    public var level: Int
    public var symptoms: [String]
    public var note: String

    public init(id: String = UUID().uuidString, min: Int, level: Int, symptoms: [String] = [], note: String = "") {
        self.id = id
        self.min = min
        self.level = level
        self.symptoms = symptoms
        self.note = note
    }
}

public struct PoopEntry: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var min: Int
    /// Bristol Stool Chart type, 1 to 7.
    public var type: Int
    public var rush: Bool
    public var blood: Bool
    public var note: String

    public init(id: String = UUID().uuidString, min: Int, type: Int, rush: Bool = false, blood: Bool = false, note: String = "") {
        self.id = id
        self.min = min
        self.type = type
        self.rush = rush
        self.blood = blood
        self.note = note
    }

    public var isTrouble: Bool { type <= 2 || type >= 6 }
}

public struct DayLog: Codable, Sendable, Equatable {
    public var dateKey: String
    public var foods: [FoodEntry]
    public var tummies: [TummyEntry]
    public var poops: [PoopEntry]

    public init(dateKey: String, foods: [FoodEntry] = [], tummies: [TummyEntry] = [], poops: [PoopEntry] = []) {
        self.dateKey = dateKey
        self.foods = foods
        self.tummies = tummies
        self.poops = poops
    }

    public var hasCheckin: Bool { !tummies.isEmpty || !poops.isEmpty }
    public var isEmpty: Bool { foods.isEmpty && !hasCheckin }
    public var isRough: Bool { tummies.contains { $0.level >= 2 } || poops.contains(where: \.isTrouble) }
    public var worstLevel: Int? { tummies.map(\.level).max() }
    public var hasBlood: Bool { poops.contains(where: \.blood) }
    public var hasUrgentSymptom: Bool { tummies.contains { $0.symptoms.contains { TummyData.shared.symptom($0)?.urgent != nil } } }
    /// Gus drops the gags when this is true.
    public var needsSafetyAdvice: Bool { hasBlood || hasUrgentSymptom }
}

public struct Usual: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var icon: String
    public var name: String
    public var tags: [String]

    public init(id: String = UUID().uuidString, icon: String, name: String, tags: [String]) {
        self.id = id
        self.icon = icon
        self.name = name
        self.tags = tags
    }
}

public struct TummySettings: Codable, Sendable, Equatable {
    public var windowHours: Int = 8
    /// Trigger ids on the naughty list.
    public var avoid: [String] = []
    public var welcomed: Bool = false

    public init() {}
}

public struct TummyDatabase: Codable, Sendable, Equatable {
    public var schemaVersion: Int = 1
    public var updatedAtISO: String = ""
    public var settings = TummySettings()
    /// Keyed by local calendar date, "YYYY-MM-DD".
    public var daysByDate: [String: DayLog] = [:]
    public var usuals: [Usual] = []

    public init() {}

    /// Decoding checks the shape. This checks the values, before a pasted backup is trusted.
    public var isValid: Bool {
        schemaVersion == 1 && settings.windowHours > 0 && daysByDate.allSatisfy { key, day in
            DayMath.isKey(key)
                && day.foods.allSatisfy { (0..<1440).contains($0.min) }
                && day.tummies.allSatisfy { (0...3).contains($0.level) && (0..<1440).contains($0.min) }
                && day.poops.allSatisfy { (1...7).contains($0.type) && (0..<1440).contains($0.min) }
        }
    }
}

// MARK: - Calendar days as whole numbers, so minutes compare across midnight

public enum DayMath {
    private static func calendar(_ zone: TimeZone) -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = zone
        return c
    }
    private static let utc = TimeZone(secondsFromGMT: 0)!

    private static func parts(_ key: String) -> [Int]? {
        let p = key.split(separator: "-").compactMap { Int($0) }
        return key.count == 10 && p.count == 3 && (1...12).contains(p[1]) && (1...31).contains(p[2]) ? p : nil
    }
    public static func isKey(_ key: String) -> Bool { parts(key) != nil }

    private static func format(_ date: Date, _ zone: TimeZone) -> String {
        let c = calendar(zone).dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 2000, c.month ?? 1, c.day ?? 1)
    }
    private static func date(_ key: String, _ zone: TimeZone) -> Date {
        guard let p = parts(key) else { return Date(timeIntervalSince1970: 0) }
        return calendar(zone).date(from: DateComponents(year: p[0], month: p[1], day: p[2])) ?? Date(timeIntervalSince1970: 0)
    }

    public static func number(_ key: String) -> Int { Int((date(key, utc).timeIntervalSince1970 / 86_400).rounded()) }
    public static func shift(_ key: String, by days: Int) -> String {
        format(Date(timeIntervalSince1970: Double(number(key) + days) * 86_400), utc)
    }
    public static func key(for date: Date = Date()) -> String { format(date, .current) }
    public static func localDate(_ key: String) -> Date { date(key, .current) }
    public static func minuteNow(_ date: Date = Date()) -> Int {
        let c = calendar(.current).dateComponents([.hour, .minute], from: date)
        return (c.hour ?? 0) * 60 + (c.minute ?? 0)
    }
}
