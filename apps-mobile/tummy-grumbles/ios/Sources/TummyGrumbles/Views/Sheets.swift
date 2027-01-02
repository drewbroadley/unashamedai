import SwiftUI

/// Shared frame for every sheet: a title, a close button and scrolling content.
struct SheetFrame<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text(title).font(Look.fun(25)).frame(maxWidth: .infinity, alignment: .leading)
                    Button { dismiss() } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 16, weight: .bold))
                            .frame(width: 44, height: 44)
                            .background(Circle().fill(Color.white))
                            .overlay(Circle().stroke(Look.ink, lineWidth: 2.5))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Close")
                }
                content
            }
            .padding(16)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Look.paper.ignoresSafeArea())
    }
}

/// An untouched time means "now", worked out on saving. Nothing can happen later than now.
struct WhenPicker: View {
    @Binding var min: Int?
    @State private var time = Date()

    var body: some View {
        DatePicker("When?", selection: $time, displayedComponents: .hourAndMinute)
            .font(.system(.body, design: .rounded, weight: .bold))
            .onAppear {
                if let m = min { time = Calendar.current.date(bySettingHour: m / 60, minute: m % 60, second: 0, of: Date()) ?? Date() }
            }
            .onChange(of: time) { _, new in
                // Ignore the change that onAppear makes, so an untouched time stays untouched.
                let m = DayMath.minuteNow(new)
                if m != (min ?? DayMath.minuteNow()) { min = m }
            }
    }
    static func stamp(_ min: Int?, on day: String) -> Int {
        let now = DayMath.minuteNow(), m = min ?? now
        return day == DayMath.key() ? Swift.min(m, now) : m
    }
}

struct NoteField: View {
    @Binding var note: String
    var body: some View {
        TextField("Note (optional)", text: $note).inputBox()
            .onChange(of: note) { _, text in if text.count > 200 { note = String(text.prefix(200)) } }
    }
}

extension View {
    func inputBox() -> some View {
        padding(.horizontal, 13)
            .padding(.vertical, 12)
            .background(RoundedRectangle(cornerRadius: 14).fill(Color.white))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Look.ink, lineWidth: 2.5))
    }
}

struct SaveButtons: View {
    let label: String
    var ready = true
    let save: @MainActor () -> Void
    let delete: (@MainActor () -> Void)?

    var body: some View {
        Button(label, action: save).buttonStyle(Squash(wide: true)).disabled(!ready).opacity(ready ? 1 : 0.45).padding(.bottom, 5)
        if let delete {
            Button("Delete this", role: .destructive, action: delete).foregroundStyle(Look.red).frame(maxWidth: .infinity, minHeight: 44)
        }
    }
}

// MARK: - Food

struct FoodSheet: View {
    let store: TummyStore
    let day: String
    let old: FoodEntry?
    @State private var query = ""
    @State private var picked: FoodEntry?
    @State private var min: Int?
    @State private var keep = false
    @FocusState private var typing: Bool
    @Environment(\.dismiss) private var dismiss

    init(store: TummyStore, day: String, old: FoodEntry?) {
        self.store = store
        self.day = day
        self.old = old
        _picked = State(initialValue: old)
        _min = State(initialValue: old?.min)
    }

    private func remove() {
        if let old { store.delete(old.id, on: day) }
        dismiss()
    }

    var body: some View {
        if let food = picked {
            SheetFrame(title: "\(food.icon) \(food.name)") { details(food) }
        } else {
            SheetFrame(title: "What went in?") { finder }
        }
    }

    private func choose(_ icon: String, _ name: String, _ tags: [String]) {
        typing = false
        picked = FoodEntry(icon: icon, name: name, min: 0, tags: tags)
    }

    @ViewBuilder private var finder: some View {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        TextField("Try flat white, pie, kumara", text: $query).focused($typing).autocorrectionDisabled().submitLabel(.search).inputBox()
            .onAppear { typing = true }
        if text.isEmpty {
            ForEach(store.db.usuals) { u in
                option(u.icon, u.name, "One of your usuals") { choose(u.icon, u.name, u.tags) }
            }
            if store.db.usuals.isEmpty {
                Text("Search \(FoodFinder.shared.foods.count.formatted()) foods from the NZ food database, or type your own, like “Nana’s curry”.").foregroundStyle(Look.soft)
            }
        } else {
            option("✏️", "Add “\(text)”", "Use my own words") { choose("🍽️", text, FoodFinder.shared.guessTags(text)) }
            ForEach(FoodFinder.shared.search(text, limit: 20)) { f in
                let tags = FoodFinder.shared.guessTags(f.name, fatG: f.fatG)
                option(f.icon, f.name, tagLine(tags, store)) { choose(f.icon, f.name, tags) }
            }
        }
    }

    private func option(_ icon: String, _ name: String, _ detail: String, _ action: @escaping @MainActor () -> Void) -> some View {
        Button(action: action) {
            LogRow(title: name, detail: detail) { Text(icon).font(.system(size: 25)) }
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private func details(_ food: FoodEntry) -> some View {
        let bad = food.tags.filter(store.isAvoiding).compactMap { TummyData.shared.trigger($0)?.label.lowercased() }
        if !bad.isEmpty {
            Text("🚫 On your naughty list. This looks like it has \(bad.joined(separator: " and ")) in it.")
                .font(.system(.body, design: .rounded, weight: .bold))
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 18).fill(Color(hex: "#FFF0EE")))
                .overlay(RoundedRectangle(cornerRadius: 18).stroke(Look.red, lineWidth: 3))
        }
        Text("What’s in it?").font(Look.fun(18))
        Text("Guessed from the name, so fix anything that’s wrong. Always check the packet if you have an allergy.").small()
        Flow {
            ForEach(TummyData.shared.triggers) { t in
                Chip(label: "\(t.icon) \(t.label)", on: food.tags.contains(t.id)) {
                    if food.tags.contains(t.id) { picked?.tags.removeAll { $0 == t.id } } else { picked?.tags.append(t.id) }
                }
            }
        }
        if !store.db.usuals.contains(where: { $0.name == food.name }) {
            Chip(label: "⭐ Keep as a usual", on: keep) { keep.toggle() }
        }
        WhenPicker(min: $min)
        SaveButtons(label: old == nil ? "Down the hatch" : "Save", save: {
            var entry = food
            entry.min = WhenPicker.stamp(min, on: day)
            if keep { store.addUsual(icon: food.icon, name: food.name, tags: food.tags) }
            store.save(entry, on: day)
            dismiss()
        }, delete: old == nil ? nil : remove)
    }
}

// MARK: - Tummy

struct TummySheet: View {
    let store: TummyStore
    let day: String
    let old: TummyEntry?
    @State private var level: Int?
    @State private var symptoms: [String]
    @State private var note: String
    @State private var min: Int?
    @Environment(\.dismiss) private var dismiss

    init(store: TummyStore, day: String, old: TummyEntry?) {
        self.store = store
        self.day = day
        self.old = old
        _level = State(initialValue: old?.level)
        _symptoms = State(initialValue: old?.symptoms ?? [])
        _note = State(initialValue: old?.note ?? "")
        _min = State(initialValue: old?.min)
    }

    private func remove() {
        if let old { store.delete(old.id, on: day) }
        dismiss()
    }

    var body: some View {
        let data = TummyData.shared
        SheetFrame(title: "How’s the tummy?") {
            if symptoms.contains(where: { data.symptom($0)?.urgent != nil }) { SafetyBox(kind: "allergy") }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible())], spacing: 14) {
                ForEach(data.moods, id: \.level) { m in
                    let on = level == m.level
                    Button { level = m.level } label: {
                        VStack(spacing: 2) {
                            Gus(level: m.level).frame(height: 84)
                            Text(m.name).font(Look.fun(16)).lineLimit(1).minimumScaleFactor(0.7)
                            Text(m.blurb).font(.system(.footnote, design: .rounded)).foregroundStyle(on ? Look.ink : Look.soft).multilineTextAlignment(.center)
                        }
                        .padding(8)
                        .frame(maxWidth: .infinity)
                        .background(RoundedRectangle(cornerRadius: 20).fill(on ? Color(hex: m.colour) : Color.white))
                        .overlay(RoundedRectangle(cornerRadius: 20).stroke(on ? Look.ink : Look.line, lineWidth: 3))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            Text("Anything else going on?").font(Look.fun(18))
            Flow {
                ForEach(data.symptoms) { s in
                    Chip(label: "\(s.icon) \(s.label)", on: symptoms.contains(s.id), warn: s.urgent != nil) {
                        if symptoms.contains(s.id) { symptoms.removeAll { $0 == s.id } } else {
                            symptoms.append(s.id)
                            if s.urgent != nil { level = 3 }
                        }
                    }
                }
            }
            NoteField(note: $note)
            WhenPicker(min: $min)
            SaveButtons(label: "Log it", ready: level != nil, save: {
                guard let level else { return }
                store.save(TummyEntry(id: old?.id ?? UUID().uuidString, min: WhenPicker.stamp(min, on: day), level: level, symptoms: symptoms, note: note.trimmingCharacters(in: .whitespacesAndNewlines)), on: day)
                dismiss()
            }, delete: old == nil ? nil : remove)
        }
    }
}

// MARK: - Poop

struct PoopSheet: View {
    let store: TummyStore
    let day: String
    let old: PoopEntry?
    @State private var type: Int?
    @State private var rush: Bool
    @State private var blood: Bool
    @State private var note: String
    @State private var min: Int?
    @Environment(\.dismiss) private var dismiss

    init(store: TummyStore, day: String, old: PoopEntry?) {
        self.store = store
        self.day = day
        self.old = old
        _type = State(initialValue: old?.type)
        _rush = State(initialValue: old?.rush ?? false)
        _blood = State(initialValue: old?.blood ?? false)
        _note = State(initialValue: old?.note ?? "")
        _min = State(initialValue: old?.min)
    }

    private func remove() {
        if let old { store.delete(old.id, on: day) }
        dismiss()
    }

    var body: some View {
        SheetFrame(title: "Describe the deposit") {
            if blood { SafetyBox(kind: "blood") }
            VStack(spacing: 8) {
                ForEach(TummyData.shared.poops, id: \.type) { p in
                    let on = type == p.type
                    Button { type = p.type } label: {
                        HStack(spacing: 12) {
                            PoopArt(type: p.type).frame(width: 74)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(p.name).font(Look.fun(17))
                                Text(p.blurb).font(.system(.footnote, design: .rounded)).foregroundStyle(on ? Look.ink : Look.soft)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(RoundedRectangle(cornerRadius: 18).fill(on ? Look.sun : Color.white))
                        .overlay(RoundedRectangle(cornerRadius: 18).stroke(on ? Look.ink : Look.line, lineWidth: 3))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            Flow {
                Chip(label: "🏃 Had to run", on: rush) { rush.toggle() }
                Chip(label: "🩸 Blood, or black and sticky", on: blood, warn: true) { blood.toggle() }
            }
            NoteField(note: $note)
            WhenPicker(min: $min)
            SaveButtons(label: "Flush it", ready: type != nil, save: {
                guard let type else { return }
                store.save(PoopEntry(id: old?.id ?? UUID().uuidString, min: WhenPicker.stamp(min, on: day), type: type, rush: rush, blood: blood, note: note.trimmingCharacters(in: .whitespacesAndNewlines)), on: day)
                dismiss()
            }, delete: old == nil ? nil : remove)
            Text("These are the seven types on the Bristol Stool Chart, top to bottom, with sillier names.").small()
        }
    }
}

// MARK: - Settings

struct SettingsSheet: View {
    let store: TummyStore
    let showDemo: @MainActor () -> Void
    @State private var restoring = false
    @State private var pasted = ""
    @State private var message = ""
    @State private var confirming = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let data = TummyData.shared
        SheetFrame(title: "Settings and help") {
            Text("The naughty list").font(Look.fun(18))
            Text("Foods you’re avoiding. You’ll get a warning if you log something that seems to contain one.").small()
            Flow {
                ForEach(data.triggers) { t in
                    Chip(label: "\(t.icon) \(t.label)", on: store.isAvoiding(t.id), warn: true) { store.toggleAvoid(t.id) }
                }
            }
            Text("The serious bit").font(Look.fun(18))
            ForEach(data.advice, id: \.self) { Text("• " + $0) }
            SafetyBox(kind: "allergy")

            Text("Your data").font(Look.fun(18))
            Text("Everything stays on this phone, and in your phone’s own backups. The app sends nothing anywhere. Deleting the app deletes your log.").foregroundStyle(Look.soft)
            if !store.isDemo {
                ShareLink(item: store.backup()) { Text("Share a backup") }.buttonStyle(Squash(fill: .white, wide: true)).padding(.bottom, 5)
                Button("Restore a backup") { restoring.toggle() }.buttonStyle(Squash(fill: .white, wide: true)).padding(.bottom, 5)
                if restoring {
                    Text("Paste a backup here. It replaces what’s in the app now. Backups from the web version work too.").small()
                    TextField("Backup text", text: $pasted, axis: .vertical).lineLimit(3...6).autocorrectionDisabled().inputBox()
                    Button("Restore it") {
                        if store.restore(pasted) { dismiss() } else { message = "That doesn’t look like a Tummy Grumbles backup." }
                    }
                    .buttonStyle(Squash(wide: true))
                    .padding(.bottom, 5)
                    if !message.isEmpty { Text(message).foregroundStyle(Look.red) }
                }
                Button("Show the demo", action: showDemo).buttonStyle(Squash(fill: .white, wide: true)).padding(.bottom, 5)
                Button("Delete all my data", role: .destructive) { confirming = true }
                    .foregroundStyle(Look.red)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .confirmationDialog("Delete every meal, tummy and poop you’ve logged? This can’t be undone.", isPresented: $confirming, titleVisibility: .visible) {
                        Button("Delete everything", role: .destructive) {
                            store.deleteEverything()
                            dismiss()
                        }
                    }
            }
        }
    }
}
