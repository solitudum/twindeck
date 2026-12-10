import AppKit
import SwiftUI

struct ArrangementView: View {
    @ObservedObject var studio: StudioModel
    @State private var zoom = 1.0
    @State private var follow = false
    @State private var scrollOffset = 0.0
    @State private var locateRequest: LocateRequest?
    @State private var sectionsDeck: Deck?
    @State private var draft: EditDraft?
    @GestureState private var scrubTime: Double?

    private enum EditMode {
        case move
        case trim(Clip.Edge)
    }

    private struct EditDraft {
        let deck: Deck
        let clipID: UUID
        let clips: [UUID: Clip]
    }

    private struct LocateRequest: Equatable {
        let time: Double
        private let id = UUID()
    }

    private let headerWidth = 134.0
    private let rulerHeight = 30.0
    private let overviewHeight = 27.0

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            hairline
            GeometryReader { geometry in
                let metrics = TimelineMetrics(viewport: max(1, geometry.size.width - headerWidth),
                                              duration: studio.duration, zoom: zoom)
                let laneHeight = max(40, (geometry.size.height - rulerHeight - overviewHeight - 3) / 2)
                ScrollViewReader { reader in
                    VStack(spacing: 0) {
                        HStack(spacing: 0) {
                            laneHeaders(laneHeight)
                                .frame(width: headerWidth)
                            ScrollView(.horizontal) {
                                timeline(metrics, laneHeight: laneHeight)
                                    .background {
                                        GeometryReader { scroll in
                                            Color.clear.preference(key: TimelineScrollOffset.self,
                                                value: -scroll.frame(in: .named("TimelineViewport")).minX)
                                        }
                                    }
                            }
                            .scrollIndicators(.hidden)
                            .coordinateSpace(name: "TimelineViewport")
                        }
                        hairline
                        HStack(spacing: 0) {
                            Legend("Overview")
                                .padding(.leading, 13)
                                .frame(width: headerWidth, alignment: .leading)
                            overview(metrics, reader: reader)
                        }
                        .frame(height: overviewHeight)
                        .background(Ink.panel)
                    }
                    .onPreferenceChange(TimelineScrollOffset.self) { scrollOffset = max(0, $0) }
                    .onChange(of: zoom) { _, _ in center(studio.playhead, in: metrics, reader: reader) }
                    .onChange(of: locateRequest) { _, request in
                        if let request { center(request.time, in: metrics, reader: reader) }
                    }
                    .onChange(of: follow) { _, enabled in
                        if enabled { center(studio.playhead, in: metrics, reader: reader) }
                    }
                    .onChange(of: studio.playhead) { _, time in
                        guard zoom > 1, draft == nil, scrubTime == nil else { return }
                        let x = time * metrics.scale - scrollOffset
                        let offscreen = x < 0 || x > metrics.viewport
                        if studio.playing ? follow && (offscreen || x > metrics.viewport * 0.92) : offscreen {
                            center(time, in: metrics, reader: reader)
                        }
                    }
                }
            }
            .frame(minHeight: 140)
            hairline
            clipInspector
        }
        .onChange(of: studio.duration) { _, duration in
            if duration == 0 {
                zoom = 1
                draft = nil
            }
        }
        .sheet(item: $sectionsDeck) { deck in SectionBrowser(studio: studio, deck: deck) }
        .background(Ink.panel)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(Ink.border).allowsHitTesting(false) }
    }

    private var toolbar: some View {
        HStack(spacing: 5) {
            Text("Arrangement").font(.system(size: 19, weight: .medium)).tracking(-0.6)
                .accessibilityAddTraits(.isHeader)
                .padding(.trailing, 8)
            Spacer(minLength: 0)

            tool("Undo", icon: "arrow.uturn.backward", action: studio.undo).disabled(!studio.canUndo)
            tool("Redo", icon: "arrow.uturn.forward", action: studio.redo).disabled(!studio.canRedo)
            separator
            Button { studio.split() } label: { Label("Split", systemImage: "scissors") }
                .buttonStyle(StudioButton(compact: true))
                .keyboardShortcut("b", modifiers: .command)
                .disabled(!studio.canSplit)
                .help("Split the selected clip at the playhead (⌘B)")
            tool("Duplicate selected clip (⌘D)", icon: "plus.square.on.square", action: duplicateClip)
                .keyboardShortcut("d", modifiers: .command)
                .disabled(studio.selectedClip == nil)
            Button("Replace…") { sectionsDeck = studio.selection?.deck }
                .buttonStyle(StudioButton(compact: true))
                .disabled(studio.selectedClip == nil)
                .help("Replace the selected clip with a source section")
            tool("Delete selected clip (Delete)", icon: "trash", action: studio.delete)
                .keyboardShortcut(.delete, modifiers: [])
                .disabled(studio.selectedClip == nil)
            Button { studio.toggleSelectionLoop() } label: { Label("Loop", systemImage: "repeat") }
                .buttonStyle(StudioButton(active: studio.loopRange != nil, compact: true))
                .keyboardShortcut("l", modifiers: .command)
                .disabled(!studio.canLoopSelection)
                .help("Loop the selected clip (⌘L). Click outside the loop on the ruler to leave it.")
                .accessibilityValue(studio.loopRange != nil ? "On" : "Off")
            separator
            Button { studio.snap.toggle() } label: { Label("Snap", systemImage: "dot.scope") }
                .buttonStyle(StudioButton(active: studio.snap, compact: true))
                .help("Snap to the beat grid. Hold Option while dragging for free placement.")
                .accessibilityValue(studio.snap ? "On" : "Off")
            tool("Follow playhead", icon: "location", active: follow) { follow.toggle() }
                .accessibilityValue(follow ? "On" : "Off")
            tool("Show playhead", icon: "scope") { locateRequest = LocateRequest(time: studio.playhead) }
                .disabled(studio.duration <= 0)
            separator
            tool("Zoom out", icon: "minus") { zoom /= 2 }.disabled(zoom <= 1)
            Button(zoom == 1 ? "Fit" : "Fit · \(Int(zoom))×") { zoom = 1 }
                .font(Ink.mono(11))
                .buttonStyle(StudioButton(active: zoom == 1, compact: true))
                .keyboardShortcut("0", modifiers: .command)
                .accessibilityLabel("Fit mix to timeline")
                .help("Fit the whole mix (⌘0)")
            tool("Zoom in around the playhead", icon: "plus") { zoom *= 2 }
                .disabled(zoom >= 32 || studio.duration <= 0)
        }
        .padding(.horizontal, 12).frame(height: 45)
    }

    private var clipInspector: some View {
        HStack(spacing: 9) {
            if let scrubTime {
                Text("Cue \(timeLabel(scrubTime, fractional: true))").foregroundStyle(Ink.paper)
            } else if let selection = studio.selection, let clip = studio.selectedClip {
                let shown = draft?.clips[clip.id] ?? clip
                let rate = studio.arrangement[selection.deck].rate
                Circle().fill(timelineTint(selection.deck)).frame(width: 6, height: 6).accessibilityHidden(true)
                Text(shown.title)
                    .font(.system(size: 11, weight: .semibold)).lineLimit(1).layoutPriority(1)
                Text("\(timeLabel(shown.start, fractional: true)) – \(timeLabel(shown.end(at: rate), fractional: true))")
                    .foregroundStyle(Ink.silver)
                Text("· \(timeLabel(shown.duration(at: rate), fractional: true)) long")
                    .foregroundStyle(Ink.faint)
            } else {
                Text("Click to cue · Drag to move · Drag a clip edge to trim")
                    .font(.system(size: 11)).foregroundStyle(Ink.faint)
            }
            Spacer(minLength: 4)
            if let loop = studio.loopRange {
                Label("\(timeLabel(loop.lowerBound))–\(timeLabel(loop.upperBound))", systemImage: "repeat")
                    .foregroundStyle(loopTint)
                    .accessibilityLabel("Loop from \(timeLabel(loop.lowerBound, fractional: true)) to \(timeLabel(loop.upperBound, fractional: true))")
            }
            Button { jumpToEdit(forward: false) } label: { Image(systemName: "backward.end") }
                .buttonStyle(.plain)
                .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
                .disabled(editPoint(forward: false) == nil)
                .accessibilityLabel("Previous edit")
                .help("Previous edit (⌥⌘←)")
            Button { jumpToEdit(forward: true) } label: { Image(systemName: "forward.end") }
                .buttonStyle(.plain)
                .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
                .disabled(editPoint(forward: true) == nil)
                .accessibilityLabel("Next edit")
                .help("Next edit (⌥⌘→)")
        }
        .font(Ink.mono(10)).lineLimit(1)
        .foregroundStyle(Ink.quiet)
        .padding(.horizontal, 13).frame(height: 29)
    }

    private func tool(_ label: String, icon: String, active: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon) }
            .buttonStyle(StudioButton(active: active, compact: true))
            .accessibilityLabel(label).help(label)
    }

    private var separator: some View {
        Rectangle().fill(Ink.border).frame(width: 1, height: 17).padding(.horizontal, 3)
    }

    private var hairline: some View { Rectangle().fill(Ink.border).frame(height: 1) }
    private var loopTint: Color { Color(red: 0.70, green: 0.81, blue: 0.60) }

    private func laneHeaders(_ height: Double) -> some View {
        VStack(spacing: 0) {
            Legend("Time")
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 13).frame(height: rulerHeight)
            hairline
            ForEach(Deck.allCases) { deck in
                let active = studio.selection?.deck == deck
                HStack(spacing: 7) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(timelineTint(deck).opacity(active ? 1 : 0.58))
                        .frame(width: 3, height: 22).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(deck.stem).font(.system(size: 12, weight: .semibold)).foregroundStyle(Ink.paper)
                        Button {
                            sectionsDeck = deck
                        } label: {
                            Label("Sections", systemImage: "list.bullet")
                                .font(.system(size: 10, weight: .medium)).foregroundStyle(Ink.quiet)
                        }
                        .buttonStyle(.plain)
                        .disabled(studio.arrangement.track(deck)?.analysis.sections.isEmpty != false)
                        .accessibilityLabel("Browse \(deck.stem.lowercased()) sections")
                    }
                    Spacer(minLength: 0)
                    if studio.soloDeck == deck {
                        Image(systemName: "headphones").imageScale(.small).foregroundStyle(timelineTint(deck))
                            .accessibilityLabel("Soloed")
                    } else if studio.isSilenced(deck) {
                        Image(systemName: "speaker.slash").imageScale(.small).foregroundStyle(Ink.faint)
                            .accessibilityLabel("Silenced")
                    }
                }
                .padding(.horizontal, 11)
                .frame(maxWidth: .infinity, alignment: .leading).frame(height: height)
                .background(active ? Ink.gray(20) : Ink.panel)
                if deck == .a { hairline }
            }
        }
        .background(Ink.panel)
        .overlay(alignment: .trailing) { Rectangle().fill(Ink.border).frame(width: 1) }
    }

    private func timeline(_ metrics: TimelineMetrics, laneHeight: Double) -> some View {
        let height = rulerHeight + 2 * laneHeight + 2
        return ZStack(alignment: .topLeading) {
            // The anchors allow time-based scrolling on macOS 14.
            HStack(spacing: 0) {
                ForEach(0..<metrics.anchorCount, id: \.self) { anchor in
                    Color.clear.frame(width: metrics.anchorWidth, height: 1).id(anchor)
                }
            }
            .allowsHitTesting(false).accessibilityHidden(true)
            grid(metrics, height: height)
                .allowsHitTesting(false).accessibilityHidden(true)
            if let loop = studio.loopRange {
                Rectangle().fill(loopTint.opacity(0.12))
                    .overlay(alignment: .top) { Rectangle().fill(loopTint.opacity(0.9)).frame(height: 2) }
                    .frame(width: (loop.upperBound - loop.lowerBound) * metrics.scale, height: height - 1)
                    .offset(x: loop.lowerBound * metrics.scale)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
            VStack(spacing: 0) {
                ruler(metrics)
                hairline
                lane(.a, height: laneHeight, metrics: metrics)
                hairline
                lane(.b, height: laneHeight, metrics: metrics)
            }
            if studio.duration > 0 {
                let time = scrubTime ?? studio.playhead
                VStack(spacing: 0) {
                    RoundedRectangle(cornerRadius: 1).frame(width: 7, height: 6)
                    Rectangle().frame(width: 1.25, height: height - rulerHeight - 3)
                }
                .foregroundStyle(Ink.paper)
                .offset(x: max(0, time * metrics.scale - 3.5), y: rulerHeight - 6)
                .allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .frame(width: metrics.width, height: height, alignment: .topLeading)
        .background(Ink.inset)
        .coordinateSpace(name: "TimelineContent")
        .clipped()
    }

    private func ruler(_ metrics: TimelineMetrics) -> some View {
        Color.clear.frame(height: rulerHeight)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("TimelineContent"))
                .updating($scrubTime) { event, time, _ in time = cueTime(event.location.x, metrics: metrics) }
                .onEnded { event in
                    studio.seek(cueTime(event.location.x, metrics: metrics))
                })
            .accessibilityLabel("Time ruler")
            .accessibilityValue(timeLabel(studio.playhead, fractional: true))
            .accessibilityAdjustableAction { direction in
                let step = studio.grid?.beat ?? 1
                switch direction {
                case .increment: studio.seek(studio.playhead + step)
                case .decrement: studio.seek(studio.playhead - step)
                @unknown default: break
                }
            }
            .help("Click or drag to seek. Hold Option to ignore the beat grid.")
    }

    private func grid(_ metrics: TimelineMetrics, height: Double) -> some View {
        let step = metrics.tick
        let windowStart = max(0, scrollOffset / metrics.scale - 2 * step)
        let windowEnd = min(metrics.length, (scrollOffset + metrics.viewport) / metrics.scale + 2 * step)
        let beat = studio.grid
        return Canvas { context, _ in
            if let beat, beat.beat > 0 {
                let interval = beat.beat * (beat.beat * metrics.scale < 9 ? 4 : 1)
                if interval * metrics.scale >= 9 {
                    let phase = beat.phase + floor((windowStart - beat.phase) / interval) * interval
                    var beats = Path()
                    for time in stride(from: maxPhase(phase, interval: interval), to: windowEnd, by: interval) {
                        let x = time * metrics.scale
                        beats.move(to: CGPoint(x: x, y: rulerHeight))
                        beats.addLine(to: CGPoint(x: x, y: height))
                    }
                    context.stroke(beats, with: .color(Ink.edge.opacity(0.38)), lineWidth: 0.6)
                }
            }
            let firstTick = floor(windowStart / step) * step
            var ticks = Path()
            for time in stride(from: firstTick, to: windowEnd, by: step / 4) {
                let x = time * metrics.scale
                ticks.move(to: CGPoint(x: x, y: rulerHeight - 5))
                ticks.addLine(to: CGPoint(x: x, y: rulerHeight))
            }
            context.stroke(ticks, with: .color(Ink.edge), lineWidth: 0.7)
            var marks = Path()
            for time in stride(from: firstTick, to: windowEnd, by: step) {
                let x = time * metrics.scale
                marks.move(to: CGPoint(x: x, y: rulerHeight - 9))
                marks.addLine(to: CGPoint(x: x, y: height))
                let label = Text(timeLabel(time + 0.000001, fractional: step < 1))
                    .font(Ink.mono(10)).foregroundStyle(Ink.quiet)
                context.draw(label, at: CGPoint(x: x + 6, y: 5), anchor: .topLeading)
            }
            context.stroke(marks, with: .color(Ink.edge.opacity(0.72)), lineWidth: 0.75)
        }
    }

    private func maxPhase(_ phase: Double, interval: Double) -> Double {
        phase < 0 ? phase.truncatingRemainder(dividingBy: interval) + interval : phase
    }

    private func lane(_ deck: Deck, height: Double, metrics: TimelineMetrics) -> some View {
        let lane = studio.arrangement[deck]
        let previews = draft?.deck == deck ? draft?.clips : nil
        return ZStack(alignment: .leading) {
            Color.clear
                .contentShape(Rectangle())
                .gesture(SpatialTapGesture().onEnded { tap in
                    studio.selection = nil
                    studio.seek(cueTime(tap.location.x, metrics: metrics))
                })
            if lane.clips.isEmpty {
                Text(lane.primary == nil ? "Load a song or prepared stem" : "Insert a section to place it here")
                    .font(.system(size: 11)).foregroundStyle(Ink.faint)
                    .padding(.leading, 13).offset(x: scrollOffset)
                    .allowsHitTesting(false)
            }
            ForEach(lane.clips) { clip in
                if let track = studio.arrangement.sources[clip.source] {
                    let shown = previews?[clip.id] ?? clip
                    let selected = studio.selection == StudioModel.Selection(deck: deck, clip: clip.id)
                    ClipCell(studio: studio, deck: deck, track: track, clip: shown, height: height - 7,
                             scale: metrics.scale, rate: lane.rate, original: lane.original, selected: selected,
                             tap: { seconds in
                                 studio.select(clip, deck: deck)
                                 let target = studio.point(clip.start + seconds, snapping: snapping)
                                 studio.seek(min(clip.end(at: lane.rate), max(clip.start, target)))
                             },
                             drag: { edge, delta, finished in
                                 edit(clip, deck: deck, rate: lane.rate, mode: edge.map(EditMode.trim) ?? .move,
                                      delta: delta, finished: finished)
                             },
                             cancelDrag: {
                                 if draft?.clipID == clip.id { draft = nil }
                             },
                             duplicate: duplicateClip,
                             showSections: { sectionsDeck = deck })
                    .offset(x: shown.start * metrics.scale)
                    .zIndex(selected ? 1 : 0)
                }
            }
            .opacity(studio.isSilenced(deck) ? 0.47 : 1)
        }
        .frame(height: height)
    }

    private func edit(_ clip: Clip, deck: Deck, rate: Double, mode: EditMode, delta: Double, finished: Bool) {
        if studio.selection != StudioModel.Selection(deck: deck, clip: clip.id) {
            studio.select(clip, deck: deck)
        }
        switch mode {
        case .move:
            let time = clip.start + delta
            if finished {
                studio.move(clip, on: deck, to: time, snapping: snapping)
            } else {
                draft = studio.previewMove(clip, on: deck, to: time, snapping: snapping).map { lane in
                    EditDraft(deck: deck, clipID: clip.id,
                              clips: Dictionary(uniqueKeysWithValues: lane.clips.map { ($0.id, $0) }))
                }
            }
        case .trim(let edge):
            let time = (edge == .leading ? clip.start : clip.end(at: rate)) + delta
            if finished {
                studio.trim(clip, on: deck, edge: edge, to: time, snapping: snapping)
            } else {
                draft = studio.trimmedClip(clip, on: deck, edge: edge, to: time, snapping: snapping).map {
                    EditDraft(deck: deck, clipID: clip.id, clips: [clip.id: $0])
                }
            }
        }
        if finished { draft = nil }
    }

    private func overview(_ metrics: TimelineMetrics, reader: ScrollViewProxy) -> some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let scale = width / metrics.length
            let boxWidth = width * metrics.viewport / metrics.width
            let boxStart = min(max(0, width - boxWidth), scrollOffset / metrics.width * width)
            ZStack(alignment: .topLeading) {
                Canvas { context, size in
                    if let loop = studio.loopRange {
                        let frame = CGRect(x: loop.lowerBound * scale, y: 0,
                                           width: (loop.upperBound - loop.lowerBound) * scale, height: size.height)
                        context.fill(Path(frame), with: .color(loopTint.opacity(0.25)))
                    }
                    for deck in Deck.allCases {
                        let lane = studio.arrangement[deck]
                        let y = size.height * (deck == .a ? 0.27 : 0.58)
                        for clip in lane.clips {
                            let frame = CGRect(x: clip.start * scale, y: y,
                                               width: max(1, clip.duration(at: lane.rate) * scale - 1),
                                               height: max(1, size.height * 0.15))
                            context.fill(Path(roundedRect: frame, cornerRadius: 1.5),
                                         with: .color(timelineTint(deck).opacity(studio.isSilenced(deck) ? 0.25 : 0.72)))
                        }
                    }
                    if studio.duration > 0 {
                        let marker = CGRect(x: (scrubTime ?? studio.playhead) * scale, y: 1,
                                            width: 1, height: size.height - 2)
                        context.fill(Path(marker), with: .color(Ink.paper))
                    }
                }
                RoundedRectangle(cornerRadius: 3)
                    .fill(Ink.paper.opacity(zoom == 1 ? 0.02 : 0.07))
                    .overlay { RoundedRectangle(cornerRadius: 3).strokeBorder(Ink.silver.opacity(zoom == 1 ? 0.22 : 0.65)) }
                    .frame(width: max(1, boxWidth))
                    .offset(x: boxStart)
                    .allowsHitTesting(false)
            }
            .background(Ink.inset)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                if zoom > 1, scale > 0 { center(drag.location.x / scale, in: metrics, reader: reader) }
            })
            .accessibilityLabel("Timeline overview")
            .accessibilityValue(zoom == 1 ? "Whole mix visible" : "Viewing from \(timeLabel(scrollOffset / metrics.scale))")
            .accessibilityAdjustableAction { direction in
                let current = (scrollOffset + metrics.viewport / 2) / metrics.scale
                let page = metrics.viewport / metrics.scale * 0.8
                switch direction {
                case .increment: center(current + page, in: metrics, reader: reader)
                case .decrement: center(current - page, in: metrics, reader: reader)
                @unknown default: break
                }
            }
            .help("Zoom in, then click or drag the overview to pan.")
            .clipped()
        }
        .padding(.vertical, 4)
        .padding(.trailing, 5)
    }

    private var snapping: Bool { !NSEvent.modifierFlags.contains(.option) }

    private func cueTime(_ x: Double, metrics: TimelineMetrics) -> Double {
        min(studio.duration, studio.point(x / metrics.scale, snapping: snapping))
    }

    private func center(_ time: Double, in metrics: TimelineMetrics, reader: ScrollViewProxy) {
        guard zoom > 1 else { return }
        reader.scrollTo(metrics.anchor(for: time), anchor: .center)
    }

    private func editPoint(forward: Bool) -> Double? {
        let points = Deck.allCases.flatMap { deck in
            let lane = studio.arrangement[deck]
            return lane.clips.flatMap { [$0.start, $0.end(at: lane.rate)] }
        }
        if forward { return points.filter { $0 > studio.playhead + 0.015 }.min() }
        return ([0] + points).filter { $0 < studio.playhead - 0.015 }.max()
    }

    private func jumpToEdit(forward: Bool) {
        guard let point = editPoint(forward: forward) else { return }
        studio.seek(point)
        locateRequest = LocateRequest(time: point)
    }

    private func duplicateClip() {
        studio.duplicate()
        if let copied = studio.selectedClip { locateRequest = LocateRequest(time: copied.start) }
    }
}

private struct TimelineMetrics {
    let viewport: Double
    let duration: Double
    let zoom: Double

    var length: Double { max(12, duration + max(1.2, duration * 0.04)) }
    var width: Double { viewport * zoom }
    var scale: Double { width / length }
    var anchorCount: Int { Int(zoom) * 28 }
    var anchorWidth: Double { width / Double(anchorCount) }
    var tick: Double {
        let ideal = 85 / scale
        return [0.1, 0.2, 0.5, 1, 2, 5, 10, 15, 20, 30, 60, 120, 180, 300, 600, 1_200, 3_600]
            .first { $0 >= ideal } ?? 7_200
    }

    func anchor(for time: Double) -> Int {
        let x = min(width, max(0, time * scale))
        return min(anchorCount - 1, Int(x / anchorWidth))
    }
}

private struct TimelineScrollOffset: PreferenceKey {
    static let defaultValue = 0.0

    static func reduce(value: inout Double, nextValue: () -> Double) {
        value = nextValue()
    }
}

private func timelineTint(_ deck: Deck) -> Color {
    deck == .a ? Color(red: 0.90, green: 0.70, blue: 0.47)
        : Color(red: 0.50, green: 0.76, blue: 0.76)
}

private struct ClipCell: View {
    let studio: StudioModel
    let deck: Deck
    let track: Track
    let clip: Clip
    let height: Double
    let scale: Double
    let rate: Double
    let original: Bool
    let selected: Bool
    let tap: (Double) -> Void
    let drag: (Clip.Edge?, Double, Bool) -> Void
    let cancelDrag: () -> Void
    let duplicate: () -> Void
    let showSections: () -> Void
    @State private var hovering = false
    @GestureState private var dragging = false

    private var tint: Color { timelineTint(deck) }
    private var width: Double { max(1, clip.duration(at: rate) * scale - 1) }
    private var showHandles: Bool { dragging || (width >= 18 && (selected || hovering)) }

    var body: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 4).fill(tint.opacity(selected ? 0.17 : 0.08))
                .background(Ink.gray(17), in: RoundedRectangle(cornerRadius: 4))
            let duration = max(0.001, track.analysis.duration)
            let lower = min(1, max(0, clip.sourceStart / duration))
            let upper = min(1, max(lower, (clip.sourceStart + clip.sourceDuration) / duration))
            ClipWaveform(values: track.waveform(original: original), range: lower..<upper, deck: deck, selected: selected)
                .equatable()
                .padding(.top, width >= 54 ? 15 : 4).padding(.bottom, 3).padding(.horizontal, 2)
            if width >= 54 {
                marks
                    .padding(.top, 14)
                Text(clip.title)
                    .font(.system(size: 10, weight: .semibold)).foregroundStyle(Ink.paper)
                    .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, showHandles ? 12 : 7).padding(.trailing, 7)
                    .padding(.top, 3)
            }
            Rectangle().fill(tint.opacity(selected ? 1 : 0.65)).frame(height: 2)
            RoundedRectangle(cornerRadius: 4)
                .strokeBorder(selected ? tint : tint.opacity(hovering ? 0.64 : 0.28))
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .contentShape(Rectangle())
        .gesture(SpatialTapGesture().onEnded { event in tap(event.location.x / scale) })
        .gesture(editGesture(nil))
        .overlay(alignment: .leading) { if showHandles { handle(.leading) } }
        .overlay(alignment: .trailing) { if showHandles { handle(.trailing) } }
        .onHover { hovering = $0 }
        .onChange(of: dragging) { _, active in if !active { cancelDrag() } }
        .contextMenu {
            Button("Cue Clip Start") {
                studio.select(clip, deck: deck)
                studio.cueSelectedClip()
            }
            Button("Duplicate") {
                studio.select(clip, deck: deck)
                duplicate()
            }
            Button("Trim Start to Playhead") {
                studio.trim(clip, on: deck, edge: .leading, to: studio.playhead, snapping: false)
            }
            .disabled(studio.playhead <= clip.start || studio.playhead >= clip.end(at: rate) - Lane.minimumClip)
            Button("Trim End to Playhead") {
                studio.trim(clip, on: deck, edge: .trailing, to: studio.playhead, snapping: false)
            }
            .disabled(studio.playhead <= clip.start + Lane.minimumClip || studio.playhead >= clip.end(at: rate))
            Button("Replace With Section…") {
                studio.select(clip, deck: deck)
                showSections()
            }
            Divider()
            Button("Delete Clip", role: .destructive) {
                studio.select(clip, deck: deck)
                studio.delete()
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(deck.shortName) clip, \(clip.title)")
        .accessibilityValue("\(timeLabel(clip.start, fractional: true)) to \(timeLabel(clip.end(at: rate), fractional: true))")
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
        .accessibilityAction {
            studio.select(clip, deck: deck)
            studio.cueSelectedClip()
        }
        .help("\(clip.title) · \(timeLabel(clip.start, fractional: true))–\(timeLabel(clip.end(at: rate), fractional: true))")
    }

    private var marks: some View {
        Canvas { context, size in
            let end = clip.sourceStart + clip.sourceDuration
            var lines = Path()
            for section in track.analysis.sections where section.end > clip.sourceStart && section.start < end {
                let x = max(0, (section.start - clip.sourceStart) / rate * scale)
                if x > 1 {
                    lines.move(to: CGPoint(x: x, y: 0))
                    lines.addLine(to: CGPoint(x: x, y: size.height))
                }
                let room = (min(end, section.end) - max(clip.sourceStart, section.start)) / rate * scale
                if room > 70, size.height >= 26 {
                    let text = Text(section.kind.rawValue).font(Ink.mono(9)).foregroundStyle(tint.opacity(0.84))
                    context.draw(text, at: CGPoint(x: x + 8, y: 2), anchor: .topLeading)
                }
            }
            context.stroke(lines, with: .color(tint.opacity(0.33)), style: StrokeStyle(lineWidth: 0.7, dash: [3, 3]))
        }
        .allowsHitTesting(false)
    }

    private func handle(_ edge: Clip.Edge) -> some View {
        let size = min(12, width / 4)
        return HStack(spacing: 2) {
            Rectangle().frame(width: 1, height: 12)
            Rectangle().frame(width: 1, height: 12)
        }
        .foregroundStyle(tint)
        .frame(width: size, height: height)
        .background(Ink.gray(12).opacity(0.82))
        .contentShape(Rectangle())
        .highPriorityGesture(editGesture(edge))
        .accessibilityHidden(true)
        .help(edge == .leading ? "Drag to trim the start" : "Drag to trim the end")
    }

    private func editGesture(_ edge: Clip.Edge?) -> some Gesture {
        DragGesture(minimumDistance: 3, coordinateSpace: .named("TimelineContent"))
            .updating($dragging) { _, active, _ in active = true }
            .onChanged { drag(edge, $0.translation.width / scale, false) }
            .onEnded { drag(edge, $0.translation.width / scale, true) }
    }
}

private struct ClipWaveform: View, Equatable {
    let values: [Float]
    let range: Range<Double>
    let deck: Deck
    let selected: Bool

    var body: some View {
        WaveTrace(values: values, tint: timelineTint(deck).opacity(selected ? 0.88 : 0.66), range: range)
    }
}
