import Foundation
import TummyGrumblesCore

func check(_ ok: Bool, _ what: String) {
    guard !ok else { return }
    FileHandle.standardError.write(Data("FAILED: \(what)\n".utf8))
    exit(1)
}

let url = FileManager.default.temporaryDirectory.appendingPathComponent("tummy-verify-\(UUID().uuidString).json")
defer { try? FileManager.default.removeItem(at: url) }
let day = "2027-01-02", data = TummyData.shared, finder = FoodFinder.shared

// Shared data
check(finder.foods.count >= 2900, "food database loaded")
check(data.moods.map(\.level) == [0, 1, 2, 3] && data.poops.map(\.type) == Array(1...7), "moods and poop types in order")
check(data.alerts["allergy"] != nil && data.alerts["blood"] != nil, "safety messages present")

// Trigger guessing
let expected: [(String, [String])] = [
    ("Flat white", ["dairy", "caffeine"]), ("Flat white, oat milk", ["gluten", "caffeine"]), ("Peanut butter", ["peanut"]),
    ("Gluten free bread", []), ("Ginger beer", []), ("Coconut milk", []), ("Decaf latte", ["dairy"]), ("Eggplant", []),
    ("Chocolate chip biscuits", ["gluten"]), ("Prawn laksa", ["shellfish", "spicy"]), ("Orange roughy", ["fish"])
]
for (name, tags) in expected { check(finder.guessTags(name) == tags, "\(name) -> \(finder.guessTags(name))") }
check(finder.search("flat white").first?.name.contains("flat white") == true, "search")
check(finder.search("zzzz").isEmpty, "search with no match")

// Days
check(DayMath.shift("2026-12-31", by: 1) == "2027-01-01" && DayMath.shift("2028-03-01", by: -1) == "2028-02-29", "date shifting")

// Saving, editing, deleting, reloading
let store = TummyStore(url: url)
check(store.db.daysByDate.isEmpty, "a new log starts empty")
store.save(FoodEntry(id: "f", icon: "🥧", name: "Pie", min: 720, tags: ["gluten"]), on: day)
store.save(TummyEntry(id: "t", min: 780, level: 1), on: day)
store.save(TummyEntry(id: "t", min: 780, level: 3, symptoms: ["cramps"]), on: day)
store.save(PoopEntry(id: "p", min: 800, type: 7, rush: true), on: day)
check(store.day(day).tummies.count == 1 && TummyStore(url: url).db == store.db, "edits replace, and survive a reload")
let backup = store.backup()

// The demo never touches the real log
store.startDemo(today: day)
store.save(FoodEntry(icon: "🍕", name: "Pizza", min: 1, tags: []), on: day)
check(store.isDemo && TummyStore(url: url).day(day).foods.count == 1, "demo isn't saved")
let found = store.investigate()
check(found.suspects.first?.id == "dairy" && found.suspects.first?.verdict == .prime, "demo culprit is dairy")
store.endDemo()
check(store.day(day).foods.map(\.name) == ["Pie"], "own log comes back after the demo")

// Backup and restore
store.delete("p", on: day)
check(!store.restore("{}") && !store.restore(backup.replacingOccurrences(of: "\"type\":7", with: "\"type\":70")), "bad backups refused")
check(store.restore(backup) && store.day(day).poops.count == 1, "backup restores")

// Gus stops joking when the day calls for safety advice
check(!DayLog(dateKey: day, tummies: [TummyEntry(min: 1, level: 3, symptoms: ["bloated"])], poops: [PoopEntry(min: 1, type: 7)]).needsSafetyAdvice, "a rough day can still be funny")
check(DayLog(dateKey: day, tummies: [TummyEntry(min: 1, level: 3, symptoms: ["breathing"])]).needsSafetyAdvice, "no jokes about trouble breathing")
check(DayLog(dateKey: day, poops: [PoopEntry(min: 1, type: 4, blood: true)]).needsSafetyAdvice, "no jokes about blood")

// A damaged file is kept, not overwritten
try Data("oops".utf8).write(to: url)
_ = TummyStore(url: url)
let stem = url.deletingPathExtension().lastPathComponent
let kept = try FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path).filter { $0.hasPrefix(stem) && $0.contains("unreadable") }
check(kept.count == 1, "damaged log kept aside")
for k in kept { try? FileManager.default.removeItem(at: url.deletingLastPathComponent().appendingPathComponent(k)) }

// `--json` prints the demo verdicts, to compare with the web app
if CommandLine.arguments.contains("--json") {
    for hours in [4, 8, 24] {
        let r = Detective.investigate(Demo.days(today: day), windowHours: hours)
        for s in r.suspects + r.foods {
            print([String(hours), s.id, s.verdict.rawValue, "\(s.hits)/\(s.n)", "\(s.otherHits)/\(s.otherN)", String(format: "%.6f", s.lift), s.delay.map(String.init) ?? "-", s.symptoms.joined(separator: "+"), s.mates.joined(separator: "+")].joined(separator: " "))
        }
        print(hours, r.judged, r.waiting, r.rough)
    }
    for f in finder.foods { print(f.name + " = " + finder.guessTags(f.name, fatG: f.fatG).joined(separator: ",")) }
    for q in ["flat white", "pie", "milk", "kumara", "tim tam", "a", "chicken rice", "café"] { print(q, finder.search(q).map(\.name).joined(separator: " | ")) }
} else {
    print("Tummy Grumbles checks passed: \(finder.foods.count) foods, \(data.triggers.count) triggers.")
}
