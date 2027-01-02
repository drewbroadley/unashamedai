import SwiftUI

func tagLine(_ tags: [String], _ store: TummyStore) -> String {
    tags.compactMap { id in TummyData.shared.trigger(id).map { (store.isAvoiding(id) ? "🚫 " : "") + $0.label } }.joined(separator: ", ")
}

struct LogRow<Picture: View>: View {
    let title: String
    let detail: String
    var time = ""
    var tint = Look.plate
    @ViewBuilder let picture: Picture

    var body: some View {
        HStack(spacing: 12) {
            picture
                .frame(width: 46, height: 46)
                .background(tint)
                .clipShape(RoundedRectangle(cornerRadius: 14))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(.body, design: .rounded, weight: .semibold)).multilineTextAlignment(.leading)
                if !detail.isEmpty { Text(detail).small().multilineTextAlignment(.leading) }
            }
            Spacer(minLength: 4)
            if !time.isEmpty { Text(time).small() }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .card()
    }
}

struct EmptyNote: View {
    let title: String
    let text: String
    var body: some View {
        VStack(spacing: 4) {
            Text(title).font(Look.fun(18))
            Text(text).small().multilineTextAlignment(.center)
        }
        .padding(20)
        .frame(maxWidth: .infinity)
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(Color(hex: "#CDBFD6"), style: StrokeStyle(lineWidth: 2.5, dash: [7, 6])))
    }
}

// MARK: - Today

struct TodayView: View {
    let store: TummyStore
    let day: String
    let today: String
    @Binding var sheet: SheetKind?
    let showDemo: @MainActor () -> Void

    private enum Item: Identifiable {
        case food(FoodEntry), tummy(TummyEntry), poop(PoopEntry)
        var id: String {
            switch self {
            case .food(let e): return e.id
            case .tummy(let e): return e.id
            case .poop(let e): return e.id
            }
        }
        var min: Int {
            switch self {
            case .food(let e): return e.min
            case .tummy(let e): return e.min
            case .poop(let e): return e.min
            }
        }
    }

    var body: some View {
        let log = store.day(day)
        let items = (log.foods.map(Item.food) + log.tummies.map(Item.tummy) + log.poops.map(Item.poop)).sorted { $0.min > $1.min }

        if !store.db.settings.welcomed {
            VStack(alignment: .leading, spacing: 10) {
                Text("Something you ate?").font(Look.fun(25))
                Text("Log what goes in, how your tummy feels, and what comes out. After a week or two, the line-up shows which foods tend to turn up before trouble.")
                HStack(spacing: 10) {
                    Button("Let’s eat") { store.welcome() }.buttonStyle(Squash())
                    Button("Show me a demo", action: showDemo).buttonStyle(Squash(fill: .white))
                }
                .padding(.bottom, 4)
            }
            .padding(14)
            .card()
        }
        if log.hasUrgentSymptom { SafetyBox(kind: "allergy") }
        if log.hasBlood { SafetyBox(kind: "blood") }

        HStack(spacing: 10) {
            bigButton("🍽️", "I ate", Look.sun) { sheet = .food(nil) }
            bigButton("🌋", "My tummy", Look.gum) { sheet = .tummy(nil) }
            bigButton("💩", "I pooped", Color(hex: "#D9A883")) { sheet = .poop(nil) }
        }
        .padding(.bottom, 5)

        if !store.db.usuals.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(store.db.usuals) { u in
                        Chip(label: "\(u.icon) \(u.name)") {
                            store.save(FoodEntry(icon: u.icon, name: u.name, min: DayMath.minuteNow(), tags: u.tags), on: day)
                        }
                    }
                }
                .padding(2)
            }
        }
        if day == today, !log.foods.isEmpty, !log.hasCheckin {
            Text("Log happy tummies too. Gus can only clear a food’s name if you say when things went well.").small()
        }

        VStack(spacing: 8) {
            if items.isEmpty {
                EmptyNote(title: day == today ? "Nothing in, nothing out" : "Nothing logged", text: "Tap a button above to start the day’s story.")
            }
            ForEach(items) { item in
                Button { open(item) } label: { row(item) }.buttonStyle(.plain)
            }
        }
    }

    private func open(_ item: Item) {
        switch item {
        case .food(let e): sheet = .food(e)
        case .tummy(let e): sheet = .tummy(e)
        case .poop(let e): sheet = .poop(e)
        }
    }

    @ViewBuilder private func row(_ item: Item) -> some View {
        let data = TummyData.shared
        switch item {
        case .food(let e):
            LogRow(title: e.name, detail: tagLine(e.tags, store), time: Words.clock(e.min)) { Text(e.icon).font(.system(size: 25)) }
        case .tummy(let e):
            LogRow(title: data.mood(e.level).name, detail: e.symptoms.compactMap { data.symptom($0)?.label }.joined(separator: ", "),
                   time: Words.clock(e.min), tint: Color(hex: data.mood(e.level).colour)) { Gus(level: e.level).padding(2) }
        case .poop(let e):
            LogRow(title: data.poop(e.type).name, detail: "Type \(e.type)" + (e.rush ? ", had to run" : "") + (e.blood ? ", blood" : ""),
                   time: Words.clock(e.min), tint: Color(hex: "#F1E3D6")) { PoopArt(type: e.type).padding(3) }
        }
    }

    private func bigButton(_ icon: String, _ label: String, _ fill: Color, _ action: @escaping @MainActor () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Text(icon).font(.system(size: 29))
                Text(label).font(Look.fun(16)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .padding(.horizontal, -10)
        }
        .buttonStyle(Squash(fill: fill, wide: true))
    }
}

// MARK: - Usuals

struct UsualsView: View {
    let store: TummyStore

    var body: some View {
        let regulars = store.regulars()
        Text("One-tap favourites").font(Look.fun(25))
        Text("These sit on the Today screen. Tap one there to log it straight away.").foregroundStyle(Look.soft)
        if store.db.usuals.isEmpty {
            EmptyNote(title: "No usuals yet", text: "When you log a food, tick “Keep as a usual”.")
        }
        ForEach(store.db.usuals) { u in
            row(u, "Remove", Look.red) { store.removeUsual(u.id) }
        }
        if !regulars.isEmpty {
            Text("You keep eating these").font(Look.fun(18))
            ForEach(regulars) { u in
                row(u, "Add", Look.ink) { store.addUsual(icon: u.icon, name: u.name, tags: u.tags) }
            }
        }
    }

    private func row(_ u: Usual, _ label: String, _ colour: Color, _ action: @escaping @MainActor () -> Void) -> some View {
        let tags = tagLine(u.tags, store)
        return LogRow(title: u.name, detail: tags.isEmpty ? "No triggers tagged" : tags) { Text(u.icon).font(.system(size: 25)) }
            .overlay(alignment: .trailing) {
                Button(label, action: action)
                    .font(.system(.subheadline, design: .rounded, weight: .bold))
                    .foregroundStyle(colour)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 44)
                    .background(Color.white)
                    .padding(.trailing, 4)
            }
    }
}

// MARK: - Line-up

struct LineupView: View {
    let store: TummyStore
    let found: Investigation
    @State private var open: String?
    @State private var hours = 8

    var body: some View {
        let loud = found.suspects.filter(\.verdict.isFlagged), rest = found.suspects.filter { !$0.verdict.isFlagged }
        let data = TummyData.shared

        Text("Blame food for trouble within").font(.system(.body, design: .rounded, weight: .bold))
        Picker("Time window", selection: $hours) {
            Text("4 hours").tag(4)
            Text("8 hours").tag(8)
            Text("24 hours").tag(24)
        }
        .pickerStyle(.segmented)
        .onAppear { hours = store.db.settings.windowHours }
        .onChange(of: hours) { _, new in
            if new != store.db.settings.windowHours { store.setWindow(new) }
        }
        Text(summary).small()

        if loud.isEmpty {
            EmptyNote(title: found.judged > 0 ? "Nobody’s sweating yet" : "The line-up is empty",
                      text: (found.judged > 0 ? "Nothing stands out from chance so far." : "Log some meals, then how you felt after.") + " A week or two of logs usually gives Gus something to work with.")
        }
        ForEach(loud) { mug($0, loud: true) }
        if !found.foods.isEmpty {
            Text("Repeat offenders").font(Look.fun(18))
            Text("Single foods that keep turning up at the scene.").small()
            ForEach(found.foods) { mug($0, loud: true) }
        }
        if !rest.isEmpty {
            Text("Also questioned").font(Look.fun(18))
            ForEach(rest) { mug($0, loud: false) }
        }
        VStack(alignment: .leading, spacing: 8) {
            Text("Before you sentence anyone").font(Look.fun(18))
            ForEach(data.advice, id: \.self) { Text("• " + $0).font(.system(.footnote, design: .rounded)) }
        }
        .padding(14)
        .card()
    }

    private var summary: String {
        var s = found.judged > 0 ? "\(Words.count(found.judged, "meal")) checked, \(found.rough) followed by trouble." : "No meals checked yet."
        if found.waiting > 0 {
            s += " \(Words.count(found.waiting, "meal")) can’t count because there’s no tummy or poop check-in after \(found.waiting == 1 ? "it" : "them")."
        }
        return s + " Trouble means a grumpy or volcanic tummy, or a poop of type 1, 2, 6 or 7."
    }

    private func icon(_ s: Suspect) -> String {
        if let t = TummyData.shared.trigger(s.id) { return t.icon }
        for d in store.db.daysByDate.values { if let f = d.foods.first(where: { $0.name == s.id }) { return f.icon } }
        return "🍽️"
    }

    private func tint(_ v: Verdict) -> Color {
        switch v {
        case .prime: return Color(hex: "#FFC2BA")
        case .maybe: return Color(hex: "#FFE58F")
        case .innocent: return Color(hex: "#BDEBD9")
        default: return Look.wash
        }
    }

    private func mug(_ s: Suspect, loud: Bool) -> some View {
        let data = TummyData.shared, trigger = data.trigger(s.id), isOpen = open == s.id, avoid = store.isAvoiding(s.id)
        let label = trigger?.label ?? s.id
        return VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(.snappy) { open = isOpen ? nil : s.id }
            } label: {
                HStack(spacing: 12) {
                    Text(icon(s)).font(.system(size: 30)).frame(width: 48, height: 52).background(RoundedRectangle(cornerRadius: 12).fill(tint(s.verdict)))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(label + (avoid ? " 🚫" : "")).font(Look.fun(18)).multilineTextAlignment(.leading)
                        Text(trigger.map { "aka \($0.alias)" } ?? "Eaten \(Words.count(s.n, "time"))").small()
                    }
                    Spacer(minLength: 4)
                    Text(data.verdicts[s.verdict.rawValue]?.label ?? "")
                        .font(.system(size: 13, weight: .heavy, design: .rounded))
                        .foregroundStyle(s.verdict == .prime ? Color.white : Look.ink)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: 8).fill(s.verdict == .prime ? Look.red : s.verdict == .maybe ? Look.sun : tint(s.verdict)))
                        .rotationEffect(.degrees(s.verdict == .prime ? -3 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(isOpen ? "Hides the details" : "Shows the details")

            if loud || isOpen {
                bar("With it", s.hits, s.n, Look.red)
                bar("Without it", s.otherHits, s.otherN, Color(hex: "#8C7C9A"))
            }
            if isOpen {
                Text(story(s, label.lowercased())).font(.system(.subheadline, design: .rounded))
                if s.verdict == .thin { Text("It takes at least 3 meals with it and 3 without before Gus will say anything.").small() }
                if !s.mates.isEmpty {
                    Text("Might just be in bad company. You nearly always have this with \(s.mates.compactMap { data.trigger($0)?.label.lowercased() }.joined(separator: " and ")). Try it without.")
                        .font(.system(.subheadline, design: .rounded, weight: .bold))
                }
                if let trigger {
                    if !trigger.note.isEmpty { Text(trigger.note).font(.system(.subheadline, design: .rounded, weight: .bold)) }
                    Button(avoid ? "Take off the naughty list" : "🚫 Put on the naughty list") { store.toggleAvoid(s.id) }
                        .buttonStyle(Squash(fill: .white, wide: true))
                        .padding(.bottom, 5)
                }
            }
        }
        .padding(14)
        .card(loud ? Look.ink : Look.line, width: loud ? 3 : 2)
    }

    private func story(_ s: Suspect, _ label: String) -> String {
        var t = "Trouble followed \(s.hits) of \(Words.count(s.n, "meal")) with \(label), and \(s.otherHits) of \(s.otherN) without."
        if let delay = s.delay { t += " It usually started about \(Words.gap(delay)) later." }
        let symptoms = s.symptoms.compactMap { TummyData.shared.symptom($0)?.label.lowercased() }.joined(separator: ", ")
        return symptoms.isEmpty ? t : t + " Mostly: \(symptoms)."
    }

    private func bar(_ label: String, _ hits: Int, _ n: Int, _ colour: Color) -> some View {
        HStack(spacing: 8) {
            Text(label).frame(width: 84, alignment: .leading)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Look.wash)
                    Capsule().fill(colour).frame(width: n > 0 ? geo.size.width * CGFloat(hits) / CGFloat(n) : 0)
                }
            }
            .frame(height: 15)
            Text("\(hits) of \(n)").frame(width: 68, alignment: .trailing)
        }
        .font(.system(.footnote, design: .rounded, weight: .semibold))
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Review

struct ReviewView: View {
    let store: TummyStore
    let today: String
    let openDay: @MainActor (String) -> Void
    @State private var period = 0

    private struct Column: Identifiable {
        let id: Int
        let label: String
        let days: [String]
    }

    private var columns: [Column] {
        switch period {
        case 0:
            return (0..<14).map { i in
                let k = DayMath.shift(today, by: i - 13)
                return Column(id: i, label: String(Int(k.suffix(2)) ?? 0), days: [k])
            }
        case 1:
            return (0..<12).map { i in
                let end = DayMath.shift(today, by: (i - 11) * 7), start = DayMath.shift(end, by: -6)
                let label = "\(Int(start.suffix(2)) ?? 0)/\(Int(start.dropFirst(5).prefix(2)) ?? 0)"
                return Column(id: i, label: i % 2 == 0 ? label : "", days: (0..<7).map { DayMath.shift(end, by: -$0) })
            }
        default:
            let year = Int(today.prefix(4)) ?? 2027, month = Int(today.dropFirst(5).prefix(2)) ?? 1
            return (0..<12).map { i in
                let m = year * 12 + month - 1 - 11 + i
                let prefix = String(format: "%04d-%02d", m / 12, m % 12 + 1)
                return Column(id: i, label: Array("JFMAMJJASOND").map(String.init)[m % 12], days: store.db.daysByDate.keys.filter { $0.hasPrefix(prefix) })
            }
        }
    }

    var body: some View {
        let cols = columns, data = TummyData.shared
        let logs = cols.flatMap(\.days).compactMap { store.db.daysByDate[$0] }
        let checked = logs.filter(\.hasCheckin), rough = checked.filter(\.isRough).count
        let types = Dictionary(grouping: logs.flatMap(\.poops), by: \.type).mapValues(\.count)
        let common = types.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.first?.key

        Picker("Period", selection: $period) {
            Text("14 days").tag(0)
            Text("12 weeks").tag(1)
            Text("Year").tag(2)
        }
        .pickerStyle(.segmented)
        HStack(spacing: 8) {
            fact("\(checked.count - rough)", "good days")
            fact("\(rough)", "rough days")
            fact(common.map { "Type \($0)" } ?? "–", common.map { data.poop($0).name } ?? "usual poop")
        }
        VStack(alignment: .leading, spacing: 10) {
            Text(period == 0 ? "Worst grumble each day" : "Share of days that were rough").font(Look.fun(18))
            HStack(alignment: .top, spacing: 3) { ForEach(cols) { column($0) } }
            if period == 0 {
                HStack(spacing: 14) {
                    key("slow", "Hard poop")
                    key("ok", "Good poop")
                    key("fast", "Runny poop")
                }
                Text("Tap a day to open it.").small()
            }
        }
        .padding(14)
        .card()
        VStack(alignment: .leading, spacing: 10) {
            Text("Seeing your GP or dietitian?").font(Look.fun(18))
            Text("Share a tidy summary with the jokes taken out.")
            ShareLink(item: store.report(today: today)) { Text("Share the sensible version") }
                .buttonStyle(Squash(fill: .white))
                .padding(.bottom, 5)
        }
        .padding(14)
        .card()
    }

    private func fact(_ value: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(Look.fun(24)).lineLimit(1).minimumScaleFactor(0.6)
            Text(label).small().multilineTextAlignment(.center)
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 16).fill(Color.white))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Look.line, lineWidth: 2))
    }

    @ViewBuilder private func column(_ c: Column) -> some View {
        if period == 0, let dayKey = c.days.first {
            let log = store.day(dayKey), level = log.worstLevel
            Button { openDay(dayKey) } label: {
                VStack(spacing: 4) {
                    tube(level.map { [0.14, 0.4, 0.7, 1.0][$0] }, level.map { Color(hex: TummyData.shared.mood($0).colour) } ?? .clear)
                    VStack(spacing: 2) { ForEach(log.poops.prefix(3)) { dot(TummyData.shared.poop($0.type).kind) } }.frame(height: 36, alignment: .top)
                    tick(c.label)
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(dayName(dayKey, today: today)): \(level.map { TummyData.shared.mood($0).name } ?? "no tummy check-in"), \(Words.count(log.poops.count, "poop"))")
        } else {
            let logs = c.days.compactMap { store.db.daysByDate[$0] }.filter(\.hasCheckin)
            let share = logs.isEmpty ? nil : Double(logs.filter(\.isRough).count) / Double(logs.count)
            VStack(spacing: 4) {
                tube(share.map { max(0.08, $0) }, Color(hex: (share ?? 0) >= 0.5 ? "#FF7A6B" : (share ?? 0) >= 0.2 ? "#FFD95A" : "#7ED9B5"))
                tick(c.label)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(share.map { "\(Int(($0 * 100).rounded()))% rough days" } ?? "No check-ins")
        }
    }

    private func tick(_ label: String) -> some View {
        Text(label.isEmpty ? " " : label).font(.system(size: 11, weight: .bold, design: .rounded)).foregroundStyle(Look.soft).fixedSize().frame(maxWidth: .infinity)
    }
    private func tube(_ share: Double?, _ colour: Color) -> some View {
        ZStack(alignment: .bottom) {
            RoundedRectangle(cornerRadius: 8).fill(Color(hex: "#F5F1F7"))
            if let share {
                RoundedRectangle(cornerRadius: 8).fill(colour).overlay(RoundedRectangle(cornerRadius: 8).stroke(Look.ink, lineWidth: 2)).frame(height: 112 * share)
            }
        }
        .frame(height: 112)
        .frame(maxWidth: 26)
    }
    private func dot(_ kind: String) -> some View {
        RoundedRectangle(cornerRadius: kind == "slow" ? 2 : 5)
            .fill(Color(hex: kind == "slow" ? "#4B2D1C" : kind == "fast" ? "#E0A04C" : "#9A6240"))
            .frame(width: 10, height: 10)
    }
    private func key(_ kind: String, _ label: String) -> some View {
        HStack(spacing: 5) {
            dot(kind)
            Text(label).small()
        }
    }
}
