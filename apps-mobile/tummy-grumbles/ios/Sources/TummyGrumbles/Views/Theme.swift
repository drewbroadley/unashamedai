import SwiftUI

enum Look {
    static let ink = Color(hex: "#2A1A3A"), soft = Color(hex: "#6A5B78"), paper = Color(hex: "#FFFDF6"), line = Color(hex: "#E7DFEA")
    static let sky = Color(hex: "#8EDCC8"), sun = Color(hex: "#FFD23F"), gum = Color(hex: "#FF9DB0"), red = Color(hex: "#D93A2B")
    static let wash = Color(hex: "#EFE9F2"), plate = Color(hex: "#FFEFC2")

    /// The comic lettering that ships with iOS. Scales with the person's text size.
    static func fun(_ size: CGFloat) -> Font { .custom("ChalkboardSE-Bold", size: size, relativeTo: .body) }
}

extension Color {
    nonisolated init(hex: String) {
        var v: UInt64 = 0
        Scanner(string: String(hex.dropFirst())).scanHexInt64(&v)
        let alpha = hex.count == 9 ? Double(v & 0xFF) / 255 : 1
        if hex.count == 9 { v >>= 8 }
        self.init(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255, opacity: alpha)
    }
}

/// Draws the layers in `tummy_data.json`. Paths only ever use absolute M, L, C and Z.
struct ArtView: View {
    let layers: [ArtLayer]
    let box: CGRect
    var bodyColour = ""

    var body: some View {
        Canvas { context, size in
            let scale = Swift.min(size.width / box.width, size.height / box.height)
            context.translateBy(x: (size.width - box.width * scale) / 2, y: (size.height - box.height * scale) / 2)
            context.scaleBy(x: scale, y: scale)
            context.translateBy(x: -box.minX, y: -box.minY)
            for layer in layers {
                let path = Self.path(layer.shape)
                if let fill = layer.fill { context.fill(path, with: .color(colour(fill))) }
                if let stroke = layer.stroke {
                    context.stroke(path, with: .color(colour(stroke)), style: StrokeStyle(lineWidth: layer.width, lineCap: .round, lineJoin: .round))
                }
            }
        }
        .aspectRatio(box.width / box.height, contentMode: .fit)
        .accessibilityHidden(true)
    }

    private func colour(_ name: String) -> Color {
        switch name {
        case "$ink": return Look.ink
        case "$body": return Color(hex: bodyColour)
        case "$accent": return Look.sun
        case "$shine": return Color.white.opacity(0.6)
        default: return Color(hex: name)
        }
    }

    static func path(_ shape: ArtLayer.Shape) -> Path {
        switch shape {
        case .ellipse(let e):
            return Path(ellipseIn: CGRect(x: e[0] - e[2], y: e[1] - e[3], width: e[2] * 2, height: e[3] * 2))
        case .path(let d):
            var path = Path()
            var numbers: [Double] = []
            var command = ""
            func point(_ i: Int) -> CGPoint { CGPoint(x: numbers[i], y: numbers[i + 1]) }
            for token in d.split(separator: " ") {
                if let n = Double(token) {
                    numbers.append(n)
                } else {
                    command = String(token)
                    numbers = []
                    if command == "Z" { path.closeSubpath() }
                }
                switch (command, numbers.count) {
                case ("M", 2):
                    path.move(to: point(0))
                    numbers = []
                case ("L", 2):
                    path.addLine(to: point(0))
                    numbers = []
                case ("C", 6):
                    path.addCurve(to: point(4), control1: point(0), control2: point(2))
                    numbers = []
                default: break
                }
            }
            return path
        }
    }
}

struct Gus: View {
    let level: Int
    var body: some View {
        let mood = TummyData.shared.mood(level)
        ArtView(layers: mood.art, box: CGRect(x: 0, y: -28, width: 200, height: 222), bodyColour: mood.body)
    }
}

/// Gus on his feet. The worse he feels, the faster he shakes. Give it a new `id` per mood to restart the shake.
struct WobblyGus: View {
    let level: Int
    @State private var tilted = false
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        Gus(level: level)
            .rotationEffect(.degrees(still ? 0 : tilted ? 2 : -2), anchor: .bottom)
            .animation(still ? nil : .easeInOut(duration: [1.3, 1.3, 0.55, 0.14][level]).repeatForever(autoreverses: true), value: tilted)
            .onAppear { tilted = true }
    }
}

struct PoopArt: View {
    let type: Int
    var body: some View { ArtView(layers: TummyData.shared.poop(type).art, box: CGRect(x: 0, y: 0, width: 82, height: 54)) }
}

/// Chunky button that squashes when pressed.
struct Squash: ButtonStyle {
    var fill: Color = Look.sun
    var wide = false
    func makeBody(configuration: Configuration) -> some View {
        let down = configuration.isPressed
        configuration.label
            .font(Look.fun(18))
            .foregroundStyle(Look.ink)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: wide ? .infinity : nil, minHeight: 50)
            .background(RoundedRectangle(cornerRadius: 16).fill(fill))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(Look.ink, lineWidth: 3))
            .background(RoundedRectangle(cornerRadius: 16).fill(Look.ink).offset(y: down ? 0 : 5))
            .offset(y: down ? 4 : 0)
    }
}

struct Chip: View {
    let label: String
    var on = false
    var warn = false
    let action: @MainActor () -> Void
    var body: some View {
        Button(action: action) {
            Text(label)
                .font(.system(.subheadline, design: .rounded, weight: .semibold))
                .foregroundStyle(Look.ink)
                .padding(.horizontal, 13)
                .frame(minHeight: 44)
                .background(Capsule().fill(on ? (warn ? Color(hex: "#FFC9C2") : Look.sun) : Color.white))
                .overlay(Capsule().stroke(on ? Look.ink : Look.line, lineWidth: 2))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Lays chips out left to right, wrapping like text.
struct Flow: Layout {
    var spacing: CGFloat = 8

    private func arrange(_ width: CGFloat, _ subviews: Subviews) -> (points: [CGPoint], size: CGSize) {
        var points: [CGPoint] = []
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(ProposedViewSize(width: width, height: nil))
            if x > 0, x + size.width > width {
                x = 0
                y += row + spacing
                row = 0
            }
            points.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            row = max(row, size.height)
            widest = max(widest, x - spacing)
        }
        return (points, CGSize(width: widest, height: y + row))
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(proposal.width ?? 320, subviews).size
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, p) in zip(subviews, arrange(bounds.width, subviews).points) {
            view.place(at: CGPoint(x: bounds.minX + p.x, y: bounds.minY + p.y), proposal: ProposedViewSize(width: bounds.width, height: nil))
        }
    }
}

extension View {
    func card(_ stroke: Color = Look.line, width: CGFloat = 2) -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 20).fill(Color.white))
            .overlay(RoundedRectangle(cornerRadius: 20).stroke(stroke, lineWidth: width))
    }
    func small() -> some View { font(.system(.footnote, design: .rounded)).foregroundStyle(Look.soft) }
}

/// The one part of the app that never jokes.
struct SafetyBox: View {
    let kind: String
    var body: some View {
        if let alert = TummyData.shared.alerts[kind] {
            VStack(alignment: .leading, spacing: 8) {
                Text(alert.title).font(.system(.headline, design: .rounded)).foregroundStyle(Color(hex: "#A82316"))
                Text(alert.body).font(.system(.body, design: .rounded))
                HStack(spacing: 18) {
                    if let url = URL(string: "tel:111") { Link("Call 111", destination: url) }
                    if kind == "blood", let url = URL(string: "tel:0800611116") { Link("Call Healthline", destination: url) }
                }
                .font(.system(.headline, design: .rounded))
                .tint(Color(hex: "#A82316"))
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 18).fill(Color(hex: "#FFF0EE")))
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(Look.red, lineWidth: 3))
        }
    }
}

struct Bubble: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path(roundedRect: CGRect(x: r.minX, y: r.minY, width: r.width - 12, height: r.height), cornerRadius: 20)
        var tail = Path()
        tail.move(to: CGPoint(x: r.maxX - 13, y: r.maxY - 40))
        tail.addLine(to: CGPoint(x: r.maxX, y: r.maxY - 28))
        tail.addLine(to: CGPoint(x: r.maxX - 13, y: r.maxY - 18))
        tail.closeSubpath()
        p = p.union(tail)
        return p
    }
}
