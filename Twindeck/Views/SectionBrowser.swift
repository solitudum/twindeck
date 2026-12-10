import SwiftUI

struct SectionBrowser: View {
    @ObservedObject var studio: StudioModel
    let deck: Deck
    @Environment(\.dismiss) private var dismiss
    @State private var filter: SectionKind?

    private var selectedClip: Clip? {
        studio.selection?.deck == deck ? studio.selectedClip : nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                DeckLetter(deck: deck)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Source sections")
                        .font(.system(size: 22, weight: .medium)).tracking(-0.6)
                        .accessibilityAddTraits(.isHeader)
                    if let track = studio.arrangement.track(deck) {
                        Text(track.title)
                            .font(.system(size: 12)).foregroundStyle(Ink.quiet)
                            .lineLimit(1).help(track.title)
                    }
                }
                Spacer()
                Button("Done") { dismiss() }
                    .buttonStyle(StudioButton()).keyboardShortcut(.cancelAction)
            }

            if let track = studio.arrangement.track(deck) {
                sections(track.analysis.sections)
            } else {
                Text("Load a track on Deck \(deck.rawValue) to browse its sections.")
                    .font(.system(size: 12)).foregroundStyle(Ink.quiet)
            }
        }
        .padding(20)
        .frame(width: 640)
        .background(Ink.panel)
        .foregroundStyle(Ink.paper)
        .tint(Ink.silver)
    }

    @ViewBuilder
    private func sections(_ all: [SongSection]) -> some View {
        if all.isEmpty {
            Text("No sections were detected for this track.")
                .font(.system(size: 12)).foregroundStyle(Ink.quiet)
        } else {
            let kinds = SectionKind.allCases.filter { kind in
                filter == kind || all.contains { $0.kind == kind }
            }
            let visible = filter.map { kind in all.filter { $0.kind == kind } } ?? all
            HStack {
                if kinds.count > 1 || filter != nil {
                    Picker("Section type", selection: $filter) {
                        Text("All sections").tag(SectionKind?.none)
                        ForEach(kinds, id: \.self) { kind in
                            Text(kind.rawValue).tag(Optional(kind))
                        }
                    }
                    .fixedSize()
                }
                Spacer()
                Text("Insert at \(timeLabel(studio.point(studio.playhead), fractional: true))")
                    .font(Ink.mono(11)).foregroundStyle(Ink.quiet)
            }
            if visible.isEmpty {
                Text("No sections match this filter.")
                    .font(.system(size: 12)).foregroundStyle(Ink.quiet)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .background(Ink.inset, in: RoundedRectangle(cornerRadius: 6))
            } else {
                sectionList(visible)
            }
        }
    }

    private func sectionList(_ sections: [SongSection]) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Legend("Section / Source range").frame(width: 153, alignment: .leading)
                Legend("Length").frame(width: 65, alignment: .leading)
                Legend("Mix position")
                Spacer()
                Legend("Actions")
            }
            .padding(.horizontal, 12)
            .frame(height: 28)
            .background(Ink.gray(17))
            .accessibilityHidden(true)

            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(sections) { section in
                        sectionRow(section)
                        if section.id != sections.last?.id {
                            Rectangle().fill(Ink.border).frame(height: 1)
                        }
                    }
                }
            }
            .frame(height: min(354, CGFloat(sections.count * 55 - 1)))
        }
        .background(Ink.inset)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(Ink.border).allowsHitTesting(false) }
    }

    private func sectionRow(_ section: SongSection) -> some View {
        let cueTime = studio.cueTime(for: section, on: deck)
        let sourceStart = timeLabel(section.start, fractional: true)
        let sourceEnd = timeLabel(section.end, fractional: true)
        let length = timeLabel(section.duration, fractional: true)
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Menu {
                    Picker("Section label", selection: Binding(
                        get: { section.kind },
                        set: { studio.rename(section, to: $0, on: deck) }
                    )) {
                        ForEach(SectionKind.allCases, id: \.self) { kind in
                            Text(kind.rawValue).tag(kind)
                        }
                    }
                    .pickerStyle(.inline)
                } label: {
                    Text(section.kind.rawValue)
                        .font(.system(size: 12, weight: .semibold))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .accessibilityLabel("Section label")
                .accessibilityValue(section.kind.rawValue)
                .help("Change section label")

                Text("\(sourceStart)–\(sourceEnd)")
                    .font(Ink.mono(10)).foregroundStyle(Ink.quiet)
                    .accessibilityLabel("Source start \(sourceStart), end \(sourceEnd)")
            }
            .frame(width: 153, alignment: .leading)

            Text(length)
                .font(Ink.mono(11)).foregroundStyle(Ink.quiet)
                .frame(width: 65, alignment: .leading)
                .accessibilityLabel("Length \(length)")

            if let cueTime {
                let time = timeLabel(cueTime, fractional: true)
                Text(time).font(Ink.mono(11)).foregroundStyle(Ink.paper)
                    .accessibilityLabel("Mix position \(time)")
            } else {
                Text("Off timeline").font(.system(size: 11)).foregroundStyle(Ink.faint)
            }
            Spacer(minLength: 4)

            HStack(spacing: 6) {
                Button("Cue") {
                    studio.cue(section, deck: deck)
                    dismiss()
                }
                .buttonStyle(StudioButton(compact: true))
                .disabled(cueTime == nil)
                .help(cueTime == nil ? "Insert this section to cue it in the mix" : "Cue this section in the mix")
                .accessibilityLabel("Cue \(section.kind.rawValue) in the mix")

                Button("Insert") {
                    studio.insert(section, deck: deck, replace: false)
                    dismiss()
                }
                .buttonStyle(StudioButton(compact: true))
                .help("Insert this section at the playhead")
                .accessibilityLabel("Insert \(section.kind.rawValue) at the playhead")

                Button("Replace") {
                    studio.insert(section, deck: deck, replace: true)
                    dismiss()
                }
                .buttonStyle(StudioButton(compact: true))
                .disabled(selectedClip == nil)
                .help(selectedClip.map { "Replace \($0.title) with this section" } ?? "Select a clip on this deck to replace it")
                .accessibilityLabel("Replace selected clip with \(section.kind.rawValue)")
            }
            .fixedSize()
        }
        .padding(.horizontal, 12)
        .frame(height: 54)
        .accessibilityElement(children: .contain)
    }
}
