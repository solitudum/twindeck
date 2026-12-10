# Contributing to Twindeck

## Set up the project

Use a Mac with Xcode that supports Icon Composer. Open `Twindeck.xcodeproj` and select the **Twindeck** scheme. Build and open the app from the terminal with these commands.

```sh
xcodebuild -project Twindeck.xcodeproj -scheme Twindeck -configuration Debug -derivedDataPath .build build
open .build/Build/Products/Debug/Twindeck.app
```

The built-in demo and prepared-stem imports work without the optional Python tools. For YouTube Music search, downloads, or stem isolation, follow the [tool setup in the README](README.md#enable-song-search-download-and-separation).

If you change `project.yml`, run `xcodegen generate` and include the relevant generated project changes in the same commit.

## Validate your change

Use the demo for a repeatable starting point. For mixer or timeline changes, exercise the affected edit at the original rate and at an adjusted rate. Check playback, undo and redo, and the exported WAV when those paths are involved. For bug reports about an import, include the format, sample rate, channel count, and relevant tool versions. Use audio you have permission to share in any reproduction or test fixture.

Run the existing XCTest suite through the shared scheme.

```sh
xcodebuild -project Twindeck.xcodeproj -scheme Twindeck -derivedDataPath .build test
```

See the [architecture notes](docs/architecture.md) for the audio and arrangement paths.

## Group commits and open a pull request

Use `type(scope): summary` for commit subjects. Choose the affected area as the scope and start the summary with an imperative verb.

```text
feat(timeline): add clip trim handles
fix(audio): preserve clip offsets during export
docs(design): document the deck palette
```

Group each coherent change with its related tests and project settings. Split independent changes so reviewers can read or revert each group on its own.

In the pull request, describe what changed, how to reproduce or review it, and what you ran to validate it. Note any validation you skipped. Include before-and-after screenshots for visual changes and a short, shareable reproduction for audio issues.
