# Twindeck architecture

## Sources

SwiftUI provides the decks, mixer, song search, and arrangement. AppKit provides local audio and WAV destination panels. Swift normalizes source files to stereo, 44.1 kHz floating-point audio before spectral analysis or playback.

The Python environment serves only the external workflows. The bundled `music_search.py` queries YouTube Music through `ytmusicapi`. The Swift process runner uses `yt-dlp` and FFmpeg to obtain an authorized audio file, and Demucs `htdemucs` to produce two stems. Deck A takes the vocal output. Deck B takes the non-vocal output. Full-track imports analyze the original, and prepared-stem imports analyze the supplied stem. Each deck can switch between its stem and original when both are available.

The source cache stores playback-ready audio, analysis, and both isolated stems across launches in `~/Library/Caches/studio.twindeck.mac/Audio-v1`. YouTube imports are keyed by video ID. Local imports use the file path and filesystem metadata, so replacing or editing a local file triggers a fresh import. The cache evicts the least recently used entries at 2 GiB. Audio referenced by an open mix or its undo history remains available through session files. Matching requests share work, and only one Demucs process runs at a time. Recent search results are cached in memory for five minutes.

## Analysis and matching

The analyzer uses an Accelerate FFT to measure spectral flux, chroma, and energy. Onset autocorrelation estimates global tempo. Folding onsets against that period gives a beat-phase estimate. A chroma profile comparison estimates the tonic and major/minor mode. Blocks of roughly four bars use energy and repeated harmonic content to suggest editable structural labels.

Tempo matching tries straight, half-time, and double-time ratios, choosing the one closest to the source rate. Phase aligns the first available vocal beat grid to the backing grid. Key matching applies a tonic shift, or uses the relative major/minor when the two source modes differ. The backing deck’s speed and pitch settings are included in the matching calculations.

## Arrangement and audio output

A clip stores a source reference, a source start and duration, and an arrangement start. A lane’s rate maps source time into arrangement time. Splitting preserves contiguous source ranges. Dragging previews a move into free space or reorders clips when they cross a neighbor’s midpoint. Trim previews limit each edge to the source bounds, neighboring clips, and the minimum clip duration. On release, each completed move or trim creates one undo checkpoint. Hold Option while dragging to bypass beat snapping.

Duplicate copies the source range into a new clip immediately after the selection and shifts following clips only as needed to resolve overlap. Inserting sections overwrites intersecting ranges and keeps the audio outside the insertion. Replacing keeps the selection’s start and caps the incoming section at the selection’s length. A shorter replacement leaves a gap. Undo and redo restore arrangement snapshots, including grouped deck matching.

Live preview streams each lane through its own `AVAudioUnitTimePitch`. The player nodes schedule edits in source frames upstream of those units, so pitch and tempo can be auditioned during playback. Solo silences the other deck in the preview mix. A loop uses the selected clip’s arrangement range and seeks back to its start at the end of each pass. Seeking outside the range clears the loop.

Export takes a snapshot of the arrangement, with per-lane gain and mute. It renders and caches transformed audio, then schedules its regions in output frames on the same 44.1 kHz timeline. Manual rendering writes a 24-bit stereo WAV to temporary storage beside the selected destination before moving the completed file into place. Working audio lives in temporary storage for the session.

## Validation

```sh
xcodebuild -project Twindeck.xcodeproj -scheme Twindeck -derivedDataPath .build test
```

The tests check mono resampling and tempo/key analysis, source-range preservation during edits, and a two-lane offline render with pitch, gain, offsets, overlapping audio, and 24-bit WAV output.
