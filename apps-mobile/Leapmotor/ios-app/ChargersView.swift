// Nearby public chargers from the EVRoam open layer (NZTA ArcGIS). No key needed.
// The layer has connector type, kW, count and operative status; it has no live bay availability or price.

import SwiftUI
import MapKit

enum ConnectorKind: String {
    case ccs2 = "CCS2"
    case type2 = "Type 2"
    case other = "Other"
}

struct Connector: Identifiable {
    let id = UUID()
    let kind: ConnectorKind
    let label: String
    let isDC: Bool
    let kw: Double
    let count: Int
    let operative: Bool
}

struct Charger: Identifiable {
    let id = UUID()
    let name: String
    let owner: String
    let address: String
    let latitude: Double
    let longitude: Double
    let open24h: Bool
    let connectors: [Connector]
    let distanceKm: Double

    /// C10 limits: 85 kW DC, 11 kW AC.
    static func usableKw(_ c: Connector) -> Double { min(c.kw, c.isDC ? 85 : 11) }

    var working: [Connector] { connectors.filter { $0.operative && $0.kind != .other } }
    var hasCCS2: Bool { working.contains { $0.kind == .ccs2 } }
    var hasType2: Bool { working.contains { $0.kind == .type2 } }
    var best: Connector? { working.max { Charger.usableKw($0) < Charger.usableKw($1) } }
    var bestKw: Double { best?.kw ?? 0 }
    var distanceText: String { String(format: "%.1f km", distanceKm) }
    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }

    var summary: String {
        guard let best else { return "No working CCS2 or Type 2 connector" }
        var parts = ["\(best.kind.rawValue) × \(best.count)", "\(Int(best.kw)) kW"]
        if open24h { parts.append("24 h") }
        if connectors.contains(where: { !$0.operative }) { parts.append("some units out of order") }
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
    }

    private struct Feature: Decodable {
        let attributes: Attributes
    }

    private struct Response: Decodable {
        let features: [Feature]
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
            // Type 2 sockets are AC even where the layer tags them DC; trust kW and connector, not the tag.
            let isDC = kind == .ccs2 || (kind == .other && fields[0].uppercased() == "DC")
            return Connector(kind: kind, label: label, isDC: isDC, kw: kw, count: count, operative: !lower.contains("inoperative"))
        }
    }

    static func distanceKm(_ lat1: Double, _ lon1: Double, _ lat2: Double, _ lon2: Double) -> Double {
        CLLocation(latitude: lat1, longitude: lon1).distance(from: CLLocation(latitude: lat2, longitude: lon2)) / 1000
    }

    static func fetch(lat: Double, lon: Double, spanDegrees: Double = 0.09) async throws -> [Charger] {
        var components = URLComponents(string: "https://services.arcgis.com/CXBb7LAjgIIdcsPt/ArcGIS/rest/services/EV_Roam_charging_stations/FeatureServer/0/query")!
        let clause = "latitude > \(lat - spanDegrees) AND latitude < \(lat + spanDegrees) AND longitude > \(lon - spanDegrees * 1.3) AND longitude < \(lon + spanDegrees * 1.3)"
        components.queryItems = [
            URLQueryItem(name: "where", value: clause),
            URLQueryItem(name: "outFields", value: "name,owner,address,latitude,longitude,is24Hours,connectorsList"),
            URLQueryItem(name: "returnGeometry", value: "false"),
            URLQueryItem(name: "f", value: "json"),
        ]
        guard let url = components.url else { throw URLError(.badURL) }
        let (data, _) = try await URLSession.shared.data(from: url)
        let decoded = try JSONDecoder().decode(Response.self, from: data)
        return decoded.features.compactMap { feature -> Charger? in
            let a = feature.attributes
            guard let la = a.latitude?.double, let lo = a.longitude?.double else { return nil }
            return Charger(
                name: (a.name?.string ?? "Charger").capitalizedIfShouting,
                owner: a.owner?.string ?? "",
                address: a.address?.string ?? "",
                latitude: la,
                longitude: lo,
                open24h: (a.is24Hours?.string ?? "").lowercased() == "true",
                connectors: parseConnectors(a.connectorsList?.string ?? ""),
                distanceKm: distanceKm(lat, lon, la, lo)
            )
        }
        .filter { $0.hasCCS2 || $0.hasType2 }
        .sorted { $0.distanceKm < $1.distanceKm }
    }
}

private extension String {
    var capitalizedIfShouting: String { self == uppercased() ? capitalized : self }
}

struct ChargersView: View {
    @EnvironmentObject private var model: AppModel
    @State private var showCCS2 = true
    @State private var showType2 = true
    @State private var fastOnly = false
    @State private var camera: MapCameraPosition = .automatic

    private var filtered: [Charger] {
        model.chargers.filter { charger in
            let kindOK = (showCCS2 && charger.hasCCS2) || (showType2 && charger.hasType2)
            return kindOK && (!fastOnly || charger.bestKw >= 50)
        }
    }

    private var carCoordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: model.carCoordinate.lat, longitude: model.carCoordinate.lon)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(subtitle).font(.footnote).foregroundStyle(Palette.muted)
                    Text("Find a charger").font(.title2.weight(.semibold))
                }
                HStack(spacing: 6) {
                    chip("CCS2 · DC", isOn: $showCCS2)
                    chip("Type 2 · AC", isOn: $showType2)
                    chip("50 kW+", isOn: $fastOnly)
                }
                Map(position: $camera) {
                    Annotation("C10", coordinate: carCoordinate) {
                        Circle().fill(Palette.ink).frame(width: 14, height: 14).overlay(Circle().stroke(Color.white, lineWidth: 3))
                    }
                    ForEach(filtered.prefix(25)) { charger in
                        Annotation(charger.name, coordinate: charger.coordinate) {
                            Label("\(Int(charger.bestKw))", systemImage: "bolt.fill")
                                .font(.system(size: 12, weight: .semibold))
                                .padding(.horizontal, 9)
                                .frame(height: 26)
                                .foregroundStyle(Palette.ink)
                                .background(Color.white, in: Capsule())
                                .overlay(Capsule().stroke(Palette.track, lineWidth: 1))
                        }
                        .annotationTitles(.hidden)
                    }
                }
                .mapStyle(.standard(pointsOfInterest: .excludingAll))
                .frame(height: 220)
                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))

                HStack(alignment: .firstTextBaseline) {
                    Text("Nearest to your C10").font(.system(size: 15, weight: .semibold))
                    Spacer()
                    Text("\(filtered.count) nearby").font(.caption).foregroundStyle(Palette.muted)
                }
                .padding(.top, 4)

                if let error = model.chargersError {
                    Card { Text(error).font(.footnote) }
                } else if model.chargers.isEmpty {
                    Card { Text("Loading EVRoam chargers…").font(.footnote) }
                }
                ForEach(filtered.prefix(20)) { charger in
                    row(charger)
                }
                Text("Source: EVRoam (NZTA open data). No live bay availability or pricing in this data.")
                    .font(.caption2).foregroundStyle(Palette.muted)
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 96)
        }
        .task { await model.loadChargers() }
        .refreshable { await model.loadChargers() }
    }

    private var subtitle: String {
        guard let battery = model.status?.battery else { return "Near the car" }
        let soc = battery.soc.map { "\($0)%" } ?? ""
        let range = battery.rangeKm.map { " · \($0) km left" } ?? ""
        return soc + range
    }

    private func chip(_ title: String, isOn: Binding<Bool>) -> some View {
        Button {
            isOn.wrappedValue.toggle()
        } label: {
            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(isOn.wrappedValue ? Color.white : Palette.muted)
                .padding(.horizontal, 16)
                .frame(height: 44)
                .background(isOn.wrappedValue ? Palette.ink : Palette.card, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn.wrappedValue ? .isSelected : [])
    }

    private func row(_ charger: Charger) -> some View {
        let soc = Double(model.status?.battery.soc ?? 0)
        let limit = Double(model.status?.battery.chargeLimitPercent ?? 90)
        return Button {
            let item = MKMapItem(placemark: MKPlacemark(coordinate: charger.coordinate))
            item.name = charger.name
            item.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeDriving])
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(charger.name).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                    Text("\(charger.address) · \(charger.distanceText)").font(.system(size: 12)).foregroundStyle(Palette.muted).lineLimit(1)
                    Text(charger.summary).font(.system(size: 12)).foregroundStyle(Palette.muted).lineLimit(1)
                    if let eta = charger.minutesText(fromSoc: soc, toLimit: limit) {
                        Text(eta).font(.system(size: 12, weight: .semibold))
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(Color.white)
                    .frame(width: 44, height: 44)
                    .background(Palette.ink, in: Circle())
            }
            .padding(.leading, 14)
            .padding(.trailing, 10)
            .padding(.vertical, 10)
            .background(Palette.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens directions in Maps")
    }
}
