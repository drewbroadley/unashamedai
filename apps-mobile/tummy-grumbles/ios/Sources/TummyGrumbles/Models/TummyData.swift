import Foundation

/// Triggers, moods, poop types and artwork from `tummy_data.json`, which the web app shares.
public struct TummyData: Codable, Sendable {
    public struct Trigger: Codable, Sendable, Identifiable {
        public var id, icon, label, alias: String
        public var words, ignore, negate: [String]
        public var minFatG: Int?
        public var note: String
    }
    public struct Mood: Codable, Sendable {
        public var level: Int
        public var name, blurb, body, colour: String
        public var lines: [String]
        public var art: [ArtLayer]
    }
    public struct Poop: Codable, Sendable {
        public var type: Int
        public var name, blurb, kind: String
        public var art: [ArtLayer]
    }
    public struct Symptom: Codable, Sendable, Identifiable {
        public var id, icon, label: String
        public var urgent: String?
    }
    public struct SafetyAlert: Codable, Sendable {
        public var title, body: String
    }
    public struct VerdictLabel: Codable, Sendable {
        public var label, icon: String
    }

    public var triggers: [Trigger]
    public var moods: [Mood]
    public var poops: [Poop]
    public var symptoms: [Symptom]
    public var alerts: [String: SafetyAlert]
    public var advice: [String]
    public var verdicts: [String: VerdictLabel]

    public static let shared: TummyData = {
        guard let data = loadResource("tummy_data"), let decoded = try? JSONDecoder().decode(TummyData.self, from: data) else {
            fatalError("tummy_data.json is missing or damaged, so this build can't run")
        }
        return decoded
    }()

    public func trigger(_ id: String) -> Trigger? { triggers.first { $0.id == id } }
    public func symptom(_ id: String) -> Symptom? { symptoms.first { $0.id == id } }
    public func mood(_ level: Int) -> Mood { moods[max(0, min(moods.count - 1, level))] }
    public func poop(_ type: Int) -> Poop { poops[max(0, min(poops.count - 1, type - 1))] }
}

/// One shape in a drawing: either an SVG-style path or an ellipse given as [cx, cy, rx, ry].
public struct ArtLayer: Codable, Sendable {
    public enum Shape: Sendable {
        case path(String)
        case ellipse([Double])
    }
    public var shape: Shape
    public var fill: String?
    public var stroke: String?
    public var width: Double

    private enum Keys: String, CodingKey { case k, d, fill, stroke, w }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        if try c.decode(String.self, forKey: .k) == "path" {
            shape = .path(try c.decode(String.self, forKey: .d))
        } else {
            let box = try c.decode([Double].self, forKey: .d)
            guard box.count == 4 else {
                throw DecodingError.dataCorruptedError(forKey: .d, in: c, debugDescription: "An ellipse needs 4 numbers")
            }
            shape = .ellipse(box)
        }
        fill = try c.decodeIfPresent(String.self, forKey: .fill)
        stroke = try c.decodeIfPresent(String.self, forKey: .stroke)
        width = try c.decode(Double.self, forKey: .w)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        switch shape {
        case .path(let d):
            try c.encode("path", forKey: .k)
            try c.encode(d, forKey: .d)
        case .ellipse(let d):
            try c.encode("ellipse", forKey: .k)
            try c.encode(d, forKey: .d)
        }
        try c.encodeIfPresent(fill, forKey: .fill)
        try c.encodeIfPresent(stroke, forKey: .stroke)
        try c.encode(width, forKey: .w)
    }
}

func loadResource(_ name: String) -> Data? {
    let urls = [
        Bundle.module.url(forResource: name, withExtension: "json"),
        Bundle.main.url(forResource: name, withExtension: "json")
    ]
    for case let url? in urls {
        if let data = try? Data(contentsOf: url) { return data }
    }
    return nil
}
