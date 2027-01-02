import SwiftUI

enum AppTab: String, CaseIterable {
    case today = "Today", usuals = "Usuals", lineup = "Line-up", review = "Review"
    var icon: String {
        switch self {
        case .today: return "🍽️"
        case .usuals: return "⭐"
        case .lineup: return "🕵️"
        case .review: return "📖"
        }
    }
    var title: String {
        switch self {
        case .today: return "Today"
        case .usuals: return "The usuals"
        case .lineup: return "The line-up"
        case .review: return "The story so far"
        }
    }
}

/// What the bottom sheet is showing. `nil` inside means a new entry.
enum SheetKind: Identifiable {
    case food(FoodEntry?), tummy(TummyEntry?), poop(PoopEntry?), settings
    var id: String {
        switch self {
        case .food(let e): return "food\(e?.id ?? "")"
        case .tummy(let e): return "tummy\(e?.id ?? "")"
        case .poop(let e): return "poop\(e?.id ?? "")"
        case .settings: return "settings"
        }
    }
}

func dayName(_ key: String, today: String) -> String {
    if key == today { return "Today" }
    if key == DayMath.shift(today, by: -1) { return "Yesterday" }
    return DayMath.localDate(key).formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
}

public struct TummyGrumblesRootView: View {
    @State private var store: TummyStore
    @State private var tab: AppTab = .today
    @State private var today = DayMath.key()
    @State private var day = DayMath.key()
    @State private var sheet: SheetKind?
    @Environment(\.scenePhase) private var phase

    public init(store: TummyStore = TummyStore()) { _store = State(initialValue: store) }

    public var body: some View {
        // The line-up is worked out once per redraw and shared by the header and the list.
        let found = tab == .lineup ? store.investigate() : nil
        VStack(spacing: 0) {
            if store.isDemo { demoBar }
            ScrollView {
                VStack(spacing: 0) {
                    header(found)
                    VStack(alignment: .leading, spacing: 14) {
                        if store.saveFailed {
                            Text("Couldn't save that. Your phone may be out of storage.").font(.headline).foregroundStyle(Look.red)
                        }
                        switch tab {
                        case .today: TodayView(store: store, day: day, today: today, sheet: $sheet, showDemo: showDemo)
                        case .usuals: UsualsView(store: store)
                        case .lineup: if let found { LineupView(store: store, found: found) }
                        case .review: ReviewView(store: store, today: today) { key in
                            day = key
                            tab = .today
                        }
                        }
                    }
                    .padding(16)
                }
            }
            .id(tab)
            dock
        }
        .font(.system(.body, design: .rounded))
        .foregroundStyle(Look.ink)
        .background(Look.paper.ignoresSafeArea())
        .preferredColorScheme(.light)
        .sheet(item: $sheet) { kind in
            Group {
                switch kind {
                case .food(let e): FoodSheet(store: store, day: day, old: e)
                case .tummy(let e): TummySheet(store: store, day: day, old: e)
                case .poop(let e): PoopSheet(store: store, day: day, old: e)
                case .settings: SettingsSheet(store: store, showDemo: showDemo)
                }
            }
            .font(.system(.body, design: .rounded))
            .foregroundStyle(Look.ink)
            .preferredColorScheme(.light)
        }
        .onChange(of: phase) { _, now in
            // Left open overnight? Roll on to the new day.
            guard now == .active, DayMath.key() != today else { return }
            if day == today { day = DayMath.key() }
            today = DayMath.key()
        }
    }

    private func showDemo() {
        sheet = nil
        store.startDemo()
        tab = .lineup
    }

    private var demoBar: some View {
        HStack {
            Text("Demo: someone else’s tummy. Nothing here is saved.").font(.system(.footnote, design: .rounded, weight: .semibold))
            Spacer()
            Button("End demo") {
                store.endDemo()
                day = today
                tab = .today
            }
            .font(.system(.footnote, design: .rounded, weight: .bold))
            .foregroundStyle(Look.ink)
            .padding(.horizontal, 14)
            .frame(minHeight: 36)
            .background(Capsule().fill(Color.white))
        }
        .foregroundStyle(Color.white)
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .background(Color(hex: "#5B3DF5"))
    }

    // MARK: Gus and his opinions

    private func header(_ found: Investigation?) -> some View {
        let data = TummyData.shared
        let log = store.day(day), last = log.tummies.max { $0.min < $1.min }
        let top = found?.suspects.first
        let level: Int
        let line: String
        switch tab {
        case .today:
            level = last?.level ?? 0
            if log.needsSafetyAdvice {
                line = "No jokes. Please read the red box."
            } else if let last {
                let lines = data.mood(last.level).lines
                line = lines[(last.min + log.tummies.count) % lines.count]
            } else {
                line = day == today ? "I'm Gus, your gut. How are we feeling?" : "Nobody asked how I was that day."
            }
        case .usuals:
            level = 0
            line = "Same again? One tap and it’s down the hatch."
        case .lineup:
            level = top?.verdict == .prime ? 2 : 1
            let alias = top.flatMap { data.trigger($0.id)?.alias } ?? ""
            if top?.verdict == .prime { line = "I knew it. It was \(alias)!" }
            else if top?.verdict == .maybe { line = "Keep an eye on \(alias)." }
            else { line = (found?.judged ?? 0) > 0 ? "No culprit yet. Keep logging." : "I need evidence. Feed me facts." }
        case .review:
            level = 0
            line = "I keep a diary. It’s mostly noises."
        }
        let colour = tab == .today && last != nil ? Color(hex: data.mood(level).colour) : Look.sky
        return VStack(spacing: 4) {
            HStack(spacing: 8) {
                if tab == .today { roundButton("chevron.left", "Day before") { day = DayMath.shift(day, by: -1) } } else { Color.clear.frame(width: 44, height: 44) }
                Text(tab == .today ? dayName(day, today: today) : tab.title).font(Look.fun(20)).frame(maxWidth: .infinity)
                if tab == .today {
                    roundButton("chevron.right", "Day after") { day = DayMath.shift(day, by: 1) }
                        .disabled(day >= today)
                        .opacity(day >= today ? 0.35 : 1)
                }
                roundButton("gearshape.fill", "Settings and help") { sheet = .settings }
            }
            HStack(alignment: .bottom, spacing: 2) {
                Text(line)
                    .font(Look.fun(18))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, 14)
                    .padding(.trailing, 24)
                    .padding(.vertical, 12)
                    .background(Bubble().fill(Color.white))
                    .overlay(Bubble().stroke(Look.ink, lineWidth: 3))
                    .padding(.bottom, 40)
                WobblyGus(level: level).frame(width: 168).id(level)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .background(colour.padding(.top, -800))
        .overlay(alignment: .bottom) { Look.ink.frame(height: 3) }
    }

    private func roundButton(_ symbol: String, _ label: String, _ action: @escaping @MainActor () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(Look.ink)
                .frame(width: 44, height: 44)
                .background(Circle().fill(Color.white))
                .overlay(Circle().stroke(Look.ink, lineWidth: 2.5))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private var dock: some View {
        HStack(spacing: 4) {
            ForEach(AppTab.allCases, id: \.self) { t in
                Button {
                    if t == .today { day = today }
                    tab = t
                } label: {
                    VStack(spacing: 1) {
                        Text(t.icon).font(.system(size: 22))
                        Text(t.rawValue).font(.system(size: 13, weight: .bold, design: .rounded)).foregroundStyle(tab == t ? Look.ink : Look.soft)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: 14).fill(tab == t ? Look.sun : Color.clear))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(tab == t ? .isSelected : [])
            }
        }
        .padding(.horizontal, 8)
        .padding(.top, 8)
        .padding(.bottom, 4)
        .background(Color.white.ignoresSafeArea(edges: .bottom))
        .overlay(alignment: .top) { Look.ink.frame(height: 3) }
    }
}
