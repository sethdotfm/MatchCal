DISCLOSURE: This was written by an LLM.

# MatchCal

A small macOS front end for ArgyllCMS. It measures one screen and calibrates another to match it.

## Build

Needs ArgyllCMS (`brew install argyll-cms`) and the Xcode Command Line Tools.

```bash
./build-app.sh
open MatchCal.app
```

## Use

The "What to do now" panel tells you what Argyll is waiting for at each step.

1. Under Reference, pick the reference screen and the sensor mode for its backlight. Click Measure reference. White x, y and cd/m² fill in. Save them as a preset to reuse them.
2. Pick the tone curve. Use gamma 2.2 to match a Mac, BT.1886 to match a broadcast reference monitor.
3. Under Target, pick the screen to calibrate, its sensor mode, and the white point method:
   - Monitor menu first, then software. The coach shows live arrows for the monitor's R, G and B gain and its brightness. The Mac's output LUT then corrects what's left. This gives the smoothest gradients.
   - Software only. The Mac's output LUT does all of the correction (dispcal `-m`).
4. Click Calibrate & profile, then Install, then Verify.
5. If the screens measure the same but look different, use Visual trim. Its sliders lower R, G or B in the Mac's output LUT live, on top of the installed profile. Save trimmed profile writes `<name>_trim.icc`, and Install trimmed applies it. A trimmed profile's recorded white point is slightly off, which is fine for small nudges. For bigger changes, calibrate again to a new target.

Output files go in `~/Documents/MatchCal`. Presets are stored in `~/Library/Application Support/MatchCal/presets.json`. The log shows every Argyll command line, so you can run any step in Terminal.

## Testing without a sensor

Set `MATCHCAL_ARGYLL_DIR` to a folder of stand-in scripts named `dispcal`, `dispwin` and so on to drive the UI.
