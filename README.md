DISCLOSURE: This was written by an LLM.

# MatchCal

A macOS app that calibrates monitors to a broadcast standard with a Datacolor SpyderX and [ArgyllCMS](https://www.argyllcms.com). It shows each step on screen, so you do not need Terminal or color science.

## Install on a studio Mac

1. Install ArgyllCMS:

   ```bash
   brew install argyll-cms
   ```

2. Get `MatchCal.zip` from the latest [build run](https://github.com/sethdotfm/MatchCal/actions) (Artifacts), or build it yourself (below). It runs on Apple silicon and Intel Macs with macOS 14 or later.
3. The app is not notarized. The first time, right-click MatchCal.app and select Open. Or remove the quarantine flag:

   ```bash
   xattr -dr com.apple.quarantine MatchCal.app
   ```

## Calibrate a monitor

1. Select the monitor in the sidebar.
2. Select a target. Rec.709 broadcast (D65, 100 nits, BT.1886) agrees with Sony BVM and PVM reference monitors in Rec.709 mode.
3. Click Calibrate. Complete the checklist. Follow the steps: cover the sensor, put it on the screen, adjust brightness and white with the monitor buttons, then wait for the measurement.
4. Click Install and check. The result is Pass, Usable or Fail.

| Result | White color error (ΔE2000) | Brightness |
| --- | --- | --- |
| Pass | less than 2 | within 5% |
| Usable | less than 4 | within 10% |
| Fail | more | more |

The grayscale check measures a ramp from black to white. Pass: average error less than 1, maximum less than 2.

## Keep monitors in line

- Check history keeps every result. Export CSV keeps a record for each room.
- A monitor shows Check due 30 days after its last check.
- Targets › Export saves your own targets as a file. Import it on the other studio Macs.
- Profiles lists every profile, the monitor and target it was made for, and where it is in use. Revert to factory is on the monitor page.

## Sensor accuracy

A colorimeter reads some screen types better than others. Set the screen type (Advanced) to the monitor's backlight. The sensor misreads the MacBook Pro XDR screen in all modes, so do not measure it as a reference: use a standard target. For the best result on one monitor model, add a correction file (.ccmx) in Advanced.

## Files

- Profiles: `~/Documents/MatchCal`. Each `.icc` has a `.json` with the monitor, target and date.
- Targets, monitor settings, history and correction files: `~/Library/Application Support/MatchCal`.

## Limits

- Settings follow the monitor name. Two monitors of the same model show as "Name" and "Name (2)" by connection order. If you swap their cables, swap their settings.
- If a screen goes black or gray after a run, select Screens › Fix a Black or Gray Screen (Shift-Command-R).

## Build and test

```bash
./build-app.sh
```

```bash
Tests/run-tests.sh
```

```bash
Tests/e2e.sh
```

```bash
Tests/screenshots.sh
```

`ARCHS=arm64 ./build-app.sh` builds faster for one Mac. The end-to-end test and the screenshots run in demo mode against stand-in Argyll tools, so they do not change any screen. See AGENTS.md.
