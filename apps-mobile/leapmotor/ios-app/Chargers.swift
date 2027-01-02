// Public chargers from the EVRoam open layer (NZTA ArcGIS). No key needed.
// It says which connectors work or are out of order. It doesn't say whether one is in use, or the price.

import Foundation
import MapKit

enum ConnectorKind: String {
    case ccs2 = "CCS2"
    case type2 = "Type 2"
    case other = "Other"
}

enum ConnectorStatus {
    case working, outOfOrder, unknown
}

struct Connector: Identifiable {
    let id = UUID()
    let kind: ConnectorKind
    let label: String
    let isDC: Bool
    let kw: Double
    let count: Int
    let status: ConnectorStatus

    var operative: Bool { status != .outOfOrder }
}

struct Charger: Identifiable {
    let id: String
    let name: String
    let owner: String
    let address: String
    let latitude: Double
    let longitude: Double
    let open24h: Bool
    let connectors: [Connector]
    /// Straight line from the car.
    var distanceKm: Double = 0

    /// C10 limits: 85 kW DC, 11 kW AC.
    static func usableKw(_ c: Connector) -> Double { min(c.kw, c.isDC ? 85 : 11) }

    var working: [Connector] { connectors.filter { $0.operative && $0.kind != .other } }
    var hasCCS2: Bool { working.contains { $0.kind == .ccs2 } }
    var hasType2: Bool { working.contains { $0.kind == .type2 } }
    var best: Connector? { working.max { Charger.usableKw($0) < Charger.usableKw($1) } }
    var bestKw: Double { best?.kw ?? 0 }
    /// Sockets that fit the car, working or not.
    var fitting: [Connector] { connectors.filter { $0.kind != .other } }
    var isOutOfOrder: Bool { working.isEmpty }
    var distanceText: String { String(format: "%.1f km", distanceKm) }
    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }

    var summary: String {
        guard let best else { return "Out of order" }
        var parts = ["\(best.kind.rawValue) × \(best.count)", "\(Int(best.kw)) kW"]
        if open24h { parts.append("24 h") }
        if best.status == .unknown { parts.append("status unknown") }
        if fitting.contains(where: { !$0.operative }) { parts.append("some out of order") }
        return parts.joined(separator: " · ")
    }

    func minutesText(fromSoc soc: Double, toLimit limit: Double) -> String? {
        guard let best, limit > soc else { return nil }
        let kwh = 69.9 * (limit - soc) / 100
        let minutes = kwh / Charger.usableKw(best) * 60 * 1.25
        return "About \(max(1, Int(minutes.rounded()))) min to \(Int(limit))% at \(Int(Charger.usableKw(best))) kW"
    }
}

enum EVRoam {
    private struct Flexible: Decodable {
        let double: Double?
        let string: String?

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let d = try? container.decode(Double.self) {
                double = d
                string = String(d)
            } else if let s = try? container.decode(String.self) {
                string = s
                double = Double(s)
            } else if let b = try? container.decode(Bool.self) {
                string = b ? "True" : "False"
                double = nil
            } else {
                double = nil
                string = nil
            }
        }
    }

    private struct Attributes: Decodable {
        let name: Flexible?
        let owner: Flexible?
        let address: Flexible?
        let latitude: Flexible?
        let longitude: Flexible?
        let is24Hours: Flexible?
        let connectorsList: Flexible?
        let GlobalID: Flexible?
    }

    private struct Feature: Decodable {
        let attributes: Attributes
    }

    private struct Response: Decodable {
        let features: [Feature]
        let exceededTransferLimit: Bool?
    }

    static func parseConnectors(_ raw: String) -> [Connector] {
        raw.components(separatedBy: "},").compactMap { chunk -> Connector? in
            let cleaned = chunk.replacingOccurrences(of: "{", with: "").replacingOccurrences(of: "}", with: "")
            let fields = cleaned.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            guard fields.count >= 3 else { return nil }
            let kwText = fields[1].lowercased().replacingOccurrences(of: "kw", with: "").trimmingCharacters(in: .whitespaces)
            guard let kw = Double(kwText) else { return nil }
            let label = fields[2]
            let lower = cleaned.lowercased()
            let kind: ConnectorKind = label.contains("CCS") ? .ccs2 : (label.contains("Type 2") ? .type2 : .other)
            var count = 1
            if let range = lower.range(of: "count:") {
                let digits = lower[range.upperBound...].trimmingCharacters(in: .whitespaces).prefix(while: { $0.isNumber })
                count = Int(digits) ?? 1
            }
            let status: ConnectorStatus = lower.contains("inoperative") ? .outOfOrder : (lower.contains("operative") ? .working : .unknown)
            // Type 2 sockets are AC even where the layer tags them DC; trust kW and connector, not the tag.
            let isDC = kind == .ccs2 || (kind == .other && fields[0].uppercased() == "DC")
            return Connector(kind: kind, label: label, isDC: isDC, kw: kw, count: count, status: status)
        }
    }

    static func distanceKm(_ lat1: Double, _ lon1: Double, _ lat2: Double, _ lon2: Double) -> Double {
        CLLocation(latitude: lat1, longitude: lon1).distance(from: CLLocation(latitude: lat2, longitude: lon2)) / 1000
    }

    struct Snapshot {
        let chargers: [Charger]
        /// When NZTA last changed the public list.
        let updatedAt: Date?
    }

    private static let layer = "https://services.arcgis.com/CXBb7LAjgIIdcsPt/ArcGIS/rest/services/EV_Roam_charging_stations/FeatureServer/0/query"

    /// Every public charger in the country (about 50 KB), so the request says nothing about where the car is.
    static func fetchAll() async throws -> Snapshot {
        var found: [Charger] = []
        var updatedAt: Date?
        var more = true
        while more {
            var components = URLComponents(string: layer)!
            components.queryItems = [
                URLQueryItem(name: "where", value: "1=1"),
                URLQueryItem(name: "outFields", value: "GlobalID,name,owner,address,latitude,longitude,is24Hours,connectorsList"),
                URLQueryItem(name: "orderByFields", value: "OBJECTID"),
                URLQueryItem(name: "resultOffset", value: String(found.count)),
                URLQueryItem(name: "returnGeometry", value: "false"),
                URLQueryItem(name: "f", value: "json"),
            ]
            guard let url = components.url else { throw URLError(.badURL) }
            // Always ask the server whether the list changed, rather than trusting a saved copy.
            let request = URLRequest(url: url, cachePolicy: .reloadRevalidatingCacheData, timeoutInterval: 20)
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { throw URLError(.badServerResponse) }
            updatedAt = http.value(forHTTPHeaderField: "Last-Modified").flatMap(httpDate) ?? updatedAt
            let (page, hasMore) = try parse(data)
            found += page
            more = hasMore && !page.isEmpty
        }
        return Snapshot(chargers: found.filter { !$0.fitting.isEmpty }, updatedAt: updatedAt)
    }

    static func httpDate(_ text: String) -> Date? {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(identifier: "GMT")
        format.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return format.date(from: text)
    }

    static func parse(_ data: Data) throws -> (chargers: [Charger], more: Bool) {
        let decoded = try JSONDecoder().decode(Response.self, from: data)
        let chargers = decoded.features.map { feature -> Charger in
            let a = feature.attributes
            let la = a.latitude?.double ?? 0, lo = a.longitude?.double ?? 0
            return Charger(
                id: a.GlobalID?.string ?? "\(la),\(lo)",
                name: (a.name?.string ?? "Charger").capitalizedIfShouting,
                owner: a.owner?.string ?? "",
                address: a.address?.string ?? "",
                latitude: la,
                longitude: lo,
                open24h: (a.is24Hours?.string ?? "").lowercased() == "true",
                connectors: parseConnectors(a.connectorsList?.string ?? "")
            )
        }
        return (chargers, decoded.exceededTransferLimit ?? false)
    }
}

/// One pin on the map: a single charger, or several close together at this zoom.
struct ChargerPin: Identifiable {
    let id: String
    let chargers: [Charger]
    let coordinate: CLLocationCoordinate2D

    static func group(_ chargers: [Charger], in region: MKCoordinateRegion) -> [ChargerPin] {
        // Cell sizes step by powers of two, so pins stay put while the map is dragged.
        let cell = pow(2, (log2(max(region.span.latitudeDelta, 0.0001) / 7)).rounded(.down))
        // Close in, show every charger by itself.
        guard region.span.latitudeDelta > 0.03 else {
            return chargers.map { ChargerPin(id: $0.id, chargers: [$0], coordinate: $0.coordinate) }
        }
        let cells = Dictionary(grouping: chargers) { "\(Int(($0.latitude / cell).rounded(.down))),\(Int(($0.longitude / cell / 1.3).rounded(.down)))" }
        return cells.map { key, group in
            let n = Double(group.count)
            return ChargerPin(
                id: group.count == 1 ? group[0].id : "\(cell):\(key)",
                chargers: group,
                coordinate: CLLocationCoordinate2D(
                    latitude: group.reduce(0) { $0 + $1.latitude } / n, longitude: group.reduce(0) { $0 + $1.longitude } / n
                )
            )
        }
        .sorted { $0.id < $1.id }
    }

    /// The area to zoom to so the group splits up.
    var region: MKCoordinateRegion {
        let lats = chargers.map(\.latitude), lons = chargers.map(\.longitude)
        let la = (lats.min()!, lats.max()!), lo = (lons.min()!, lons.max()!)
        return MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: (la.0 + la.1) / 2, longitude: (lo.0 + lo.1) / 2),
            span: MKCoordinateSpan(latitudeDelta: max((la.1 - la.0) * 1.5, 0.02), longitudeDelta: max((lo.1 - lo.0) * 1.5, 0.02))
        )
    }
}

extension MKCoordinateRegion {
    func contains(_ c: CLLocationCoordinate2D) -> Bool {
        abs(c.latitude - center.latitude) <= span.latitudeDelta / 2 && abs(c.longitude - center.longitude) <= span.longitudeDelta / 2
    }
}

private extension String {
    var capitalizedIfShouting: String { self == uppercased() ? capitalized : self }
}
