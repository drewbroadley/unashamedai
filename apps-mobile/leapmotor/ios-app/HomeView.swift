import SwiftUI

struct HomeView: View {
    @EnvironmentObject private var model: AppModel
    @Binding var showSettings: Bool

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                header
                if let status = model.status {
                    hero(status)
                    limitPicker(status)
                    controls(status)
                    nearestCharger
                } else {
                    Card { Text(model.message ?? "Loading the car…").font(.subheadline) }
                }
                if let message = model.message, model.status != nil {
                    Text(message).font(.footnote).foregroundStyle(Palette.muted).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 96)
        }
        .refreshable { await model.load() }
        .task { if model.chargers.isEmpty { await model.loadChargers() } }
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(model.isDemo ? "Demo data" : "Connected").font(.footnote).foregroundStyle(Palette.muted)
                Text(model.status?.vehicle.nickname ?? "C10").font(.title2.weight(.semibold))
            }
            Spacer()
            HStack(spacing: 7) {
                Circle().fill(model.status?.freshness.isStale == true ? Palette.mid : model.accent).frame(width: 7, height: 7)
                Text(freshnessText).font(.caption.weight(.medium))
            }
            .padding(.horizontal, 12)
            .frame(height: 34)
            .background(Palette.card, in: Capsule())
            Button {
                showSettings = true
            } label: {
                Image(systemName: "gearshape").font(.system(size: 17, weight: .medium)).frame(width: 44, height: 44)
            }
            .accessibilityLabel("Settings")
        }
    }

    private var freshnessText: String {
        guard let f = model.status?.freshness else { return "No data" }
        guard let age = f.ageSeconds else { return f.isStale ? "Stale" : "Live" }
        let ago = age < 90 ? "\(age) s ago" : (age < 5400 ? "\(age / 60) min ago" : "\(age / 3600) h ago")
        return (f.isStale ? "Stale · " : "Live · ") + ago
    }

    private func plugKind(_ battery: C10BatteryDTO) -> PlugKind {
        switch battery.chargerState {
        case .unplugged: return .none
        case .dc: return .dc
        case .ac: return battery.powerKw > 0 && battery.powerKw <= 2.5 ? .trickle : .ac
        case .plugged: return .ac
        }
    }

    private func carState(_ status: C10VehicleStatusResponse) -> CarState {
        var car = CarState()
        car.bootOpen = status.security.bootOpen
        car.plug = plugKind(status.battery)
        car.powerKw = status.battery.powerKw
        car.psiFL = status.tires.flPsi
        car.psiFR = status.tires.frPsi
        car.psiRL = status.tires.rlPsi
        car.psiRR = status.tires.rrPsi
        car.cabinTempC = status.climate.interiorTempC
        car.climateRunning = model.quickClimateRunning
        return car
    }

    private func finishText(_ battery: C10BatteryDTO) -> (String, String)? {
        guard battery.chargerState == .ac || battery.chargerState == .dc, let minutes = battery.remainMinutes else { return nil }
        let done = Date().addingTimeInterval(Double(minutes) * 60)
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        let left = minutes >= 60 ? "\(minutes / 60) h \(String(format: "%02d", minutes % 60)) m" : "\(minutes) m"
        return ("Ready at \(formatter.string(from: done))", "\(left) to \(battery.chargeLimitPercent)%")
    }

    private func hero(_ status: C10VehicleStatusResponse) -> some View {
        let battery = status.battery
        let soc = Double(battery.soc ?? Int((battery.preciseSoc ?? 0).rounded()))
        let limit = Double(battery.chargeLimitPercent)
        let charging = battery.chargerState == .ac || battery.chargerState == .dc
        let height: CGFloat = 350

        return ZStack(alignment: .topLeading) {
            Palette.empty
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                Rectangle().fill(model.accent).frame(height: 2)
                Rectangle().fill(Palette.card).frame(height: max(0, height * soc / 100 - 2))
            }
            Rectangle()
                .stroke(style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                .frame(height: 1)
                .offset(y: height * (1 - limit / 100))
            Text("Limit \(battery.chargeLimitPercent)%")
                .font(.system(size: 12, weight: .semibold))
                .offset(x: 18, y: max(4, height * (1 - limit / 100) - 20))

            Button {
                model.tab = .charges
            } label: {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 2) {
                        Text("\(Int(soc))").font(.system(size: 84, weight: .semibold)).tracking(-4)
                        Text("%").font(.system(size: 26, weight: .semibold))
                    }
                    if let range = battery.rangeKm {
                        Text("\(range) km range").font(.system(size: 13, weight: .medium))
                    }
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(Int(soc)) percent, open charge history")
            .offset(x: 18, y: 84)

            VStack(alignment: .leading, spacing: 4) {
                if charging {
                    Label(String(format: "%.1f kW %@", battery.powerKw, battery.chargerState == .dc ? "DC" : "AC"), systemImage: "bolt.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 11)
                        .frame(height: 28)
                        .background(model.accent, in: Capsule())
                        .padding(.bottom, 6)
                }
                if let finish = finishText(battery) {
                    Text(finish.0).font(.system(size: 19, weight: .semibold))
                    Text(finish.1).font(.system(size: 13, weight: .medium))
                }
                Text(closedText(status)).font(.system(size: 13)).foregroundStyle(Palette.muted)
            }
            .frame(width: 150, alignment: .leading)
            .frame(maxHeight: .infinity, alignment: .bottom)
            .padding(.leading, 18)
            .padding(.bottom, 16)

            HStack {
                Spacer(minLength: 0)
                CarTopView(state: carState(status), accent: model.accent) { mode in
                    Task { await model.quickClimate(mode) }
                }
                .frame(width: 238, height: 329)
                .padding(.top, 8)
                .padding(.trailing, -12)
            }
        }
        .frame(height: height)
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
    }

    private func closedText(_ status: C10VehicleStatusResponse) -> String {
        var open: [String] = []
        if status.security.doorsOpen { open.append("a door") }
        if status.security.bootOpen { open.append("the boot") }
        return open.isEmpty ? "Doors and boot closed" : "Open: " + open.joined(separator: ", ")
    }

    private func limitPicker(_ status: C10VehicleStatusResponse) -> some View {
        let current = status.battery.chargeLimitPercent
        return HStack(spacing: 4) {
            ForEach([90, 100], id: \.self) { value in
                Button {
                    Task { await model.setLimit(value) }
                } label: {
                    Text(value == 90 ? "90% Daily" : "100% Trip")
                        .font(.system(size: 14, weight: current == value ? .semibold : .medium))
                        .foregroundStyle(current == value ? Color.white : Palette.muted)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(current == value ? Palette.ink : Color.clear, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .background(Palette.card, in: Capsule())
        .disabled(model.busy)
    }

    private func controls(_ status: C10VehicleStatusResponse) -> some View {
        let locked = status.security.locked
        let bootOpen = status.security.bootOpen
        return HStack(spacing: 10) {
            Button {
                Task { await model.toggleLock() }
            } label: {
                HStack(spacing: 14) {
                    Image(systemName: locked ? "lock.fill" : "lock.open.fill")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(Color.white)
                        .frame(width: 48, height: 48)
                        .background(Palette.ink, in: Circle())
                    VStack(alignment: .leading, spacing: 2) {
                        Text(locked ? "Locked" : "Unlocked").font(.system(size: 17, weight: .semibold))
                        Text(locked ? "Tap to unlock" : "Tap to lock").font(.system(size: 13)).foregroundStyle(Palette.muted)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 16)
                .frame(height: 92)
                .background(Palette.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            }
            .buttonStyle(.plain)

            Button {
                Task { await model.toggleBoot() }
            } label: {
                VStack(alignment: .leading, spacing: 8) {
                    Image(systemName: "car.side.rear.open").font(.system(size: 20, weight: .medium))
                    Text(bootOpen ? "Close boot" : "Open boot").font(.system(size: 14, weight: .semibold))
                }
                .padding(.horizontal, 14)
                .frame(width: 124, height: 92, alignment: .leading)
                .background(Palette.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            }
            .buttonStyle(.plain)
        }
        .disabled(model.busy || !status.capabilities.canWrite)
    }

    @ViewBuilder
    private var nearestCharger: some View {
        if let best = model.chargers.first(where: { $0.bestKw >= 50 && $0.hasCCS2 }) ?? model.chargers.first(where: { !$0.isOutOfOrder }) {
            Button {
                model.tab = .chargers
            } label: {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(best.name).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                        Text("Nearest fast charger · \(Int(best.bestKw)) kW · \(best.distanceText)")
                            .font(.system(size: 12)).foregroundStyle(Palette.muted).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(Color.white)
                        .frame(width: 44, height: 44)
                        .background(Palette.ink, in: Circle())
                }
                .padding(.leading, 16)
                .padding(.trailing, 8)
                .frame(height: 64)
                .background(Palette.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            }
            .buttonStyle(.plain)
        }
    }
}
