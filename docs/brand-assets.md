# Twindeck brand assets

The mark is a pair of offset tape ribbons. The masthead combines the mark with the lowercase **twindeck** wordmark. The macOS icon centers the two ribbons on a dark field.

| Asset | Source |
| --- | --- |
| In-app mark and wordmark | `Wordmark` in [Theme.swift](../Twindeck/Views/Theme.swift) |
| Dock and Finder icon | [Icon Composer package](../Twindeck/Resources/AppIcon.icon/) |
| Icon geometry | [TapeLoops.svg](../Twindeck/Resources/AppIcon.icon/Assets/TapeLoops.svg) |
| Icon backgrounds and layer settings | [icon.json](../Twindeck/Resources/AppIcon.icon/icon.json) |

Keep the two ribbons and the gap between them legible together. The SVG uses a 1024 × 1024 canvas and the same paper-white fill as the in-app mark. The background uses the panel tone in the default appearance and the window tone in the dark appearance. Keep the geometry in the SVG and put appearance settings in the Icon Composer package so the platform can apply its own icon treatment.

## Verify an icon change

1. Open `Twindeck/Resources/AppIcon.icon` in Icon Composer. Check default and dark appearances and confirm the ribbons remain distinct at small sizes.
2. [Build Twindeck](../README.md) and check that the app bundle contains `Contents/Resources/Assets.car` and `Contents/Resources/AppIcon.icns`. Its `Contents/Info.plist` should set `CFBundleIconName` to `AppIcon`.
3. Compare the built Dock or Finder icon with the masthead mark. Keep the two source treatments aligned when changing the silhouette.
