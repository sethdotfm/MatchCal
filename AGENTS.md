# MatchCal

A macOS SwiftUI front end for ArgyllCMS (dispcal, dispwin, iccvcgt). Users are junior broadcast engineers and producers, so every Argyll prompt gets a plain-language explanation and a button.

## Build and test

- `./build-app.sh` builds `MatchCal.app` with `swiftc` directly. The Command Line Tools' SwiftPM is broken on the dev Mac, so there is no Package.swift. Don't add one.
- `./Tests/run-tests.sh` compiles the parser tests (`Tests/ParserTests.swift` plus the non-UI sources) and runs them. CI runs both on a macOS runner.
- `./Tests/e2e.sh` runs a full calibrate, install and check, and a grayscale check, against the stand-in tools (demo autopilot in `Demo.swift`).
- `./Tests/screenshots.sh` launches the app in demo mode, once per scene, and saves window captures to `build/shots/`.

## Demo mode, and never touching real screens from tests

- `MATCHCAL_DEMO=<scene>` seeds the UI into one state (see `Demo.swift`). It also turns off every hardware side effect: ColorSync assignment, CoreGraphics LUT writes, and real Argyll tools. In demo mode `Argyll.binDir` only uses `MATCHCAL_ARGYLL_DIR`.
- `Tests/fakeargyll/` holds stand-in `dispcal` and `dispwin` scripts. Point `MATCHCAL_ARGYLL_DIR` at it.
- Demo mode keeps its files and defaults apart from real ones (`Env.swift`).
- A real `dispcal` exit can leave the window server's cached LUT all zero, which blacks out the screen. `Model.repairBlankScreens` fixes that. Keep it on every run exit.

## Parsing Argyll output

- The coach reads dispcal's terminal output. Every regex and marker in `Coach.swift` and `Argyll.swift` comes from `strings dispcal` for Argyll 3.5. Keep them in step with it, and add a test line to `Tests/ParserTests.swift` for each new format.
- dispcal redraws live readings with bare `\r`. Iterate `unicodeScalars`: Swift folds `\r\n` into one Character.

## Style

- UI copy and code comments use ASD-STE100 Simplified Technical English: short sentences, simple approved words, active voice, one instruction per sentence. Sentence case, no em dashes.
- Show, don't tell. Prefer a badge, icon, number or layout to a sentence of explanation. Cut any hint the screen already makes clear.
- No sloppy labels or lines: align labels and controls on one grid, no stray dividers, no truncated or orphaned text. Check the screenshots before you finish UI work.
- Comments only for a reason the code can't show (an Argyll or macOS quirk, a unit, a format string source). One line. Cut the rest.
