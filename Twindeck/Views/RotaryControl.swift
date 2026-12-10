import AppKit
import SwiftUI

enum RotaryParameter: String {
    case level = "Level", speed = "Speed", pitch = "Pitch"

    var bounds: ClosedRange<Double> {
        switch self {
        case .level: 0...1
        case .speed: 0.5...2
        case .pitch: -12...12
        }
    }

    var step: Double {
        switch self {
        case .level: 0.01
        case .speed: 0.005
        case .pitch: 1
        }
    }

    var rest: Double {
        switch self {
        case .level: 0.8
        case .speed: 1
        case .pitch: 0
        }
    }

    func label(_ value: Double) -> String {
        switch self {
        case .level: "\(Int((value * 100).rounded()))%"
        case .speed: String(format: "%.3f×", value)
        case .pitch: value > 0 ? "+\(Int(value)) st" : "\(Int(value)) st"
        }
    }

    func position(_ value: Double) -> Double {
        if self == .speed { return (log2(value) + 1) / 2 }
        return (value - bounds.lowerBound) / (bounds.upperBound - bounds.lowerBound)
    }

    func quantize(_ value: Double) -> Double {
        min(bounds.upperBound, max(bounds.lowerBound, (value / step).rounded() * step))
    }

    func value(at position: Double) -> Double {
        let fraction = min(1, max(0, position))
        return quantize(self == .speed ? pow(2, fraction * 2 - 1) :
                        bounds.lowerBound + fraction * (bounds.upperBound - bounds.lowerBound))
    }
}

struct RotaryControl: View {
    let parameter: RotaryParameter
    let value: Double
    let deck: Deck
    let compact: Bool
    var sourceBPM: Double? = nil
    var sourceKey: MusicalKey? = nil
    let audition: (Double) -> Void
    let commit: (Double) -> Void

    @State private var origin: Double?
    @State private var draft: Double?
    @FocusState private var focused: Bool

    @State private var entryOpen = false
    @State private var entry = ""

    private var title: String {
        if parameter == .speed, sourceBPM != nil { return "Tempo" }
        return parameter == .level ? "Volume" : parameter.rawValue
    }

    private var factor: Double {
        if parameter == .level { return 100 }
        return parameter == .speed ? sourceBPM ?? 1 : 1
    }

    private var units: String {
        if parameter == .level { return "%" }
        if parameter == .pitch { return "st" }
        return sourceBPM == nil ? "×" : "BPM"
    }

    private func readout(_ v: Double) -> String {
        if parameter == .speed, sourceBPM != nil { return String(format: "%.1f BPM", v * factor) }
        if parameter == .pitch, let key = resultingKey(v) {
            return "\(Int(v.rounded()) > 0 ? "+" : "")\(Int(v.rounded())) st · \(key.shortLabel)"
        }
        return parameter.label(v)
    }

    private func resultingKey(_ pitch: Double) -> MusicalKey? {
        sourceKey.map { MusicalKey(tonic: ($0.tonic + Int(pitch.rounded()) + 12) % 12, minor: $0.minor) }
    }

    var body: some View {
        VStack(spacing: 2) {
            Legend(title)
            Rotor(parameter: parameter, position: parameter.position(draft ?? value))
                .frame(width: 81, height: 75)
                .scaleEffect(compact ? 0.72 : 1)
                .frame(width: compact ? 59 : 81, height: compact ? 52 : 75)
                .contentShape(Rectangle()).focusable().focused($focused).focusEffectDisabled()
                .overlay {
                    RoundedRectangle(cornerRadius: 5).strokeBorder(focused ? Ink.edge : .clear)
                        .allowsHitTesting(false)
                }
                .gesture(DragGesture(minimumDistance: 2).onChanged { drag in
                    if origin == nil { origin = parameter.position(value) }
                    let travel = -drag.translation.height + drag.translation.width * 0.35
                    let sensitivity = NSEvent.modifierFlags.contains(.option) ? 800.0 : 145.0
                    let next = parameter.value(at: (origin ?? 0) + travel / sensitivity)
                    if draft != next { draft = next; audition(next) }
                }.onEnded { _ in
                    if let draft { commit(draft) }
                    origin = nil
                    draft = nil
                })
                .onTapGesture(count: 2) { commit(parameter.rest) }
                .onKeyPress(keys: [.upArrow, .rightArrow, .downArrow, .leftArrow]) { press in
                    adjust(press.key == .upArrow || press.key == .rightArrow ? 1 : -1)
                    return .handled
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Deck \(deck.rawValue) \(title)")
                .accessibilityValue(readout(draft ?? value))
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment: adjust(1)
                    case .decrement: adjust(-1)
                    @unknown default: break
                    }
                }
                .accessibilityAction(named: "Reset") { commit(parameter.rest) }
                .help("Drag to hear the change. Option-drag for fine adjustment. Double-click to reset.")
            HStack(spacing: 2) {
                stepButton(-1)
                Button {
                    entry = String(format: "%.4g", value * factor)
                    entryOpen = true
                } label: {
                    Text(readout(draft ?? value)).font(Ink.mono(11, .semibold))
                        .monospacedDigit().padding(.horizontal, 2).frame(height: 21)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Set Deck \(deck.rawValue) \(title) precisely")
                .help("Click to enter an exact value")
                .popover(isPresented: $entryOpen) { editor }
                stepButton(1)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var editor: some View {
        let range = parameter.bounds
        let number = Double(entry.replacingOccurrences(of: ",", with: ".")).map { $0 / factor }
        let valid = number.map(range.contains) ?? false
        return VStack(alignment: .leading, spacing: 12) {
            Text("Deck \(deck.rawValue) · \(title)").font(.headline)
            HStack(spacing: 8) {
                TextField(title, text: $entry).textFieldStyle(.roundedBorder).font(Ink.mono(14))
                    .onSubmit { if valid, let number { commit(number); entryOpen = false } }
                Text(units).font(Ink.mono(11)).foregroundStyle(Ink.quiet)
            }
            if parameter == .pitch, let sourceKey {
                Menu {
                    ForEach(0..<12, id: \.self) { tonic in
                        let target = MusicalKey(tonic: tonic, minor: sourceKey.minor)
                        Button(target.label) { entry = String(sourceKey.shift(to: target)) }
                    }
                } label: {
                    Text("Key · " + (number.flatMap { range.contains($0) ? resultingKey($0)?.label : nil } ?? "Choose"))
                }
            }
            Text(String(format: "%g – %g %@", range.lowerBound * factor, range.upperBound * factor, units))
                .font(Ink.mono(10)).foregroundStyle(Ink.faint)
            HStack {
                Button("Reset") { commit(parameter.rest); entryOpen = false }.buttonStyle(StudioButton(compact: true))
                Spacer()
                Button("Apply") { if let number { commit(number); entryOpen = false } }
                    .buttonStyle(StudioButton(prominent: true, compact: true)).disabled(!valid)
            }
        }
        .padding(15).frame(width: 210).background(Ink.panel).foregroundStyle(Ink.paper)
    }

    private func stepButton(_ direction: Double) -> some View {
        Button { adjust(direction) } label: {
            Image(systemName: direction < 0 ? "minus" : "plus").font(.system(size: 9, weight: .semibold))
                .foregroundStyle(Ink.quiet).frame(width: 20, height: 21)
                .background(Ink.gray(25), in: RoundedRectangle(cornerRadius: 3))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(direction < 0 ? "Decrease" : "Increase") Deck \(deck.rawValue) \(title)")
        .disabled(direction < 0 ? value <= parameter.bounds.lowerBound : value >= parameter.bounds.upperBound)
    }

    private func adjust(_ direction: Double) {
        let increment = parameter == .speed && sourceBPM != nil ? 1 / factor : parameter.step
        commit(min(parameter.bounds.upperBound, max(parameter.bounds.lowerBound, value + direction * increment)))
    }
}

private struct Rotor: View {
    let parameter: RotaryParameter
    let position: Double

    var body: some View {
        Canvas { ctx, size in
            let center = CGPoint(x: size.width / 2, y: size.height / 2 + 1)
            let rotation = (.pi / 180) * (135 + 270 * position)
            func point(_ angle: Double, _ radius: CGFloat) -> CGPoint {
                CGPoint(x: center.x + cos(angle) * radius, y: center.y + sin(angle) * radius)
            }
            func circle(_ radius: CGFloat) -> Path {
                Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius,
                                       width: radius * 2, height: radius * 2))
            }
            func line(_ angle: Double, _ inner: Double, _ outer: Double) -> Path {
                var path = Path()
                path.move(to: point(angle, inner))
                path.addLine(to: point(angle, outer))
                return path
            }
            let scaleTicks = parameter == .pitch ? 24 : 30
            for index in 0...scaleTicks {
                let t = Double(index) / Double(scaleTicks)
                let angle = (.pi / 180) * (135 + 270 * t)
                let major = index % (parameter == .pitch ? 6 : 5) == 0
                ctx.stroke(line(angle, major ? 32.7 : 34.6, 36.7),
                           with: .color(t <= position + 0.0001 ? Ink.quiet : Ink.edge),
                           lineWidth: major ? 1.3 : 0.85)
            }

            ctx.fill(circle(31), with: .color(.black))
            let bevel = Gradient(colors: [Ink.gray(118), Ink.gray(43), Ink.gray(78), Ink.gray(29), Ink.gray(118)])
            let gripCount = parameter == .level ? 12 : parameter == .pitch ? 12 : 72
            var grip = Path()
            for i in 0..<(gripCount * 4) {
                let relative = 2 * Double.pi * Double(i) / Double(gripCount * 4)
                let relief = parameter == .level ? 2.5 : parameter == .pitch ? 1.0 : 0.8
                let radius = 28.6 - (1 - cos(relative * Double(gripCount))) * relief / 2
                let p = point(rotation + relative, radius)
                if i == 0 { grip.move(to: p) } else { grip.addLine(to: p) }
            }
            grip.closeSubpath()
            ctx.fill(grip, with: .conicGradient(bevel, center: center, angle: .degrees(-140)))
            ctx.stroke(grip, with: .color(Ink.gray(104)), lineWidth: 0.55)

            let faceRadius = parameter == .speed ? 22.4 : parameter == .pitch ? 23.4 : 24.6
            if parameter == .speed {
                for i in 0..<72 {
                    let angle = rotation + Double(i) * .pi / 36
                    ctx.stroke(line(angle, faceRadius + 1, 27.6), with: .color(.black.opacity(0.72)), lineWidth: 0.72)
                }
            }
            let face = circle(faceRadius)
            let finish = parameter == .speed ? [Ink.gray(107), Ink.gray(57), Ink.gray(82), Ink.gray(39), Ink.gray(107)]
                : [Ink.gray(62), Ink.gray(43), Ink.gray(54), Ink.gray(32), Ink.gray(62)]
            ctx.fill(face, with: .conicGradient(Gradient(colors: finish), center: center, angle: .degrees(-128)))
            ctx.stroke(face, with: .color(Ink.gray(110)), lineWidth: 0.6)
            if parameter == .speed {
                for radius in stride(from: 3.0, through: 21, by: 1.6) {
                    ctx.stroke(circle(radius), with: .color(Ink.gray(191).opacity(0.15)), lineWidth: 0.45)
                }
            }
            if parameter == .pitch {
                // A raised selector fin gives each semitone detent a visible direction.
                func local(_ along: Double, _ across: Double) -> CGPoint {
                    CGPoint(x: center.x + cos(rotation) * along - sin(rotation) * across,
                            y: center.y + sin(rotation) * along + cos(rotation) * across)
                }
                var fin = Path()
                fin.move(to: local(24, 0))
                fin.addQuadCurve(to: local(18, 5), control: local(23, 4))
                fin.addLine(to: local(-10, 8))
                fin.addQuadCurve(to: local(-10, -8), control: local(-25, 0))
                fin.addLine(to: local(18, -5))
                fin.addQuadCurve(to: local(24, 0), control: local(23, -4))
                fin.closeSubpath()
                var shadow = ctx
                shadow.translateBy(x: 0.8, y: 1.6)
                shadow.fill(fin, with: .color(.black.opacity(0.85)))
                ctx.fill(fin, with: .linearGradient(Gradient(colors: [Ink.gray(97), Ink.gray(58), Ink.gray(36)]),
                                                    startPoint: local(0, -7), endPoint: local(0, 8)))
                ctx.stroke(fin, with: .color(Ink.gray(115)), lineWidth: 0.65)
            }
            let pointer = line(rotation, parameter == .pitch ? -7 : 13, faceRadius - 1.5)
            ctx.stroke(pointer, with: .color(Ink.inset), style: StrokeStyle(lineWidth: 4, lineCap: .round))
            ctx.stroke(pointer, with: .color(Ink.paper), style: StrokeStyle(lineWidth: 2.1, lineCap: .round))
        }
        .accessibilityHidden(true)
    }
}
