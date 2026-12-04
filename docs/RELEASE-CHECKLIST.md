# Release checklist

## Setup window layout (the b2 display problem must not return)

The b2 Setup looked broken on real Windows at 125% and up because DPI awareness was requested after System.Windows.Forms had loaded. Guards now in place:

- `tools/gui.test.ps1` (part of `reg/final3.sh` and `repoasm/run.sh`) checks that DPI awareness is requested before the forms library loads, that scaling is done once by the wizard (no `AutoScaleMode Dpi`), and that the layout has no overlaps, clipping or hidden Back/Next buttons in **13 screen/scale combinations** (1280x720 to 3840x2160, 100% to 200%). Any Setup change must pass these.
- These tests use a model of Windows text metrics and a WinForms stub on Linux. **They are not real Windows.**

**Before every release that changes `Setup-RxOTG.ps1` or its layout code, someone must open Setup on a real Windows PC at 100%, 125% and 150% (and a small 1366x768 laptop if available) and confirm: sharp text, no overlapping or clipped labels, Back and Next always visible, page scrolls on short screens.** Record the result in the release notes. A release that skipped this must say so.

A release that does not touch the Setup layout code (for example b4, which only changed the portal protocol check) still keeps the layout tests green; the real-Windows check is repeated whenever layout code changes.

## Other real-environment checks (not covered by simulation)
Edge and QMS login, shortcut icon and the Startup shortcut, `Cipta Shortcut Desktop.bat`, QR scanning, `/tasks` sound, a real phone, and the live Worker.

## Release label (staff can see which version a facility runs)
The patient portal footer shows a small label such as `v2.0 · b5`. One source drives it: `RXOTG_RELEASE` and `RXOTG_REVISION` in `tools/assist/worker-base.mjs`. The build step puts it in the footer, `/health` (`release`, `revision`, `label`) and, via Setup, `RxOTG-Release.json` (`label`). **Raise `RXOTG_REVISION` on every rebuilt package** (b5, b6, ...; a new minor version such as 2.1 resets to b1), add the Changelog line naming the new ZIP, and name the ZIP `RxOTG-Full-Setup-<release>-<revision>-YYYYMMDD.zip`. `node --test tools/contract.test.mjs` fails if the footer, `/health`, Setup, Changelog.txt and (with `RELEASE_ZIP=<file>` set) the ZIP name disagree. The legacy `build` `1.13` is never shown.

## Every build
1. Rebuild the Worker, copy it to the package, rehash.
2. Run `node --test tools/contract.test.mjs` plus all suites and the 15-scenario parity (`reg/final3.sh`).
3. Bump the revision in the ZIP name, update the Changelog and guides.
