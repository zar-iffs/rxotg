# Repository layout

```
README.md, SECURITY.md, CHANGELOG.md, LICENSE (All rights reserved), .gitignore, .gitattributes, package.json
package/RxOTG-Setup-v2.0/      exactly what the clinic ZIP contains (Setup checks the PDF guides are present)
    01 - START SETUP.bat
    Sistem/  Setup-RxOTG.ps1, Launch-Setup.ps1, Portal-Key.ps1, RxOTG-Shortcut.ps1, AdditionalPosters.ps1, Assets/,
             Baseline/ (Bridge, Controller, Uploader, Worker, Uploader config example, Start-RxOTG-Controller.bat),
             Tambahan/ (weekly task log), Changelog.txt, Verifikasi-v2.0.txt, SHA256SUMS.txt, Baseline.sha256.txt
reference/v13-R5/              the v13 R5 package, used for the calling-parity comparison
tools/assist/                  Minta bantuan, /tasks, PIN and ticket-hint sources, plus worker-base.mjs (the Worker they are added to)
tools/build-assist.py          builds tools/worker-v2.mjs, which must equal package/.../Baseline/RxOTG-Worker.js
tools/rehash.py                refreshes the hashes in Setup-RxOTG.ps1, Baseline.sha256.txt and SHA256SUMS.txt
tools/*.test.mjs, *-ui.cjs     Worker unit tests and Chromium (Playwright) page tests
tools/*.test.ps1, *.ps1, .cs   Setup wizard, folder, Setup, Controller and task-log tests with a PS 5.1 adapter and a WinForms stub
reg/                           test runners: final3.sh (everything), chain2.sh + stack.sh + drive.mjs (calling parity with R5)
reg/fixture/                   dummy test clinic "KKMU" (portal.test) and the R5 calling results; no key (written at run time)
guides/                        build_editor_guide.py, build_setup_guide.py (PDF guides; need reportlab)
scripts/check-secrets.ps1      run before every commit; must print OK
docs/                          this file, SCOPE.md and DEPLOY.md (automatic portal deploy)
.github/workflows/deploy-portal.yml, tools/deploy/   deploys the approved Worker to the live portal (see docs/DEPLOY.md)
```

## Building and testing (Linux simulation)

Needs Node 22, Python 3 (with reportlab and pypdf for the guides), PowerShell 7.4 and 7.5, and Chromium. Run `npm install` once (ws, pngjs, jsqr, Playwright), then `npx playwright install chromium`.

```
PWSH=/path/to/pwsh7.5 PWSH_BRIDGE=/path/to/pwsh7.4 reg/final3.sh   # results in reg/final3.out
```

`final3.sh` rebuilds the Worker from `tools/assist` and checks it equals the shipped one, creates a throwaway local key in `sim/key.txt` (ignored by git), then runs every suite and the 15-scenario calling-parity chain against R5. Release steps after a change:

1. `python3 tools/build-assist.py tools/worker-v2.mjs`, copy it to `package/RxOTG-Setup-v2.0/Sistem/Baseline/RxOTG-Worker.js`.
2. `python3 -I tools/rehash.py "$PWD/package/RxOTG-Setup-v2.0"`.
3. `reg/final3.sh` must show 0 fail and `identical 15 of 15`.
4. Rebuild the guides into `package/RxOTG-Setup-v2.0/` if wording changed, rehash, zip the package, and attach it to a GitHub Release with its SHA-256.

These are simulations only. Real Windows, Edge, QMS and Cloudflare checks are still needed before rollout.

## Must stay out (enforced by .gitignore and scripts/check-secrets.ps1)

- `sim/` (local simulation, including `sim/key.txt`), real `*.config.json`, `Logs/`, `*.csv`
- Clinic Setup output (`out/RxOTG-*`, `Cloudflare/RxOTG-Worker.txt`, `Kod & Key` printouts, QR posters)
- Release ZIPs, and PDFs outside `package/` and `reference/`. Attach release ZIPs to a GitHub Release instead.

## First push checklist

1. Run `pwsh -File scripts/check-secrets.ps1`. It must print `OK`.
2. Create the repo `zar-iffs/rxotg` as **private**, push `main`, and protect `main` (no force pushes).
3. Upload the release ZIP and its SHA-256 as a GitHub Release named `v2.0`.
