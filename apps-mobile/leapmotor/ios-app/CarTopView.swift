// Top-down C10 status drawing: doors, windows, boot, plug, tyre pressures, cabin temperature
// and the fast cool/heat button. Geometry is authored in a 340 x 470 space and scaled to fit.

import SwiftUI

enum SVG {
    /// Minimal absolute-command SVG path parser (M, L, H, V, C, Q, Z).
    static func path(_ d: String) -> Path {
        var segments: [(Character, [CGFloat])] = []
        var command: Character? = nil
        var numbers: [CGFloat] = []
        var token = ""

        func flushNumber() {
            if !token.isEmpty, let value = Double(token) { numbers.append(CGFloat(value)) }
            token = ""
        }

        for ch in d {
            if ch.isLetter {
                flushNumber()
                if let current = command { segments.append((current, numbers)) }
                command = ch
                numbers = []
            } else if ch == "-" {
                flushNumber()
                token = "-"
            } else if ch.isNumber || ch == "." {
                token.append(ch)
            } else {
                flushNumber()
            }
        }
        flushNumber()
        if let current = command { segments.append((current, numbers)) }

        var path = Path()
        var cursor = CGPoint.zero
        for (cmd, n) in segments {
            switch cmd {
            case "M":
                var i = 0
                while i + 1 < n.count {
                    cursor = CGPoint(x: n[i], y: n[i + 1])
                    if i == 0 { path.move(to: cursor) } else { path.addLine(to: cursor) }
                    i += 2
                }
            case "L":
                var i = 0
                while i + 1 < n.count {
                    cursor = CGPoint(x: n[i], y: n[i + 1])
                    path.addLine(to: cursor)
                    i += 2
                }
            case "H":
                for x in n {
                    cursor = CGPoint(x: x, y: cursor.y)
                    path.addLine(to: cursor)
                }
            case "V":
                for y in n {
                    cursor = CGPoint(x: cursor.x, y: y)
                    path.addLine(to: cursor)
                }
            case "C":
                var i = 0
                while i + 5 < n.count {
                    cursor = CGPoint(x: n[i + 4], y: n[i + 5])
                    path.addCurve(
                        to: cursor,
                        control1: CGPoint(x: n[i], y: n[i + 1]),
                        control2: CGPoint(x: n[i + 2], y: n[i + 3])
                    )
                    i += 6
                }
            case "Q":
                var i = 0
                while i + 3 < n.count {
                    cursor = CGPoint(x: n[i + 2], y: n[i + 3])
                    path.addQuadCurve(to: cursor, control: CGPoint(x: n[i], y: n[i + 1]))
                    i += 4
                }
            case "Z":
                path.closeSubpath()
            default:
                break
            }
        }
        return path
    }
}

enum PlugKind {
    case none, trickle, ac, dc

    var title: String {
        switch self {
        case .none: return ""
        case .trickle: return "3-pin · trickle"
        case .ac: return "Type 2 · AC"
        case .dc: return "CCS2 · DC fast"
        }
    }
}

struct CarState {
    var doorFL = false
    var doorFR = false
    var doorRL = false
    var doorRR = false
    var windowFL = false
    var windowFR = false
    var windowRL = false
    var windowRR = false
    var bootOpen = false
    var plug: PlugKind = .none
    var powerKw: Double = 0
    var psiFL: Double? = nil
    var psiFR: Double? = nil
    var psiRL: Double? = nil
    var psiRR: Double? = nil
    var cabinTempC: Double? = nil
    var climateRunning = false
}

struct CarTopView: View {
    let state: CarState
    let accent: Color
    var onQuickClimate: (C10QuickClimateMode) -> Void = { _ in }

    let ink = Palette.ink
    let bodyColor = Color(red: 0.812, green: 0.812, blue: 0.796)
    let glass = Color(red: 0.137, green: 0.137, blue: 0.137)
    let bodyOutline = "M170 48C200 48 226 52 238 66C244 74 246 88 246 104L247 368C247 392 242 408 232 414C216 421 194 422 170 422C146 422 124 421 108 414C98 408 93 392 93 368L94 104C94 88 96 74 102 66C114 52 140 48 170 48Z"
    let roofOutline = "M120 198C140 192 200 192 220 198L221 346C200 352 140 352 119 346Z"

    var body: some View {
        GeometryReader { proxy in
            let scale = min(proxy.size.width / 340, proxy.size.height / 470)
            canvas
                .frame(width: 340, height: 470, alignment: .topLeading)
                .scaleEffect(scale, anchor: .topLeading)
                .frame(width: 340 * scale, height: 470 * scale, alignment: .topLeading)
        }
        .aspectRatio(340.0 / 470.0, contentMode: .fit)
    }

    private var canvas: some View {
        ZStack(alignment: .topLeading) {
            bodyLayer
            glassLayer
            openLayer
            plugLayer
            labels
        }
        .frame(width: 340, height: 470, alignment: .topLeading)
    }

    private func wheel(_ x: CGFloat, _ y: CGFloat) -> Path {
        Path(roundedRect: CGRect(x: x, y: y, width: 14, height: 50), cornerRadius: 5)
    }

    private var bodyLayer: some View {
        ZStack(alignment: .topLeading) {
            Ellipse().fill(Color.black.opacity(0.13)).frame(width: 176, height: 388).blur(radius: 9).offset(x: 82, y: 46)
            wheel(86, 100).fill(ink)
            wheel(240, 100).fill(ink)
            wheel(86, 318).fill(ink)
            wheel(240, 318).fill(ink)
            SVG.path("M104 172L88 165C83 164 81 169 84 174L91 181L104 180Z").fill(bodyColor)
            SVG.path("M104 172L88 165C83 164 81 169 84 174L91 181L104 180Z").stroke(ink, lineWidth: 1.5)
            SVG.path("M236 172L252 165C257 164 259 169 256 174L249 181L236 180Z").fill(bodyColor)
            SVG.path("M236 172L252 165C257 164 259 169 256 174L249 181L236 180Z").stroke(ink, lineWidth: 1.5)
            SVG.path(bodyOutline).fill(bodyColor)
            SVG.path("M170 58C198 58 220 61 230 73C235 80 237 92 237 106L238 366C238 386 234 400 226 405C212 411 192 412 170 412C148 412 128 411 114 405C106 400 102 386 102 366L103 106C103 92 105 80 110 73C120 61 142 58 170 58Z").fill(Color.white.opacity(0.5))
            SVG.path(bodyOutline).stroke(ink, lineWidth: 1.75)
            SVG.path("M116 152C113 122 117 88 127 68M224 152C227 122 223 88 213 68").stroke(ink.opacity(0.35), lineWidth: 1)
            SVG.path("M112 77C140 69 200 69 228 77M106 399C140 407 200 407 234 399").stroke(ink.opacity(0.4), lineWidth: 1)
            SVG.path("M94 176H104M94 262H104M94 352H103M246 176H236M246 262H236M246 352H237").stroke(ink.opacity(0.5), lineWidth: 1)
            SVG.path("M98 240V252M98 326V338M242 240V252M242 326V338").stroke(ink.opacity(0.6), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
            SVG.path("M111 64C140 55 200 55 229 64M109 409C140 418 200 418 231 409").stroke(ink, style: StrokeStyle(lineWidth: 5.5, lineCap: .round))
            SVG.path("M111 64C140 55 200 55 229 64").stroke(Color.white, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
        }
    }

    private func window(_ d: String, down: Bool) -> some View {
        ZStack(alignment: .topLeading) {
            if down {
                SVG.path(d).fill(bodyColor)
                SVG.path(d).stroke(ink, style: StrokeStyle(lineWidth: 1.75, lineJoin: .round, dash: [3, 2.5]))
            }
        }
    }

    private var glassLayer: some View {
        ZStack(alignment: .topLeading) {
            SVG.path("M108 160C130 147 210 147 232 160L236 176L237 362L232 386C210 395 130 395 108 386L103 362L104 176Z").fill(glass)
            window("M105.5 178L118 201V257H105.5Z", down: state.windowFL)
            window("M105.5 265H118V343L105.5 360Z", down: state.windowRL)
            window("M234.5 178L222 201V257H234.5Z", down: state.windowFR)
            window("M234.5 265H222V343L234.5 360Z", down: state.windowRR)
            SVG.path(roofOutline).fill(bodyColor)
            SVG.path(roofOutline).fill(Color.white.opacity(0.5))
            SVG.path(roofOutline).stroke(ink, lineWidth: 1.25)
            SVG.path("M120 198L108 161M220 198L232 161M119 346L104 365M221 346L236 365").stroke(ink, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
            SVG.path("M104 261H120M236 261H220").stroke(ink, style: StrokeStyle(lineWidth: 4, lineCap: .round))
            SVG.path("M123.5 206V340M216.5 206V340").stroke(ink.opacity(0.55), lineWidth: 1.5)
            Path(roundedRect: CGRect(x: 130, y: 206, width: 80, height: 132), cornerRadius: 10).fill(glass)
        }
    }

    private func door(x: CGFloat, y: CGFloat, hingeX: CGFloat, degrees: CGFloat) -> some View {
        let transform = CGAffineTransform(translationX: hingeX, y: y)
            .rotated(by: degrees * .pi / 180)
            .translatedBy(x: -hingeX, y: -y)
        let leaf = Path(roundedRect: CGRect(x: x, y: y, width: 10, height: 85), cornerRadius: 4).applying(transform)
        return ZStack(alignment: .topLeading) {
            leaf.fill(bodyColor)
            leaf.stroke(ink, lineWidth: 2.25)
        }
    }

    private var openLayer: some View {
        ZStack(alignment: .topLeading) {
            if state.doorFL { door(x: 90, y: 176, hingeX: 94, degrees: 55) }
            if state.doorRL { door(x: 90, y: 263, hingeX: 94, degrees: 55) }
            if state.doorFR { door(x: 240, y: 176, hingeX: 246, degrees: -55) }
            if state.doorRR { door(x: 240, y: 263, hingeX: 246, degrees: -55) }
            if state.bootOpen {
                SVG.path("M112 426C140 434 200 434 228 426L226 441C200 447 140 447 114 441Z").fill(bodyColor)
                SVG.path("M112 426C140 434 200 434 228 426L226 441C200 447 140 447 114 441Z").stroke(ink, lineWidth: 2.25)
                SVG.path("M124 433C150 438 190 438 216 433").stroke(glass, style: StrokeStyle(lineWidth: 3, lineCap: .round))
            }
        }
    }

    private var plugLayer: some View {
        ZStack(alignment: .topLeading) {
            if state.plug != .none {
                SVG.path("M248 390C270 394 282 408 280 432").stroke(accent, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                Circle().fill(accent).frame(width: 11, height: 11).overlay(Circle().stroke(bodyColor, lineWidth: 2)).offset(x: 240.5, y: 383.5)
                VStack(alignment: .leading, spacing: 0) {
                    Text(state.plug.title).font(.system(size: 13, weight: .bold))
                    Text(String(format: "%.1f kW", state.powerKw)).font(.system(size: 12, weight: .semibold))
                }
                .foregroundStyle(Color.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(accent, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                .fixedSize()
                .offset(x: 228, y: 430)
            }
        }
    }

    private func psiLabel(_ value: Double?, x: CGFloat, y: CGFloat, alignment: Alignment) -> some View {
        let low = (value ?? 99) < 32
        return HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(value.map { String(Int($0.rounded())) } ?? "–").font(.system(size: 19, weight: .bold))
            Text("psi").font(.system(size: 12, weight: .semibold))
        }
        .foregroundStyle(low ? Color.white : ink)
        .padding(.horizontal, low ? 7 : 0)
        .padding(.vertical, 1)
        .background(low ? ink : Color.clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .fixedSize()
        .frame(width: 72, alignment: alignment)
        .offset(x: x, y: y)
    }

    private var climateMode: C10QuickClimateMode? {
        C10QuickClimateMode.suggested(cabinTempC: state.cabinTempC, targetTempC: 21)
    }

    private var labels: some View {
        ZStack(alignment: .topLeading) {
            psiLabel(state.psiFL, x: 8, y: 112, alignment: .trailing)
            psiLabel(state.psiFR, x: 260, y: 112, alignment: .leading)
            psiLabel(state.psiRL, x: 8, y: 346, alignment: .trailing)
            psiLabel(state.psiRR, x: 260, y: 346, alignment: .leading)

            Text(state.cabinTempC.map { "\(Int($0.rounded()))°" } ?? "–°")
                .font(.system(size: 25, weight: .bold))
                .foregroundStyle(Color.white)
                .frame(width: 80)
                .offset(x: 130, y: 214)
                .accessibilityLabel("Cabin temperature")

            climateButton
                .offset(x: 137, y: 256)
        }
    }

    @ViewBuilder
    private var climateButton: some View {
        let mode = climateMode
        let running = state.climateRunning
        Button {
            onQuickClimate(mode ?? .auto)
        } label: {
            VStack(spacing: 1) {
                Image(systemName: mode == .cool ? "snowflake" : (mode == .heat ? "flame.fill" : "checkmark"))
                    .font(.system(size: 20, weight: .semibold))
                Text("21°").font(.system(size: 15, weight: .bold))
            }
            .foregroundStyle(running ? Color.white : (mode == nil ? Color.white : ink))
            .frame(width: 66, height: 66)
            .background(running ? accent : (mode == nil ? Color.clear : Color.white), in: Circle())
            .overlay(Circle().stroke(running ? accent : Color.white, lineWidth: 2))
        }
        .buttonStyle(.plain)
        .disabled(mode == nil && !running)
        .accessibilityLabel(running ? "Stop fast climate" : (mode == .cool ? "Fast cool cabin to 21 degrees" : (mode == .heat ? "Fast heat cabin to 21 degrees" : "Cabin is at 21 degrees")))
    }
}
