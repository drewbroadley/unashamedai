import Foundation

/// Two and a half weeks of a made-up person who has not yet noticed what milk does to them.
/// Mirrors `demoDays` in index.html. Only ever held in memory.
public enum Demo {
    public static func database(today: String) -> TummyDatabase {
        var db = TummyDatabase()
        db.settings.welcomed = true
        db.daysByDate = days(today: today)
        db.usuals = [("☕", "Flat white"), ("🥣", "Oats & kiwifruit"), ("🥚", "Eggs on Vogels")].map {
            Usual(icon: $0.0, name: $0.1, tags: FoodFinder.shared.guessTags($0.1))
        }
        return db
    }

    public static func days(today: String) -> [String: DayLog] {
        let foods: [String: (String, String)] = [
            "flat": ("☕", "Flat white"), "oats": ("🥣", "Oats & kiwifruit"), "eggs": ("🥚", "Eggs on Vogels"),
            "toast": ("🍞", "Peanut butter on toast"), "wrap": ("🌯", "Chicken & avocado wrap"), "sushi": ("🍣", "Salmon sushi"),
            "pie": ("🥧", "Mince & cheese pie"), "rice": ("🍚", "Chicken & rice"), "steak": ("🥩", "Steak, kumara & broccoli"),
            "curry": ("🍛", "Chickpea curry & rice"), "pizza": ("🍕", "Pizza"), "pasta": ("🍝", "Spaghetti bolognese"),
            "icecream": ("🍨", "Hokey pokey ice cream")
        ]
        let plan = [
            "oats wrap steak", "flat+toast sushi rice", "eggs wrap pizza", "toast rice pasta", "flat+oats wrap steak", "eggs sushi curry",
            "toast wrap rice+icecream", "oats pie steak", "eggs rice pasta", "flat+toast sushi curry", "oats wrap rice", "toast rice pizza",
            "eggs sushi steak", "flat+eggs wrap rice", "oats rice pasta", "toast wrap steak+icecream", "eggs sushi rice"
        ]
        var out: [String: DayLog] = [:]
        for (i, line) in plan.enumerated() {
            let key = DayMath.shift(today, by: i - plan.count)
            var day = DayLog(dateKey: key)
            for (slot, meal) in line.split(separator: " ").enumerated() {
                let at = [465, 750, 1125][slot] + (i * 7) % 20
                var dairy = false
                for (j, id) in meal.split(separator: "+").enumerated() {
                    guard let food = foods[String(id)] else { continue }
                    let tags = FoodFinder.shared.guessTags(food.1)
                    dairy = dairy || tags.contains("dairy")
                    day.foods.append(FoodEntry(icon: food.0, name: food.1, min: at + j * 5, tags: tags))
                }
                let rough = dairy ? !(i == 7 && slot == 1) : i == 8 && slot == 2
                let level = rough ? (i % 3 == 0 ? 3 : 2) : ((i + slot) % 5 == 0 ? 1 : 0)
                day.tummies.append(TummyEntry(min: at + 95 + (i * 13) % 50, level: level, symptoms: rough ? ["bloated", i % 2 == 1 ? "gas" : "cramps"] : []))
                if slot == 0 { day.poops.append(PoopEntry(min: at + 60, type: rough ? 6 : 3 + i % 3, rush: rough)) }
                if slot == 2, rough { day.poops.append(PoopEntry(min: at + 160, type: i % 2 == 1 ? 7 : 6, rush: true)) }
            }
            out[key] = day
        }
        return out
    }
}
