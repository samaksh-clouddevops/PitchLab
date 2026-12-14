# PitchLab UX architecture

## Workspace model

PitchLab uses one focused window with a native segmented workspace switcher in the toolbar: Home, Songs, Practice, Progress, and Vocal Profile. Practice is the primary work surface; switching destinations does not keep a browser-like navigation rail beside the timeline. Import is available through the toolbar and Command-O. Listen appears in the toolbar while Practice is active and a song is loaded.

## Core flows

1. Home or Songs → Import audio → local Python analysis → Practice.
2. Practice → Listen → sing while viewing analyzed notes and live pitch → Evaluate Take.
3. Progress → inspect the current evaluated result.
4. Vocal Profile → calibrate or review the saved profile.

## State and limits

Imported analysis and evaluated results currently live in memory. Closing the app clears them. The current implementation does not include reference playback, saved audio takes, phrase looping, lesson completion, or historical aggregate charts. UI labels and empty states describe these capabilities accurately.
