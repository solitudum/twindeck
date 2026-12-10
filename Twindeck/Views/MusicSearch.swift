import SwiftUI

struct MusicSearch: View {
    @ObservedObject var studio: StudioModel
    @State var deck: Deck
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool
    @State private var query = ""
    @State private var results: [SongResult] = []
    @State private var task: Task<Void, Never>?
    @State private var searching = false
    @State private var searched = false
    @State private var error: String?

    private var link: MusicLink? { try? MusicLink(query) }
    private var cleaned: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 5) {
                    Legend("YouTube Music")
                    Text("Find a track").font(.system(size: 27, weight: .medium)).tracking(-1.0)
                }
                Spacer()
                Button { dismiss() } label: { Image(systemName: "xmark") }
                    .buttonStyle(StudioButton(compact: true))
                    .accessibilityLabel("Close music search").keyboardShortcut(.cancelAction)
            }
            .padding(20)
            Rectangle().fill(Ink.border).frame(height: 1)

            VStack(alignment: .leading, spacing: 15) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Ink.faint)
                    TextField("Song, artist, or YouTube Music link", text: $query)
                        .textFieldStyle(.plain).font(.system(size: 14))
                        .focused($focused).onSubmit(submit)
                    Button(link == nil ? "Search" : "Download", action: submit)
                        .buttonStyle(StudioButton(prominent: true))
                        .disabled(cleaned.isEmpty || searching)
                }
                .padding(.leading, 12).padding(.trailing, 5).frame(height: 44)
                .background(Ink.background, in: RoundedRectangle(cornerRadius: 7))
                .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(focused ? Ink.edge : Ink.border).allowsHitTesting(false) }

                HStack(spacing: 7) {
                    Legend("Load into").padding(.trailing, 3)
                    ForEach(Deck.allCases) { option in
                        Button {
                            deck = option
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: deck == option ? "largecircle.fill.circle" : "circle")
                                Text("\(option.rawValue) · \(option.stem)")
                            }
                        }
                        .buttonStyle(StudioButton(active: deck == option, compact: true))
                        .accessibilityAddTraits(deck == option ? .isSelected : [])
                    }
                }

                if searching {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Searching…").foregroundStyle(Ink.quiet)
                        Spacer()
                        Button("Cancel") { task?.cancel(); searching = false }
                            .buttonStyle(StudioButton(compact: true))
                    }
                    .frame(height: 44)
                } else if let error {
                    Label(error, systemImage: "exclamationmark.circle")
                        .font(.system(size: 12)).foregroundStyle(Ink.paper)
                        .fixedSize(horizontal: false, vertical: true)
                } else if !results.isEmpty {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(results) { result in
                                resultRow(result)
                                if result.id != results.last?.id { Rectangle().fill(Ink.border).frame(height: 1) }
                            }
                        }
                    }
                    .frame(height: min(330, Double(results.count) * 55))
                    .background(Ink.inset, in: RoundedRectangle(cornerRadius: 6))
                    .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(Ink.border).allowsHitTesting(false) }
                } else if searched {
                    Text("No songs found. Try another title or artist.")
                        .font(.system(size: 12)).foregroundStyle(Ink.quiet)
                }
            }
            .padding(20)
            Text("Download audio you have permission to reuse.")
                .font(.system(size: 11)).foregroundStyle(Ink.faint)
                .padding(.horizontal, 20).padding(.bottom, 17)
        }
        .frame(width: 560)
        .background(Ink.panel).foregroundStyle(Ink.paper).tint(Ink.silver)
        .onAppear { focused = true }
        .onDisappear { task?.cancel() }
    }

    private func resultRow(_ result: SongResult) -> some View {
        HStack(spacing: 11) {
            Image(systemName: "waveform")
                .font(.system(size: 14)).foregroundStyle(Ink.quiet)
                .frame(width: 30, height: 30).background(Ink.gray(29), in: RoundedRectangle(cornerRadius: 3))
            VStack(alignment: .leading, spacing: 3) {
                Text(result.title).font(.system(size: 13, weight: .medium)).lineLimit(1)
                Text([result.artist, result.album].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.system(size: 11)).foregroundStyle(Ink.quiet).lineLimit(1)
            }
            Spacer()
            Text(result.duration).font(Ink.mono(10)).foregroundStyle(Ink.faint)
            Button {
                if let song = try? MusicLink(result.url.absoluteString, title: result.title, artist: result.artist) {
                    download(song)
                }
            } label: { Label("Load on \(deck.rawValue)", systemImage: "arrow.down.to.line") }
            .buttonStyle(StudioButton(compact: true))
            .accessibilityLabel("Download \(result.title)")
            .help("Download to Deck \(deck.rawValue)")
        }
        .padding(.horizontal, 11).frame(height: 54)
    }

    private func submit() {
        guard !cleaned.isEmpty, !searching else { return }
        if let link {
            download(link)
            return
        }
        if cleaned.hasPrefix("https://") || cleaned.hasPrefix("http://") {
            error = StudioError.invalidLink.localizedDescription
            return
        }
        let query = cleaned
        results = []
        error = nil
        searching = true
        task = Task {
            do {
                let found = try await SourceTools.search(query)
                try Task.checkCancellation()
                results = found
                searched = true
                searching = false
            } catch is CancellationError {
            } catch {
                if !Task.isCancelled {
                    self.error = error.localizedDescription
                    searching = false
                }
            }
        }
    }

    private func download(_ song: MusicLink) {
        studio.importSong(song, deck: deck)
        dismiss()
    }
}
