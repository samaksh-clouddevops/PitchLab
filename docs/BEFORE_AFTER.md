# Before and after

## Before

PitchLab opened into a persistent side menu and placeholder pages. The library showed a preloaded demo, while analytics and practice history displayed made-up values. Import blocked the UI, practice timing assumed a fixed sample interval, and the pitch canvas had limited labeling.

## After

The app now opens to a focused Home screen with a macOS toolbar workspace switcher. Songs, Practice, Progress, and Vocal Profile remain one click away. Empty states replace fabricated data, import runs away from the main UI task, and the practice timeline includes a keyboard, time ruler, note labels, reference contour, live contour, and click-to-seek.

The current build was launched and visually reviewed. The requested `Jahaan (Acoustic).flac` file was imported from Downloads; the real analysis returned a 3:34 track and 259 notes. The result confirms the UI renders actual engine output; it does not imply the pitch estimates were independently validated. See `UI_TEST_REPORT.md` for the scope and limits of verification.
