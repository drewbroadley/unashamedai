import Foundation
import Observation

@Observable
public final class TummyStore {
    public private(set) var db: TummyDatabase
    /// The person's own log, kept safe here while the demo is on show.
    private var parked: TummyDatabase?
    public private(set) var saveFailed = false
    @ObservationIgnored private let url: URL?

    public var isDemo: Bool { parked != nil }

    public init(url: URL? = TummyStore.defaultURL()) {
        self.url = url
        db = TummyDatabase()
        guard let url, let data = try? Data(contentsOf: url) else { return }
        if let saved = Self.decode(data) {
            db = saved
        } else {
            // Never overwrite a log we can't read. Move it aside so it can be recovered.
            let stamp = Int(Date().timeIntervalSince1970)
            try? FileManager.default.moveItem(at: url, to: url.deletingPathExtension().appendingPathExtension("unreadable-\(stamp).json"))
        }
    }

    public static func defaultURL() -> URL? {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?.appendingPathComponent("tummy-grumbles-v1.json")
    }
    private static func decode(_ data: Data) -> TummyDatabase? {
        guard let d = try? JSONDecoder().decode(TummyDatabase.self, from: data), d.isValid else { return nil }
        return d
    }

    private func save() {
        db.updatedAtISO = ISO8601DateFormatter().string(from: Date())
        guard !isDemo, let url else { return }
        do {
            try JSONEncoder().encode(db).write(to: url, options: .atomic)
            saveFailed = false
        } catch {
            saveFailed = true
        }
    }

    // MARK: Reading

    public func day(_ key: String) -> DayLog { db.daysByDate[key] ?? DayLog(dateKey: key) }
    public func isAvoiding(_ id: String) -> Bool { db.settings.avoid.contains(id) }
    public func investigate() -> Investigation { Detective.investigate(db.daysByDate, windowHours: db.settings.windowHours) }

    /// Foods logged three or more times that aren't usuals yet.
    public func regulars() -> [Usual] {
        var seen: [String: (food: FoodEntry, count: Int)] = [:]
        for key in db.daysByDate.keys.sorted() {
            for f in db.daysByDate[key]!.foods { seen[f.name, default: (f, 0)].count += 1 }
        }
        let have = Set(db.usuals.map(\.name))
        return seen.values.filter { $0.count >= 3 && !have.contains($0.food.name) }
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0.food.name < $1.food.name }
            .prefix(6).map { Usual(id: $0.food.name, icon: $0.food.icon, name: $0.food.name, tags: $0.food.tags) }
    }

    // MARK: Writing. Saving an entry whose id already exists replaces it.

    private func edit(_ key: String, _ change: (inout DayLog) -> Void) {
        var d = day(key)
        change(&d)
        db.daysByDate[key] = d.isEmpty ? nil : d
        db.settings.welcomed = true
        save()
    }
    private func put<T: Identifiable>(_ item: T, in list: inout [T]) {
        if let i = list.firstIndex(where: { $0.id == item.id }) { list[i] = item } else { list.append(item) }
    }
    public func save(_ food: FoodEntry, on key: String) { edit(key) { put(food, in: &$0.foods) } }
    public func save(_ tummy: TummyEntry, on key: String) { edit(key) { put(tummy, in: &$0.tummies) } }
    public func save(_ poop: PoopEntry, on key: String) { edit(key) { put(poop, in: &$0.poops) } }
    public func delete(_ id: String, on key: String) {
        edit(key) { d in
            d.foods.removeAll { $0.id == id }
            d.tummies.removeAll { $0.id == id }
            d.poops.removeAll { $0.id == id }
        }
    }

    public func addUsual(icon: String, name: String, tags: [String]) {
        guard !db.usuals.contains(where: { $0.name == name }) else { return }
        db.usuals.append(Usual(icon: icon, name: name, tags: tags))
        save()
    }
    public func removeUsual(_ id: String) {
        db.usuals.removeAll { $0.id == id }
        save()
    }
    public func toggleAvoid(_ id: String) {
        if isAvoiding(id) { db.settings.avoid.removeAll { $0 == id } } else { db.settings.avoid.append(id) }
        save()
    }
    public func setWindow(_ hours: Int) {
        db.settings.windowHours = hours
        save()
    }
    public func welcome() {
        db.settings.welcomed = true
        save()
    }

    public func startDemo(today: String = DayMath.key()) {
        guard !isDemo else { return }
        parked = db
        db = Demo.database(today: today)
    }
    public func endDemo() {
        guard let own = parked else { return }
        db = own
        parked = nil
    }

    public func backup() -> String { (try? JSONEncoder().encode(db)).map { String(decoding: $0, as: UTF8.self) } ?? "" }
    /// Returns false, and changes nothing, if the text isn't a Tummy Grumbles backup.
    public func restore(_ text: String) -> Bool {
        guard !isDemo, let d = Self.decode(Data(text.utf8)) else { return false }
        db = d
        save()
        return true
    }
    public func deleteEverything() {
        guard !isDemo else { return }
        db = TummyDatabase()
        save()
    }

    // MARK: The version for a GP, with the jokes taken out

    public func report(today: String = DayMath.key()) -> String {
        let data = TummyData.shared, from = DayMath.shift(today, by: -27)
        let days = db.daysByDate.filter { $0.key >= from && !$0.value.isEmpty }, keys = days.keys.sorted()
        guard let first = keys.first, let last = keys.last else { return "Nothing logged in the last 4 weeks." }
        let f = DateFormatter()
        f.dateFormat = "d MMM yyyy"
        func date(_ k: String) -> String { f.string(from: DayMath.localDate(k)) }
        func name(_ s: String) -> String { data.symptom(s)?.label ?? s }
        var symptoms: [String: Int] = [:], types: [Int: Int] = [:]
        for d in days.values {
            for s in d.tummies.flatMap(\.symptoms) { symptoms[s, default: 0] += 1 }
            for p in d.poops { types[p.type, default: 0] += 1 }
        }
        let poops = days.values.flatMap(\.poops), checked = days.values.filter(\.hasCheckin)
        let flagged = Detective.investigate(days, windowHours: db.settings.windowHours).suspects.filter(\.verdict.isFlagged)
        let avoiding = db.settings.avoid.compactMap { data.trigger($0)?.label }.joined(separator: ", ")
        let symptomText = symptoms.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.map { "\(name($0.key)) x\($0.value)" }.joined(separator: ", ")
        let typeText = types.sorted { $0.key < $1.key }.map { "type \($0.key) x\($0.value)" }.joined(separator: ", ")
        var out = ["FOOD AND SYMPTOM SUMMARY"]
        if isDemo { out.append("DEMO DATA, NOT A REAL PERSON") }
        out += [
            "\(date(first)) to \(date(last)) (\(keys.count) \(keys.count == 1 ? "day" : "days") logged)", "",
            "Days with symptoms or abnormal stools: \(checked.filter(\.isRough).count) of \(checked.count)",
            "Symptoms: \(symptomText.isEmpty ? "none recorded" : symptomText)",
            "Stools (Bristol type): \(typeText.isEmpty ? "none recorded" : typeText)",
            "Urgency: \(poops.filter(\.rush).count) times. Blood seen: \(poops.filter(\.blood).count) times.", "",
            "Foods more often followed by symptoms within \(db.settings.windowHours) hours (self-recorded, pattern only, not a diagnosis):"
        ]
        out += flagged.isEmpty ? ["- none stood out"] : flagged.map {
            "- \(data.trigger($0.id)?.label ?? $0.id): \($0.hits) of \($0.n) meals with it, \($0.otherHits) of \($0.otherN) without"
        }
        out += ["", "Currently avoiding: \(avoiding.isEmpty ? "nothing" : avoiding)", "", "DAY BY DAY"]
        let severity = ["none", "mild", "moderate", "severe"]
        for k in keys.reversed() {
            let d = days[k]!
            out.append(date(k))
            var lines: [(Int, String)] = d.foods.map { ($0.min, "Ate: \($0.name)") }
            lines += d.tummies.map { t in
                let s = t.symptoms.map { name($0).lowercased() }.joined(separator: ", ")
                return (t.min, "Tummy: \(severity[t.level])" + (s.isEmpty ? "" : " (\(s))") + (t.note.isEmpty ? "" : " - \(t.note)"))
            }
            lines += d.poops.map { p in
                (p.min, "Stool: type \(p.type)" + (p.rush ? ", urgent" : "") + (p.blood ? ", blood" : "") + (p.note.isEmpty ? "" : " - \(p.note)"))
            }
            out += lines.sorted { $0.0 < $1.0 }.map { "  \(Words.clock($0.0))  \($0.1)" }
        }
        return out.joined(separator: "\n")
    }
}

/// Small bits of wording used in more than one place.
public enum Words {
    public static func clock(_ min: Int) -> String {
        String(format: "%d:%02d %@", (min / 60 + 11) % 12 + 1, min % 60, min < 720 ? "am" : "pm")
    }
    public static func gap(_ min: Int) -> String {
        if min < 60 { return "\(max(5, Int((Double(min) / 5).rounded()) * 5)) minutes" }
        return min < 90 ? "an hour" : "\(Int((Double(min) / 60).rounded())) hours"
    }
    public static func count(_ n: Int, _ word: String) -> String { "\(n) \(word)\(n == 1 ? "" : "s")" }
}
