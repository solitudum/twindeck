# Twindeck art style

Twindeck has the visual language of a compact two-deck mixer. A dark chassis frames metallic rotary controls, paper-white readouts, and waveforms drawn from the audio. Color is most useful on the timeline, where it helps identify a deck or region at a glance.

## Color

Use the shared `Ink` tokens for the window, panels, text, and controls. Timeline tints are defined in `ArrangementView`. [Theme.swift](../Twindeck/Views/Theme.swift) · [ArrangementView.swift](../Twindeck/Views/ArrangementView.swift)

| Role | sRGB | Use |
| --- | --- | --- |
| Background, inset, and panel | `#050505`, `#070707`, `#0C0C0C` | Window, recessed editing areas, and card surfaces |
| Border and edge | `#272727`, `#3E3E3E` | Hairline dividers, outlines, and emphasis |
| Paper and silver | `#E6E6E6`, `#CFCFCF` | Primary text, playhead, and prominent controls |
| Quiet and faint | `#AFAFAF`, `#898989` | Secondary and tertiary text |
| Deck A amber | `0.90, 0.70, 0.47` | Vocal clip edges, waveforms, and overview |
| Deck B teal | `0.50, 0.76, 0.76` | Instrumental clip edges, waveforms, and overview |
| Loop green | `0.70, 0.81, 0.60` | Loop range and its time readout |

## Type and layout

- Use the macOS system sans serif for titles and controls. Give track titles more weight than metadata. Use `Ink.mono` for BPM, timing, pitch, and technical readouts.
- Use `Legend` for small uppercase group labels. Keep command labels in plain language, such as **Match decks**, **Split**, and **Export WAV**.
- Keep the masthead and transport on the window edges. Place the decks side by side, with matching controls between the decks and arrangement. Use one-point rules to separate regions and small corner radii within the panels.
- Keep paired controls aligned in the compact layout. At short window heights, reduce artwork and deck padding before reducing the editing area. Let long track titles truncate and preserve the full title in the help text. [StudioView.swift](../Twindeck/Views/StudioView.swift) · [DeckCard.swift](../Twindeck/Views/DeckCard.swift)

## Audio and interaction

- Treat deck artwork and clip waveforms as different views of the same track. The deck's sleeve print uses peaks from the original source. Its waveform strip and timeline clips use the audio currently selected for the deck. Clip traces show the corresponding source range and follow the clip's displayed length.
- Keep waveforms centered on an amplitude axis. `WaveTrace` draws bars when peaks are close together and switches to a filled envelope when they spread apart. Keep ruler marks, section labels, and loop shading subordinate to the playhead and clip edges.
- Use `StudioButton` for consistent enabled, hover, pressed, and active states. Pair color with text, outlines, or icons. Deck lettering and lane labels identify each source. The selection outline, trim handles, and labeled solo and mute icons communicate status.
- Make icon-only actions readable with accessibility labels. Expose numeric adjustments to keyboard and VoiceOver users, keep focus visible, and hide decorative Canvas artwork from the accessibility tree. [Theme.swift](../Twindeck/Views/Theme.swift) · [RotaryControl.swift](../Twindeck/Views/RotaryControl.swift) · [ArrangementView.swift](../Twindeck/Views/ArrangementView.swift)

For the wordmark and app icon, see [Brand assets](brand-assets.md).
