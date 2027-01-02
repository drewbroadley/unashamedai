import SwiftUI

struct PeriodHeader: View {
    let title: String

    var body: some View {
        Text(title).font(.system(size: 26, weight: .bold)).frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct BigFigure: View {
    let value: String
    let unit: String
    let note: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(value).font(.system(size: 64, weight: .light)).tracking(-2)
                Text(unit).font(.system(size: 16)).foregroundStyle(Palette.muted)
            }
            Text(note).font(.system(size: 13)).foregroundStyle(Palette.muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct StatTile: View {
    let label: String
    let value: String
    let unit: String
    let note: String

    var body: some View {
        Card(padding: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(label).font(.system(size: 13)).foregroundStyle(Palette.muted)
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(value).font(.system(size: 28, weight: .medium))
                    Text(unit).font(.system(size: 14)).foregroundStyle(Palette.muted)
                }
                Text(note).font(.system(size: 12)).foregroundStyle(Palette.muted).lineLimit(1)
            }
        }
    }
}

struct TickBars: View {
    struct Bar: Identifiable {
        let id: Int
        let fraction: Double
        let color: Color
    }

    let bars: [Bar]

    var body: some View {
        HStack(alignment: .bottom, spacing: 5) {
            ForEach(bars) { bar in
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(bar.color)
                    .frame(maxWidth: .infinity)
                    .frame(height: max(6, 84 * bar.fraction))
            }
        }
        .frame(height: 84, alignment: .bottom)
    }
}

struct LegendDot: View {
    let color: Color
    let text: String

    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(text).font(.system(size: 13, weight: .medium))
        }
    }
}

struct HistoryRow: View {
    let color: Color
    let title: String
    let detail: String
    let value: String
    let valueNote: String

    var body: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 3).fill(color).frame(width: 6, height: 34)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                Text(detail).font(.system(size: 13)).foregroundStyle(Palette.muted).lineLimit(1)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 1) {
                Text(value).font(.system(size: 15, weight: .semibold))
                Text(valueNote).font(.system(size: 13)).foregroundStyle(Palette.muted)
            }
        }
        .frame(minHeight: 62)
    }
}

struct ChargesView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                PeriodHeader(title: "Charges")
                if let data = model.charges {
                    let sessions = data.charges
                    let acCount = sessions.filter { !isDC($0) }.count
                    let peak = sessions.map(\.peakKw).max() ?? 0
                    BigFigure(
                        value: String(format: "%.0f", data.monthTotalKwh),
                        unit: "kWh",
                        note: "\(sessions.count) sessions · \(String(format: "$%.2f", data.monthTotalNzd)) this month"
                    )
                    Card(padding: 14) {
                        VStack(spacing: 10) {
                            HStack {
                                Text("Energy per session").font(.system(size: 13)).foregroundStyle(Palette.muted)
                                Spacer()
                                LegendDot(color: Palette.ink, text: "AC")
                                LegendDot(color: Palette.mid, text: "DC")
                            }
                            TickBars(bars: bars(sessions))
                            HStack {
                                Text("Oldest").font(.system(size: 12)).foregroundStyle(Palette.muted)
                                Spacer()
                                Text("Latest").font(.system(size: 12)).foregroundStyle(Palette.muted)
                            }
                        }
                    }
                    HStack(spacing: 10) {
                        StatTile(
                            label: "At home on AC",
                            value: sessions.isEmpty ? "–" : "\(acCount * 100 / sessions.count)",
                            unit: "%",
                            note: "\(acCount) of \(sessions.count) sessions"
                        )
                        StatTile(label: "Peak rate", value: String(format: "%.0f", peak), unit: "kW", note: "fastest session")
                    }
                    Text("SESSIONS").font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.muted)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 4)
                    Card(padding: 0) {
                        VStack(spacing: 0) {
                            ForEach(sessions) { session in
                                HistoryRow(
                                    color: session.status == "open" ? model.accent : (isDC(session) ? Palette.mid : Palette.ink),
                                    title: session.locationLabel,
                                    detail: detail(session),
                                    value: String(format: "%.1f kWh", session.energyKwh),
                                    valueNote: String(format: "$%.2f", session.costNzd)
                                )
                                .padding(.horizontal, 16)
                                Divider().padding(.leading, 16)
                            }
                        }
                    }
                } else {
                    Card { Text(model.message ?? "No charge history yet.").font(.subheadline) }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 96)
        }
        .refreshable { await model.load() }
    }

    private func isDC(_ session: C10ChargeSessionDTO) -> Bool {
        session.chargeType.lowercased().contains("dc")
    }

    private func detail(_ session: C10ChargeSessionDTO) -> String {
        var parts = [session.startedAtNz]
        if let from = session.startSoc, let to = session.endSoc {
            parts.append("\(Int(from)) → \(Int(to))%")
        }
        if session.status == "open" { parts.append("charging") }
        return parts.joined(separator: " · ")
    }

    private func bars(_ sessions: [C10ChargeSessionDTO]) -> [TickBars.Bar] {
        let recent = Array(sessions.prefix(30).reversed())
        let top = max(recent.map(\.energyKwh).max() ?? 1, 1)
        return recent.enumerated().map { index, session in
            TickBars.Bar(
                id: index,
                fraction: session.energyKwh / top,
                color: session.status == "open" ? model.accent : (isDC(session) ? Palette.mid : Palette.ink)
            )
        }
    }
}

struct TripsView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                PeriodHeader(title: "Trips")
                if let data = model.trips {
                    let trips = data.trips
                    let average = data.summary7dAvgEff ?? averageEfficiency(trips)
                    let energy = trips.map(\.energyUsedKwh).reduce(0, +)
                    BigFigure(
                        value: average.map { String(format: "%.1f", $0) } ?? "–",
                        unit: "kWh/100 km",
                        note: "7-day average · grey trips ran heavier than average"
                    )
                    Card(padding: 14) {
                        VStack(spacing: 10) {
                            HStack {
                                Text("Efficiency per trip").font(.system(size: 13)).foregroundStyle(Palette.muted)
                                Spacer()
                                LegendDot(color: Palette.ink, text: "Efficient")
                                LegendDot(color: Palette.mid, text: "Heavy")
                            }
                            TickBars(bars: bars(trips, average: average))
                            HStack {
                                Text("Oldest").font(.system(size: 12)).foregroundStyle(Palette.muted)
                                Spacer()
                                Text("Latest").font(.system(size: 12)).foregroundStyle(Palette.muted)
                            }
                        }
                    }
                    HStack(spacing: 10) {
                        StatTile(label: "Distance", value: String(format: "%.0f", data.summary30dKm), unit: "km", note: "last 30 days")
                        StatTile(label: "Energy used", value: String(format: "%.1f", energy), unit: "kWh", note: "\(trips.count) recent trips")
                    }
                    Text("RECENT TRIPS").font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.muted)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 4)
                    Card(padding: 0) {
                        VStack(spacing: 0) {
                            ForEach(trips) { trip in
                                HistoryRow(
                                    color: isHeavy(trip, average: average) ? Palette.mid : Palette.ink,
                                    title: trip.label,
                                    detail: detail(trip),
                                    value: trip.efficiencyKwhPer100km.map { String(format: "%.1f", $0) } ?? "–",
                                    valueNote: "kWh/100 km"
                                )
                                .padding(.horizontal, 16)
                                Divider().padding(.leading, 16)
                            }
                        }
                    }
                } else {
                    Card { Text(model.message ?? "No trips recorded yet.").font(.subheadline) }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 96)
        }
        .refreshable { await model.load() }
    }

    private func averageEfficiency(_ trips: [C10TripRecordDTO]) -> Double? {
        let values = trips.compactMap(\.efficiencyKwhPer100km)
        return values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }

    private func isHeavy(_ trip: C10TripRecordDTO, average: Double?) -> Bool {
        guard let value = trip.efficiencyKwhPer100km, let average else { return false }
        return value > average
    }

    private func detail(_ trip: C10TripRecordDTO) -> String {
        var parts = [trip.startedAtNz, String(format: "%.1f km", trip.distanceKm)]
        if let from = trip.startSoc, let to = trip.endSoc {
            parts.append("\(Int(from)) → \(Int(to))%")
        }
        return parts.joined(separator: " · ")
    }

    private func bars(_ trips: [C10TripRecordDTO], average: Double?) -> [TickBars.Bar] {
        let recent = Array(trips.prefix(30).reversed())
        let top = max(recent.compactMap(\.efficiencyKwhPer100km).max() ?? 1, 1)
        return recent.enumerated().map { index, trip in
            TickBars.Bar(
                id: index,
                fraction: (trip.efficiencyKwhPer100km ?? 0) / top,
                color: isHeavy(trip, average: average) ? Palette.mid : Palette.ink
            )
        }
    }
}
