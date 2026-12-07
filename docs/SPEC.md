# Studio build spec

Goal: an app junior broadcast engineers can use at the studio to calibrate workstation monitors to the same standard as the Sony PVM/BVM reference monitors.

1. Standard targets first. Built-in, read-only presets (Rec.709/BT.1886 D65 100 cd/m², sRGB D65 80 and 120, Mac gamma 2.2 D65 120, and a few more). Measuring another screen stays available as the alternative.
2. User presets can be saved, renamed, deleted, exported and imported as JSON, so one engineer's set can be shared across studio Macs.
3. A profile library lists the profiles MatchCal made, with display, date, target and installed state. Install, revert a display to its factory profile, reveal in Finder, and move to Trash.
4. Verification: a quick white check (dispcal -r) and a grayscale check (dispcal -z) with pass/fail against the target. Results go into a history that exports to CSV.
5. Optional colorimeter correction matrix (.ccmx, dispcal -X) per display.
6. The app remembers sensor mode and settings per display.
7. A clearer UI: a step-by-step flow, the coach front and centre, the raw Argyll log tucked away.
8. Demo mode and stand-in tools so the UI can be tested and screenshotted without a sensor and without touching real screens.
9. CI builds the app and runs the parser tests. The app builds as a universal binary for Intel and Apple silicon studio Macs.
