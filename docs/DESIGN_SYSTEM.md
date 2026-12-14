# PitchLab design system

## Direction

**Logic Pro Learning** is the selected direction: a quiet, native Mac workspace with the precision of a pitch editor and the approachable entry points of a guided learning app. Apple Music Studio was considered for editorial library browsing; Apple Learning Experience for progression. Neither is used as a visual template. The actual product data is too limited for artwork-led catalog pages or mastery dashboards, so Home stays modest and the piano roll leads.

## Tokens

`macos-app/Sources/PitchLabApp/PitchLabDesign.swift` contains reusable values.

- Typography uses the system rounded title and headline styles for short hierarchy, with monospaced digits for technical values and timestamps.
- Spacing follows a small 4/8/12/16/24/32 point scale.
- System surfaces (`windowBackgroundColor`, `textBackgroundColor`, `controlBackgroundColor`, `separatorColor`) adapt to macOS light/dark appearance.
- Accent actions inherit `Color.accentColor` so the app respects the user’s macOS accent color.
- Reference and live pitch use restrained lavender and mint. Accuracy text includes a numeric cents value so color is never the only signal.
- Materials are limited to toolbar controls and a compact live feedback overlay. The timeline uses a neutral editor canvas.

## Components

- Native `NavigationSplitView` sidebar, grouped by Library, Learning, and Sessions.
- Unified system toolbar, standard file importer, `ContentUnavailableView`, `List`, and contextual menus.
- Piano roll composed from `Canvas`, a labeled keyboard, time ruler, compact legend, continuous contours, target notes, and playhead.
- Shared `PitchLabDesign.Space` and `PitchLabDesign.TypeStyle` for repeated dimensions and type hierarchy.

## Appearance and accessibility

The interface follows the system appearance and accent preference. Interactive actions use native controls, toolbar help text, and keyboard import shortcut. The pitch timeline has an accessibility label and seek hint. Pitch feedback includes note name, hertz, and cents deviation alongside color.
