import Foundation

public enum Verdict: String, Sendable, CaseIterable {
    case prime, maybe, unclear, thin, innocent
    public var isFlagged: Bool { self == .prime || self == .maybe }
    var order: Int { Self.allCases.firstIndex(of: self) ?? 0 }
}

public struct Suspect: Sendable, Identifiable {
    /// A trigger id, or a food's name for single foods.
    public let id: String
    public let hits, n, otherHits, otherN: Int
    public let lift: Double
    public let verdict: Verdict
    /// Usual minutes between the meal and the trouble.
    public let delay: Int?
    public let symptoms: [String]
    /// Other suspects that were there nearly every time, so one of them may be the real culprit.
    public var mates: [String] = []
}

public struct Investigation: Sendable {
    public let suspects: [Suspect]
    public let foods: [Suspect]
    public let judged, waiting, rough: Int
}

/// Works out which foods tend to turn up before trouble. Mirrors `investigate` in index.html.
public enum Detective {
    static let mealGap = 45

    struct Meal {
        let at: Int
        var tags: Set<String> = []
        var names: Set<String> = []
    }
    struct Judged {
        let meal: Meal
        let bad: Bool
        let delay: Int
        let symptoms: [String]
    }
    struct Checkin {
        let at: Int
        let bad: Bool
        let symptoms: [String]
    }

    static func meals(_ days: [String: DayLog]) -> [Meal] {
        var all: [(at: Int, food: FoodEntry)] = []
        for key in days.keys.sorted() {
            for f in days[key]!.foods { all.append((DayMath.number(key) * 1440 + f.min, f)) }
        }
        all.sort { $0.at < $1.at }
        var out: [Meal] = []
        for (at, food) in all {
            if out.isEmpty || at - out[out.count - 1].at > mealGap { out.append(Meal(at: at)) }
            out[out.count - 1].tags.formUnion(food.tags)
            out[out.count - 1].names.insert(food.name)
        }
        return out
    }

    static func checkins(_ days: [String: DayLog]) -> [Checkin] {
        days.flatMap { key, d -> [Checkin] in
            let base = DayMath.number(key) * 1440
            return d.tummies.map { Checkin(at: base + $0.min, bad: $0.level >= 2, symptoms: $0.symptoms) }
                + d.poops.map { Checkin(at: base + $0.min, bad: $0.isTrouble, symptoms: []) }
        }.sorted { $0.at < $1.at }
    }

    /// Fisher's exact test, one-sided: how likely is a split this lopsided if the food made no difference?
    static func luck(_ hits: Int, _ n: Int, _ otherHits: Int, _ otherN: Int) -> Double {
        func lf(_ k: Int) -> Double { k < 2 ? 0 : (2...k).reduce(0.0) { $0 + log(Double($1)) } }
        func choose(_ a: Int, _ b: Int) -> Double { lf(a) - lf(b) - lf(a - b) }
        let bad = hits + otherHits
        var p = 0.0
        for k in hits...max(hits, min(n, bad)) where bad - k <= otherN {
            p += exp(choose(n, k) + choose(otherN, bad - k) - choose(n + otherN, bad))
        }
        return p
    }

    static func judge(_ hits: Int, _ n: Int, _ otherHits: Int, _ otherN: Int) -> (lift: Double, verdict: Verdict) {
        let lift = Double(hits + 1) / Double(n + 2) - Double(otherHits + 1) / Double(otherN + 2)
        let p = luck(hits, n, otherHits, otherN)
        if n < 3 || otherN < 3 { return (lift, .thin) }
        if n >= 5, hits >= 3, lift >= 0.25, p < 0.01 { return (lift, .prime) }
        if hits >= 2, lift >= 0.15, p < 0.08 { return (lift, .maybe) }
        if n >= 5, lift <= 0.05 { return (lift, .innocent) }
        return (lift, .unclear)
    }

    /// For each trigger: how often trouble followed meals with it, against meals without it.
    /// A meal only counts once there's a tummy or poop check-in inside the window after it.
    public static func investigate(_ days: [String: DayLog], windowHours: Int) -> Investigation {
        let window = windowHours * 60, logs = checkins(days), all = meals(days)
        var judged: [Judged] = []
        for m in all {
            let after = logs.filter { $0.at >= m.at && $0.at <= m.at + window }
            if after.isEmpty { continue }
            let bad = after.filter(\.bad)
            judged.append(Judged(meal: m, bad: !bad.isEmpty, delay: bad.first.map { $0.at - m.at } ?? 0, symptoms: bad.flatMap(\.symptoms)))
        }

        func line(_ id: String, _ has: (Judged) -> Bool) -> Suspect {
            let with = judged.filter(has), without = judged.filter { !has($0) }, bad = with.filter(\.bad)
            let otherHits = without.filter(\.bad).count
            var count: [String: Int] = [:]
            for m in bad { for s in Set(m.symptoms) { count[s, default: 0] += 1 } }
            let delays = bad.map(\.delay).sorted()
            let result = judge(bad.count, with.count, otherHits, without.count)
            return Suspect(
                id: id, hits: bad.count, n: with.count, otherHits: otherHits, otherN: without.count,
                lift: result.lift, verdict: result.verdict,
                delay: delays.isEmpty ? nil : delays[(delays.count - 1) / 2],
                symptoms: count.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.prefix(3).map(\.key)
            )
        }
        func ranked(_ list: [Suspect]) -> [Suspect] {
            list.sorted { a, b in
                if a.verdict.order != b.verdict.order { return a.verdict.order < b.verdict.order }
                return a.lift != b.lift ? a.lift > b.lift : a.id < b.id
            }
        }

        var suspects = ranked(TummyData.shared.triggers.map { t in line(t.id) { $0.meal.tags.contains(t.id) } }.filter { $0.n > 0 })
        let flagged = suspects.filter(\.verdict.isFlagged)
        for i in suspects.indices where suspects[i].verdict.isFlagged {
            let s = suspects[i]
            suspects[i].mates = flagged.filter { t in
                guard t.id != s.id else { return false }
                let both = judged.filter { $0.meal.tags.contains(s.id) && $0.meal.tags.contains(t.id) }.count
                return Double(both) / Double(s.n) >= 0.8
            }.map(\.id)
        }
        let names = judged.reduce(into: Set<String>()) { $0.formUnion($1.meal.names) }
        let foods = ranked(names.map { name in line(name) { $0.meal.names.contains(name) } }.filter(\.verdict.isFlagged))
        return Investigation(suspects: suspects, foods: Array(foods.prefix(5)), judged: judged.count,
                             waiting: all.count - judged.count, rough: judged.filter(\.bad).count)
    }
}
