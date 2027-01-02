// Find a charger: search or move the map anywhere in New Zealand and the list follows.

import SwiftUI
import MapKit

struct ChargersView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var showCCS2 = true
    @State private var showType2 = true
    @State private var fastOnly = false
    @State private var camera: MapCameraPosition = .automatic
    @State private var region: MKCoordinateRegion?
    @State private var followsCar = true
    @State private var query = ""
    @State private var searchNote: String?
    @State private var searching = false
    @FocusState private var searchFocused: Bool

    private var filtered: [Charger] {
        model.chargers.filter { charger in
            charger.fitting.contains { connector in
                ((showCCS2 && connector.kind == .ccs2) || (showType2 && connector.kind == .type2)) && (!fastOnly || connector.kw >= 50)
            }
        }
    }

    private var carCoordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: model.carCoordinate.lat, longitude: model.carCoordinate.lon)
    }

    private var carRegion: MKCoordinateRegion {
        MKCoordinateRegion(center: carCoordinate, span: MKCoordinateSpan(latitudeDelta: 0.12, longitudeDelta: 0.12))
    }

    /// Nearest to the middle of the map first, with broken ones last.
    private func inView(_ chargers: [Charger], _ area: MKCoordinateRegion) -> [Charger] {
        chargers.filter { area.contains($0.coordinate) }
            .map { ($0, EVRoam.distanceKm(area.center.latitude, area.center.longitude, $0.latitude, $0.longitude)) }
            .sorted { ($0.0.isOutOfOrder ? 1 : 0, $0.1) < ($1.0.isOutOfOrder ? 1 : 0, $1.1) }
            .map(\.0)
    }

    private var suggestions: [Charger] {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard searchFocused, text.count >= 2 else { return [] }
        return Array(model.chargers.filter { "\($0.name) \($0.address)".localizedCaseInsensitiveContains(text) }.prefix(5))
    }

    var body: some View {
        let area = region ?? carRegion
        let matching = filtered
        let visible = inView(matching, area)
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(subtitle).font(.footnote).foregroundStyle(Palette.muted)
                    Text("Find a charger").font(.title2.weight(.semibold))
                }
                searchBox
                HStack(spacing: 6) {
                    chip("CCS2 · DC", isOn: $showCCS2)
                    chip("Type 2 · AC", isOn: $showType2)
                    chip("50 kW+", isOn: $fastOnly)
                }
                map(ChargerPin.group(matching.filter { nearby(area).contains($0.coordinate) }, in: area))

                HStack(alignment: .firstTextBaseline) {
                    Text("On this map").font(.system(size: 15, weight: .semibold))
                    Spacer()
                    Text(visible.count == 1 ? "1 charger" : "\(visible.count) chargers").font(.caption).foregroundStyle(Palette.muted)
                }
                .padding(.top, 4)

                if let error = model.chargersError {
                    Card { Text(error).font(.footnote) }
                }
                if model.chargers.isEmpty {
                    if model.chargersError == nil { Card { Text("Loading chargers…").font(.footnote) } }
                } else if visible.isEmpty {
                    Card { Text("No matching chargers here. Move the map or zoom out.").font(.footnote) }
                }
                LazyVStack(spacing: 12) {
                    ForEach(visible.prefix(30)) { charger in
                        row(charger)
                    }
                }
                if visible.count > 30 {
                    Text("Showing the 30 closest to the middle of the map. Zoom in for the rest.")
                        .font(.caption2).foregroundStyle(Palette.muted)
                }
                Text(sourceText).font(.caption2).foregroundStyle(Palette.muted)
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 96)
        }
        .scrollDismissesKeyboard(.immediately)
        .onAppear { if followsCar { camera = .region(carRegion) } }
        .onChange(of: "\(carCoordinate.latitude),\(carCoordinate.longitude)") {
            if followsCar { camera = .region(carRegion) }
        }
        // Keeps checking while this screen is open, and straight away when the app comes back.
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            while !Task.isCancelled {
                await model.loadChargers()
                try? await Task.sleep(for: .seconds(60))
            }
        }
        .refreshable { await model.loadChargers() }
    }

    /// A little past the edges, so pins are already there when the map is dragged.
    private func nearby(_ area: MKCoordinateRegion) -> MKCoordinateRegion {
        MKCoordinateRegion(center: area.center, span: MKCoordinateSpan(
            latitudeDelta: min(area.span.latitudeDelta * 2, 180), longitudeDelta: min(area.span.longitudeDelta * 2, 360)))
    }

    private var sourceText: String {
        var text = "Source: EVRoam (NZTA open data)."
        if let updated = model.chargersUpdatedAt {
            text += " NZTA last updated it \(updated.formatted(.relative(presentation: .named)))."
        }
        if let checked = model.chargersCheckedAt {
            text += " Checked at \(checked.formatted(date: .omitted, time: .shortened))."
        }
        return text + " It shows what's out of order, but not what's in use or the price."
    }

    // MARK: Search

    private var searchBox: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(Palette.muted)
                TextField("Town, address or charger", text: $query)
                    .focused($searchFocused)
                    .submitLabel(.search)
                    .autocorrectionDisabled()
                    .onSubmit { Task { await search() } }
                    .onChange(of: query) { searchNote = nil }
                if searching {
                    ProgressView()
                } else if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(Palette.mid).frame(width: 44, height: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear search")
                }
            }
            .padding(.leading, 14)
            .padding(.trailing, query.isEmpty || searching ? 14 : 0)
            .frame(height: 48)
            ForEach(suggestions) { charger in
                Divider().padding(.leading, 14)
                Button { show(charger) } label: {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(charger.name).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                        Text(charger.address).font(.system(size: 12)).foregroundStyle(Palette.muted).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .padding(.horizontal, 14)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if let searchNote {
                Text(searchNote).font(.footnote).foregroundStyle(Palette.muted).padding(.horizontal, 14).padding(.bottom, 12)
            }
        }
        .background(Palette.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func show(_ charger: Charger) {
        searchFocused = false
        query = charger.name
        move(to: MKCoordinateRegion(center: charger.coordinate, span: MKCoordinateSpan(latitudeDelta: 0.02, longitudeDelta: 0.02)))
    }

    private func move(to target: MKCoordinateRegion) {
        followsCar = false
        withAnimation { camera = .region(target) }
    }

    private func search() async {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        searching = true
        defer { searching = false }
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = text
        request.region = MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: -41, longitude: 173.5), span: MKCoordinateSpan(latitudeDelta: 14, longitudeDelta: 13))
        let places = try? await MKLocalSearch(request: request).start()
        if let place = places?.mapItems.first(where: { $0.placemark.isoCountryCode == "NZ" }) {
            // At least a few kilometres across, so a street address still shows what's around it.
            let found = place.placemark.region as? CLCircularRegion
            let span = min(max((found?.radius ?? 0) * 2 / 111_000, 0.06), 0.5)
            move(to: MKCoordinateRegion(center: place.placemark.coordinate, span: MKCoordinateSpan(latitudeDelta: span, longitudeDelta: span)))
        } else if let charger = model.chargers.first(where: { "\($0.name) \($0.address)".localizedCaseInsensitiveContains(text) }) {
            show(charger)
        } else {
            searchNote = places == nil ? "Couldn't search just now. Check your connection, or move the map instead." : "Nothing found in New Zealand for that."
        }
    }

    // MARK: Map

    private func map(_ pins: [ChargerPin]) -> some View {
        Map(position: $camera) {
            Annotation("C10", coordinate: carCoordinate) {
                Circle().fill(Palette.ink).frame(width: 14, height: 14).overlay(Circle().stroke(Color.white, lineWidth: 3))
            }
            ForEach(pins) { pin in
                Annotation(pin.chargers[0].name, coordinate: pin.coordinate) {
                    Button { move(to: pin.region) } label: { pinLabel(pin) }.buttonStyle(.plain)
                }
                .annotationTitles(.hidden)
            }
        }
        .mapStyle(.standard(pointsOfInterest: .excludingAll))
        .onMapCameraChange(frequency: .onEnd) { context in
            region = context.region
            if camera.positionedByUser { followsCar = false }
        }
        .frame(height: 320)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(alignment: .bottomTrailing) {
            if !followsCar {
                Button {
                    followsCar = true
                    withAnimation { camera = .region(carRegion) }
                } label: {
                    Image(systemName: "car.fill")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(Color.white)
                        .frame(width: 44, height: 44)
                        .background(Palette.ink, in: Circle())
                }
                .buttonStyle(.plain)
                .padding(10)
                .accessibilityLabel("Back to the car")
            }
        }
    }

    @ViewBuilder
    private func pinLabel(_ pin: ChargerPin) -> some View {
        if pin.chargers.count > 1 {
            Text("\(pin.chargers.count)")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(Color.white)
                .frame(minWidth: 32, minHeight: 32)
                .background(Palette.ink, in: Circle())
                .overlay(Circle().stroke(Color.white, lineWidth: 2))
                .accessibilityLabel("\(pin.chargers.count) chargers, zoom in")
        } else {
            let charger = pin.chargers[0]
            Label(charger.isOutOfOrder ? "Out" : "\(Int(charger.bestKw))", systemImage: charger.isOutOfOrder ? "bolt.slash.fill" : "bolt.fill")
                .font(.system(size: 12, weight: .semibold))
                .padding(.horizontal, 9)
                .frame(height: 26)
                .foregroundStyle(charger.isOutOfOrder ? Palette.muted : Palette.ink)
                .background(charger.isOutOfOrder ? Palette.track : Color.white, in: Capsule())
                .overlay(Capsule().stroke(Palette.track, lineWidth: 1))
                .accessibilityLabel("\(charger.name), \(charger.summary)")
        }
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
                    Text("\(charger.distanceText) from car · \(charger.address)").font(.system(size: 12)).foregroundStyle(Palette.muted).lineLimit(1)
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
