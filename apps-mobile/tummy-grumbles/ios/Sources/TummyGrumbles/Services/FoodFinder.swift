import Foundation

/// Food search and trigger guessing. Mirrors `norm`, `guessTags` and `search` in index.html.
public struct FoodFinder: Sendable {
    public struct Food: Sendable, Identifiable {
        public let id: Int
        public let icon: String
        public let name: String
        public let fatG: Int
        let nameText: String
        let categoryText: String
    }
    private struct Row: Decodable {
        let icon, name, category: String
        let fatG: Int
    }
    private struct Rule: Sendable {
        let id: String
        let minFatG: Int?
        let words, ignore, negate: [String]
    }

    public static let shared = FoodFinder()
    public let foods: [Food]
    private let rules: [Rule]

    public init() {
        let rows = loadResource("nzfcd_v1").flatMap { try? JSONDecoder().decode([Row].self, from: $0) } ?? []
        foods = rows.enumerated().map { i, r in
            let name = Self.shortName(r.name)
            return Food(id: i, icon: r.icon, name: name, fatG: r.fatG, nameText: Self.norm(name), categoryText: Self.norm(r.category))
        }
        rules = TummyData.shared.triggers.map {
            Rule(id: $0.id, minFatG: $0.minFatG, words: $0.words.map(Self.norm), ignore: $0.ignore.map(Self.norm), negate: $0.negate.map(Self.norm))
        }
    }

    /// Lower-case, strip accents and punctuation, drop simple plurals. " word word " so phrases match whole words.
    static func norm(_ text: String) -> String {
        var words: [String] = []
        var word = ""
        func close() {
            guard !word.isEmpty else { return }
            if word.count > 3, word.hasSuffix("s"), !word.hasSuffix("ss") { word.removeLast() }
            words.append(word)
            word = ""
        }
        for s in text.decomposedStringWithCanonicalMapping.lowercased().unicodeScalars {
            switch s.value {
            case 0x300...0x36F, 0x27, 0x2018, 0x2019, 0x2122, 0xAE: continue
            case 0x61...0x7A, 0x30...0x39: word.unicodeScalars.append(s)
            default: close()
            }
        }
        close()
        return " " + words.joined(separator: " ") + " "
    }

    /// The database ends names with a serving size, sometimes two. It means nothing here, so drop it.
    static func shortName(_ name: String) -> String {
        var s = Array(name.trimmingCharacters(in: .whitespaces))
        while s.last == ")" {
            var depth = 0
            var i = s.count - 1
            while i >= 0 {
                if s[i] == ")" { depth += 1 } else if s[i] == "(" {
                    depth -= 1
                    if depth == 0 { break }
                }
                i -= 1
            }
            if i <= 0 { break }
            s = Array(s[..<i])
            while s.last == " " { s.removeLast() }
        }
        return String(s)
    }

    /// Which triggers a food probably contains, going by its name.
    public func guessTags(_ name: String, fatG: Int = 0) -> [String] {
        let text = Self.norm(name)
        return rules.filter { r in
            if r.negate.contains(where: { text.contains($0) }) { return false }
            if let fat = r.minFatG, fatG >= fat { return true }
            var t = text
            for p in r.ignore { t = t.replacingOccurrences(of: p, with: " | ") }
            return r.words.contains { t.contains($0) }
        }.map(\.id)
    }

    public func search(_ query: String, limit: Int = 12) -> [Food] {
        let q = Self.norm(query).trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return [] }
        let tokens = q.split(separator: " ").map(String.init)
        var hits: [(score: Int, food: Food)] = []
        for f in foods {
            var score = 0
            var matched = 0
            for k in tokens {
                let v: Int
                if f.nameText.hasPrefix(" \(k) ") { v = 200 } else if f.nameText.hasPrefix(" \(k)") { v = 145 }
                else if f.nameText.contains(" \(k) ") { v = 105 } else if f.nameText.contains(" \(k)") { v = 75 }
                else if k.count > 2, f.categoryText.contains(" \(k)") { v = 30 } else { v = 0 }
                if v > 0 {
                    matched += 1
                    score += v
                }
            }
            guard matched == tokens.count else { continue }
            if f.nameText == " \(q) " { score += 500 } else if f.nameText.hasPrefix(" \(q)") { score += 260 }
            else if f.nameText.contains(q) { score += 120 }
            if f.id < 47 { score += 60 }
            hits.append((score, f))
        }
        hits.sort { a, b in
            if a.score != b.score { return a.score > b.score }
            let x = a.food.name.utf16.count, y = b.food.name.utf16.count
            return x != y ? x < y : a.food.id < b.food.id
        }
        var seen = Set<String>()
        return Array(hits.map(\.food).filter { seen.insert($0.name).inserted }.prefix(limit))
    }
}
