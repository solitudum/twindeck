import SwiftUI

enum Ink {
    static func gray(_ byte: Int) -> Color {
        Color(.sRGB, white: Double(byte) / 255, opacity: 1)
    }

    static let background = gray(5)
    static let panel = gray(12)
    static let inset = gray(7)
    static let border = gray(39)
    static let edge = gray(62)
    static let paper = gray(230)
    static let silver = gray(207)
    static let quiet = gray(175)
    static let faint = gray(137)

    static func color(_ deck: Deck) -> Color { deck == .a ? gray(205) : gray(161) }

    static func mono(_ size: CGFloat, _ weight: Font.Weight = .medium) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }
}

struct Legend: View {
    let text: String
    var color = Ink.faint

    init(_ text: String, color: Color = Ink.faint) {
        self.text = text
        self.color = color
    }

    var body: some View {
        Text(text.uppercased())
            .font(Ink.mono(9, .semibold)).tracking(1.25)
            .foregroundStyle(color)
            .lineLimit(1)
    }
}

struct StudioButton: ButtonStyle {
    var active = false
    var prominent = false
    var compact = false

    func makeBody(configuration: Configuration) -> some View {
        Face(configuration: configuration, style: self)
    }

    private struct Face: View {
        let configuration: ButtonStyle.Configuration
        let style: StudioButton
        @Environment(\.isEnabled) var enabled
        @State private var hover = false

        var body: some View {
            configuration.label
                .font(.system(size: style.compact ? 11 : 12, weight: .semibold))
                .lineLimit(1)
                .foregroundStyle(style.prominent ? Ink.inset : style.active ? Ink.paper : Ink.quiet)
                .padding(.horizontal, style.compact ? 9 : 13)
                .frame(height: style.compact ? 26 : 32)
                .background(fill, in: RoundedRectangle(cornerRadius: 5))
                .overlay {
                    RoundedRectangle(cornerRadius: 5)
                        .strokeBorder(style.prominent ? Ink.paper.opacity(0.4) : style.active ? Ink.edge : Ink.border)
                        .allowsHitTesting(false)
                }
                .opacity(enabled ? (configuration.isPressed ? 0.72 : 1) : 0.4)
                .contentShape(Rectangle())
                .onHover { hover = $0 }
        }

        private var fill: Color {
            if style.prominent { return hover ? Ink.paper : Ink.silver }
            if hover { return Ink.gray(41) }
            return style.active ? Ink.gray(35) : Ink.gray(19)
        }
    }
}

struct Wordmark: View {
    var body: some View {
        HStack(spacing: 9) {
            Canvas { ctx, _ in
                // Two folded tape loops, cut from the same strip.
                for dx in [0.0, 12.0] {
                    var ribbon = Path()
                    ribbon.move(to: CGPoint(x: dx + 6, y: 3))
                    ribbon.addLine(to: CGPoint(x: dx + 17, y: 3))
                    ribbon.addLine(to: CGPoint(x: dx + 9, y: 24))
                    ribbon.addLine(to: CGPoint(x: dx, y: 24))
                    ribbon.closeSubpath()
                    ctx.fill(ribbon, with: .color(Ink.paper))
                }
            }
            .frame(width: 29, height: 27)
            Text("twindeck").font(.system(size: 26, weight: .bold)).tracking(-1.55)
        }
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Twindeck")
    }
}

struct DeckLetter: View {
    let deck: Deck

    var body: some View {
        Text(deck.rawValue)
            .font(Ink.mono(12, .bold)).foregroundStyle(deck == .a ? Ink.inset : Ink.silver)
            .frame(width: 24, height: 23)
            .background(deck == .a ? Ink.silver : Ink.gray(31), in: RoundedRectangle(cornerRadius: 3))
            .overlay { RoundedRectangle(cornerRadius: 3).strokeBorder(Ink.silver.opacity(deck == .a ? 0 : 0.5)) }
    }
}

struct WaveTrace: View {
    let values: [Float]
    let tint: Color
    var range: Range<Double> = 0..<1

    var body: some View {
        Canvas { ctx, size in
            let mid = size.height / 2
            var axis = Path()
            axis.move(to: CGPoint(x: 0, y: mid))
            axis.addLine(to: CGPoint(x: size.width, y: mid))
            ctx.stroke(axis, with: .color(tint.opacity(0.22)), lineWidth: 0.6)
            guard !values.isEmpty, size.width > 1 else { return }
            let available = Int(ceil((range.upperBound - range.lowerBound) * Double(values.count)))
            let count = max(1, min(Int(size.width / 2.5), available))
            let stride = size.width / CGFloat(count)
            func amplitude(_ i: Int) -> CGFloat {
                let t = range.lowerBound + (range.upperBound - range.lowerBound) * Double(i) / Double(count)
                let index = min(values.count - 1, max(0, Int(t * Double(values.count))))
                return max(0.6, pow(min(1, max(0, CGFloat(values[index]))), 0.66) * mid)
            }
            if stride > 4 {
                let peaks = (0..<count).map(amplitude)
                var envelope = Path()
                envelope.move(to: CGPoint(x: 0, y: mid - peaks[0]))
                for i in peaks.indices {
                    envelope.addLine(to: CGPoint(x: (CGFloat(i) + 0.5) * stride, y: mid - peaks[i]))
                }
                envelope.addLine(to: CGPoint(x: size.width, y: mid - peaks[count - 1]))
                envelope.addLine(to: CGPoint(x: size.width, y: mid + peaks[count - 1]))
                for i in peaks.indices.reversed() {
                    envelope.addLine(to: CGPoint(x: (CGFloat(i) + 0.5) * stride, y: mid + peaks[i]))
                }
                envelope.addLine(to: CGPoint(x: 0, y: mid + peaks[0]))
                envelope.closeSubpath()
                ctx.fill(envelope, with: .color(tint))
                return
            }
            var bars = Path()
            for i in 0..<count {
                let half = amplitude(i)
                let x = (CGFloat(i) + 0.5) * stride
                bars.move(to: CGPoint(x: x, y: mid - half))
                bars.addLine(to: CGPoint(x: x, y: mid + half))
            }
            ctx.stroke(bars, with: .color(tint), lineWidth: 1.45)
        }
        .accessibilityHidden(true)
    }
}
