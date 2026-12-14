# Changelog

The full Malay changelog shipped to clinics is `package/RxOTG-Setup-v2.0/Sistem/Changelog.txt`. This file is the developer summary.

## 2.0 b10 (security fixes from the 14 Dec 2026 audit, not deployed)

- **SEC-001, staff PIN.** PINs must be exactly 6 digits (4-5 digit PINs set earlier are refused at login until a new one is set; the Editor shows this). A PIN locks after 20 wrong tries from any number of callers until a new PIN is set; tokens already issued keep working and the Editor key stays the fallback. Every try is written before it is checked (per-caller limit and per-PIN count), so parallel guesses cannot exceed either limit. The global "30 wrong tries in 15 minutes" cap is gone (it let anyone lock staff out).
- **SEC-003, assistance requests.** A ticket number is now required and must belong to today's live queue: called, served, or waiting at most 300 numbers ahead of the highest number seen in its series (a series not called yet today accepts its first 300 numbers). If the queue status is stale or missing the patient is sent to the counter. One open request per ticket per day (a new one is allowed once the old one is done). The per-caller limit (3 per 10 minutes) now counts before checking, so parallel posts cannot exceed it; refused tries do not extend the wait. The daily cap is now a 120-request safety ceiling.
- **SEC-005.** HTML responses (patient page, `/editor`, `/tasks`) send `Content-Security-Policy: frame-ancestors 'none'` and `X-Frame-Options: DENY`.
- **SEC-006.** "Ingat peranti" is unticked by default; staff tokens last 8 hours (was 12); Editor has "Log keluar semua peranti" (rotates the PIN version, PIN unchanged; Editor key only).
- **SEC-007.** `actions/checkout` pinned to the v4.4.0 commit; the deploy job uses the `portal-kk-sungkai` environment (add a required reviewer); DEPLOY.md now asks for a custom token with Account > Workers Scripts: Edit and no zones.
- **SEC-008.** Dev dependency `ws` 8.18.0 -> 8.23.2 (npm audit clean).
- **SEC-010.** Weekly task log CSV also neutralises values starting with tab, CR, LF or spaces before a formula character.
- Not done by owner decision: SEC-002 (accepted risk to 14 Mar 2027), SEC-004 (rejected), SEC-009 (skipped).
- No change to calling logic, Launcher, Bridge, Controller or Uploader. PCs need nothing; only the Worker is redeployed.

## 2.0 (candidate, not yet rolled out), based on v13 R5

### Setup wizard
- Redesigned as 4 steps with a progress bar and an error message under each field.
- Ticket series are automatic, so there is no field for them.
- Added an output-folder test, a cloud-sync folder warning and a printable summary.
- Sharper display: the wizard now declares DPI awareness and uses GDI text rendering. Before this, Windows stretched it on 125% and 150% screens, which made the text blurry.

### Patient portal: "Minta bantuan" (ask for help)
- New card and dialog. The options and sub-options are facility specific and edited in `/editor` (up to 12 options, 12 sub-options each, 80 characters).
- Default list, in order:
  1. MyUbat (ambil ubat tanpa menunggu): Ubat Melalui Pos, Farmasi Pandu Lalu, Lokar Ubat
  2. Pertanyaan ubat
  3. Semakan ubat
  4. Semakan peranti ubat: Pen insulin, Inhaler (pam), Lain-lain
  5. Kaunseling ubat
  6. Kaunseling peranti ubat: Pen insulin, Inhaler (pam), Lain-lain
  7. Pertanyaan am dan lain-lain
- **No phone number is collected (PDPA).** The field is gone from the form, the notice asks patients not to enter a phone number, the Worker ignores and never stores a phone value (even from an old cached page), and `/tasks` shows no number or call link. Numbers held by earlier 2.0 builds are erased when the new Worker loads. Staff ask for a number in person if needed. The dialog and success screen now say "Staf akan memanggil nombor tiket atau nama anda" instead of promising to contact the patient. The Worker must be redeployed to Cloudflare; the operating folder is unchanged.
- The reference code is the Malaysian date plus a running number that restarts daily, for example `261202-01`.
- Data is stored in D1. Finished requests are deleted after 24 hours and all requests after 7 days. Limits: 3 requests per 10 minutes per caller and 40 per day. A honeypot field catches bots.

- **Editor order matches the portal.** `/editor` now lists BANTUAN FARMASI first (a main section), then CAROUSEL, PAUTAN and Maklum balas, the same order patients see.
- **MyUbat.** The first option is now "MyUbat (ambil ubat tanpa menunggu)" (was "Perkhidmatan Nilai Tambah Farmasi"). The id `vas` and the sub-options are unchanged; a saved list or request still carrying the old wording is shown as MyUbat.

- **Lenient version contract (replaces the earlier "build 2.0 everywhere").** `build` is a frozen legacy marker `1.13` (1.13 launchers refuse any other value); `release` is `v2.0`. New `protocol` (2) and `minClient` (1) in `/health` and `/api/owner`; the 2.0 Controller and Uploader gate only on these. A Worker without `protocol` counts as 1. 1.13 PCs run silently against the 2.0 Worker, and a 2.0 PC runs against a 1.13 Worker. Only the queue contract (A1) and calling rules (A2) are versioned and pinned by `tools/contract.test.mjs`; extras are free to change. See docs/CONTRACT.md. A PC update is needed only when a release says the protocol number rose.

- **Release file name.** ZIPs are named `RxOTG-Full-Setup-v2.0-bN-YYYYMMDD.zip` (version, revision counter, build date); the counter goes up on every rebuild. The first build with this name was `RxOTG-Full-Setup-v2.0-b2-20261204.zip` (b2). It replaces the old `RxOTG-Full-Setup-v2.0-20261126.zip`.

- **Setup window layout fix (real Windows 11, 125% and up).** DPI awareness was requested after System.Windows.Forms had loaded, so .NET stayed at 96 DPI: the layout was not scaled while fonts grew (clipped labels, boxes over labels). DPI is now requested first, the scale is read from Windows, and the whole layout is multiplied once. The window is also fitted to the screen: on short screens or high scaling the page area scrolls and Kembali / Seterusnya stay visible. Layout only.
- **Portal footer shows the release label.** The patient footer said `v1.13` (a hardcoded legacy value); it now shows `v2.0 · b5`, driven from one source (`RXOTG_RELEASE` + `RXOTG_REVISION`) that also feeds `/health`, `RxOTG-Release.json` and is checked against the Changelog and ZIP name by `tools/contract.test.mjs`. Revision rises on every rebuild. No calling logic change; legacy `build` stays 1.13.
- **Editor (b6).** `+ Carousel` and `+ Bahagian pautan` moved to the right end of the CAROUSEL and PAUTAN header rows. Bantuan farmasi is one card titled BANTUAN FARMASI (small line "Butang Minta bantuan di portal pesakit") with an iPhone-style Aktif / Tidak aktif switch; the separate heading is gone. Pratonton shows the Bantuan farmasi card at the top as patients see it (button not clickable; dimmed with a note when off). Grammar: "Apabila diaktifkan… Apabila dinyahaktifkan…". Editor and Pratonton only; no calling logic change. Worker-only redeploy.
- **Editor (b7).** BANTUAN FARMASI is now a blue heading above its card, like CAROUSEL and PAUTAN; the card itself reads Butang "Minta bantuan" with the Aktif switch beside it. "Buang PIN" only appears when a staff PIN is set. After connecting, the "Sambung portal" button shows a green "✓ Bersambung" state instead of a faded grey button that looked like an error; it returns to "Sambung portal" after Putus sambungan. Editor only; no calling logic change. Worker-only redeploy; PC files unchanged from b6.
- **Counter card ignores QMS re-shows (b8).** Live data on 8 Dec showed QMS putting an already-called ticket back on a counter about 122 s after its call, with no new Served List record (the Bridge records it as `observed`). The counter card then went back to the older number (2082 after 2083) while the last-called list correctly kept 2083. New `settleCounters` in `queue.js`, applied by `app.js` after `normaliseSnapshot`: if the ticket a counter shows has a QMS call record there and another ticket has a newer QMS call record at the same counter, the card shows that newer call (no time limit, same idea as the list). Unchanged: QMS-recorded recalls, a recall of the counter's latest ticket, tickets never confirmed at that counter, and new calls seen before QMS records them. Browser only (`uiRules` `last-called-v5`); `normaliseSnapshot`, the Bridge, Uploader, Controller and Launcher are untouched, so PCs need no update. Tests: `tools/settle.test.mjs` (10), chain steps 16 to 23.
- **140-second re-show window, card and list (b9).** A ticket seen again by the PC only (no new QMS call record) is the same call when it falls from 60 s before to 140 s after an earlier call of that ticket at that counter; any other sighting is a recall and shows on the card and in the last-called list. Live re-shows on 8 Dec were 121.6 to 122.7 s after the call. Before b9 the list dropped every PC-only sighting of a ticket QMS had already called at that counter, so a recall typed with QMS's random function (no Served List record) never appeared. Shared rule `effectiveCalls` in `/queue.js`; `callsForDisplay` and `settleCounters` use it. `uiRules` `last-called-v6`. Bridge, Controller, Launcher, Uploader unchanged.
- **Release file name:** this build is `RxOTG-Full-Setup-v2.0-b9-20261208.zip` (b9).

### Staff page `/tasks`
- Lists requests with ticket status read from the QMS feed (read only, no calling from the page).
- Ambil, Selesai, Lepaskan and Buka semula buttons, with an optional staff remark before Selesai.
- Card text lines up whether or not the request has a ticket number.
- Sound repeats every 45 seconds while a request is still Baharu.
- Staff sign in with the **staff PIN** (4 to 6 digits, set in `/editor`, stored salted and hashed). The device is remembered for 12 hours, and that token only opens `/tasks`. Five wrong PINs lock that caller out for 15 minutes. The Editor key still works.

### Ticket entry hint
- Letters and symbols get a clear error.
- A soft hint appears for an unusual length once 30 numbers have been learnt. It never blocks the patient.

### Weekly task log (optional, separate tool)
- `Sistem/Tambahan/RxOTG-TaskLog.ps1` saves `/tasks` history to `Logs\Tasks\Tugasan-minggu-YYYY-MM-DD.csv` and keeps the newest 4 weeks.
- It never writes patient names or patient notes.
- Setup copies it into the operating folder, and "Cipta pintasan desktop" (`Cipta Shortcut Desktop.bat`) also installs a Windows Startup shortcut. The log then starts hidden at every login and checks every 30 minutes, even if RxOTG is closed or force-closed. With no requests it writes nothing. Staff never open an extra launcher. `Pasang-`/`Buang-Log-Tugasan-Automatik.bat` stay in `Tambahan` as a fallback for older folders.

### Accepted audit fixes
- F-04 clock check, F-05 upload limit 10000, F-06 housekeeping and log throttle, F-08 accept any 4 to 6 digit ticket, F-09 orphan stop, F-10 icon allowlist, F-11, F-12 constant-time key compare.

### Unchanged by design
- The calling logic, Bridge, Launcher, Controller and Uploader. A regression chain shows all 15 calling scenarios identical to v13 R5.
