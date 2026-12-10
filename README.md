# Twindeck

Twindeck is a native macOS mixer for building a two-song mashup. Put vocals on Deck A and an instrumental on Deck B, match their tempo, key, and beat phase, then edit the arrangement and export a WAV.

## Download

Download the universal macOS ZIP from [GitHub Releases](https://github.com/solitudum/twindeck/releases/latest). Unzip it, move Twindeck to Applications, and open it. Twindeck runs on macOS 14 or later on Apple Silicon and Intel.

The GitHub build is ad hoc signed and distributed without Apple notarization. If macOS shows a first-launch alert, see [Apple’s guide to opening downloaded apps](https://support.apple.com/en-us/102445).

## Make a mix

1. Press **Space** to try the synthesized demo, or choose **New mix** to start empty.
2. Load a local song or choose **Load prepared stem** in the deck’s **…** menu. With the optional song tools installed, you can search YouTube Music, paste a track link, or drag it onto a deck. Full songs are playable while isolation finishes.
3. Click **Match decks** to align the vocal tempo, key, and beat phase to the backing. Open **Details** to apply one match at a time, or **Source** to correct detected tempo and key.
4. Click the ruler or a clip to cue it. Drag a clip’s body to move or reorder it, or drag an edge to trim it. Hold **Option** while dragging to bypass beat snapping. Open **Sections** to filter, cue, insert, or replace detected parts. Use **Solo** or **Loop** to audition a passage.
5. Press **⌘E** to export a stereo 24-bit WAV at 44.1 kHz. Arrangements live in the current app session.

| Shortcut | Action |
| --- | --- |
| **Space** | Play or pause |
| **⌘B** | Split the selected clip at the playhead |
| **⌘D** | Duplicate the selected clip |
| **⌘L** | Loop the selected clip for auditioning |
| **⌘0** | Fit the whole mix in the timeline |
| **⌥⌘←** / **⌥⌘→** | Jump to the previous or next edit |
| **⌘Z** / **⇧⌘Z** | Undo or redo |
| **⌘E** | Export the mix |

Zoom around the playhead and drag the overview to pan. Click outside a loop to exit it. Tempo, key, and section labels are estimates and can be corrected in the app.

## Enable song search, download, and separation

The demo and prepared stems work with Twindeck alone. For YouTube Music search, downloads, and Demucs stem separation, install the companion tools.

```sh
brew install uv ffmpeg deno
Scripts/setup-tools.sh
```

Run the script from a checkout of this repository. It creates a Python 3.11 environment under `~/Library/Application Support/Twindeck/Tools`. A compatible Node.js installation can substitute for Deno. Demucs downloads its model on first use and runs locally. Twindeck caches songs, analysis, and both stems for repeat loads. Rerun the setup script to update the downloader if YouTube playback endpoints change.

Download audio you have permission to reuse. [ytmusicapi](https://ytmusicapi.readthedocs.io/en/stable/reference/search.html) · [yt-dlp](https://github.com/yt-dlp/yt-dlp) · [Demucs](https://github.com/facebookresearch/demucs)

## Build from source

Build the checked-in project with Xcode 26 or later.

```sh
xcodebuild -project Twindeck.xcodeproj -scheme Twindeck -configuration Release -derivedDataPath .build build
open .build/Build/Products/Release/Twindeck.app
```

Run `xcodegen generate` if you need to regenerate the project after changing `project.yml`.

## Contribute

- [Contributing](CONTRIBUTING.md) covers local development, pull requests, and `type(scope): summary` commits.
- [Architecture](docs/architecture.md) explains source preparation, timeline edits, preview, and export.
- [Art style](docs/art-style.md) and [brand assets](docs/brand-assets.md) describe the visual system and app icon.
