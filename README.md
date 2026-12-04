# RxOTG

RxOTG is a patient queue portal for a pharmacy. It reads ticket calls from the clinic's QMS (read only) and shows them on a public web page that patients open by QR code. It also hosts short health-content links, a feedback link, and a "Minta bantuan" (ask for help) request that pharmacy staff handle on a private `/tasks` page.

*Ringkasan: RxOTG memaparkan nombor giliran farmasi kepada pesakit melalui portal web, dan membolehkan pesakit meminta bantuan farmasi yang diurus staf di halaman /tasks.*

> **Private repository.** It contains deployment tooling for a healthcare setting. Read [SECURITY.md](SECURITY.md) before your first commit.

## How it fits together

```
QMS (Edge, read only) --> Bridge --> Controller --> Uploader --HTTPS--> Cloudflare Worker + D1 --> patient portal (/)
                                                                                         \--> /editor (content, Editor key)
                                                                                         \--> /tasks  (staff, PIN or Editor key)
```

| Part | Runs on | What it does |
|---|---|---|
| Setup wizard (`package/.../Setup-RxOTG.ps1`) | Windows PowerShell 5.1 | 4-step wizard. It creates the operating folder, the shortcut, the Worker file and the QR poster. |
| Bridge, Controller, Uploader, Launcher (`package/.../Sistem/Baseline`) | Windows PowerShell 5.1 | Read the QMS screen through Edge, detect calls and upload them. **The calling logic is frozen; see [docs/SCOPE.md](docs/SCOPE.md).** |
| Cloudflare Worker (`tools/assist/`, shipped as `package/.../Baseline/RxOTG-Worker.js`) | Cloudflare Workers (free plan) + D1 | Patient portal, `/editor`, `/tasks`, assistance requests, ticket hint. |
| Weekly task log (`package/.../Sistem/Tambahan`) | Windows PowerShell 5.1 | Separate tool. Setup copies it into the operating folder, and the "Cipta pintasan desktop" step installs a Windows Startup shortcut, so it runs hidden every 30 minutes with no extra launcher. The `.bat` files in `Tambahan` are only a fallback for older folders. Saves `/tasks` history to `Logs\Tasks` as one CSV per week and keeps 4 weeks. No patient name or note. |
| Guides (`guides/`) | Python + ReportLab | Builds the two PDF guides shipped in the ZIP. |

## Requirements

- **QMS: RxOTG has only been tested with the QMS system made by GMS, in government clinic settings.** Other QMS products have not been tested and may not work.
- Pharmacy PC: Windows 10 or 11 with Windows PowerShell 5.1, Microsoft Edge and Windows Script Host, with access to the clinic's internal QMS and to the internet over HTTPS.
- A Cloudflare account (free plan) for the Worker and its D1 database.

## Repository layout

Before releasing, follow [docs/RELEASE-CHECKLIST.md](docs/RELEASE-CHECKLIST.md) (it includes the real-Windows Setup layout check).

See [docs/REPO-LAYOUT.md](docs/REPO-LAYOUT.md) for what goes where and what must never be committed.

## Building a release

1. Build the Worker: `python3 tools/build-assist.py tools/worker-v2.mjs`.
2. Copy it to `package/RxOTG-Setup-v2.0/Sistem/Baseline/RxOTG-Worker.js` and refresh the hash lists with `python3 -I tools/rehash.py "$PWD/package/RxOTG-Setup-v2.0"`.
3. Build the guides: `python3 guides/build_editor_guide.py <out.pdf>` and `python3 guides/build_setup_guide.py <out.pdf>`.
4. Write the PDFs into `package/RxOTG-Setup-v2.0/`, rehash again, zip the folder and attach it to a GitHub Release with its SHA-256.

## Tests

One command runs everything (Linux simulation):

```
PWSH=/path/to/pwsh7.5 PWSH_BRIDGE=/path/to/pwsh7.4 reg/final3.sh   # results in reg/final3.out
```

| Suite | Notes |
|---|---|
| Worker rebuild | The Worker built from `tools/assist` must be byte-identical to the shipped one. |
| Worker unit tests (`tools/*.test.mjs`) | Real Worker code; D1 simulated with `node:sqlite` (Node 22+). |
| Browser checks (`tools/*-ui.cjs`) | Playwright Chromium against the Worker that Setup generates. |
| Setup wizard, folders, Setup (`tools/*.test.ps1`) | PowerShell 7 on Linux with a PS 5.1 adapter and a WinForms stub. It is not real Windows. |
| Weekly task log (`reg/tasklog.sh`) | Includes the Startup-shortcut install and removal (WScript.Shell is faked). |
| Calling parity vs v13 R5 (`reg/chain2.sh`) | 15 scenarios: simulated QMS, real Bridge, real Uploader, Worker. |

These are simulations. Before rollout, check on a real pharmacy PC: Edge and QMS login, the shortcut icon, QR scanning, sound on `/tasks`, and a real phone.

## Versions

The product name is **RxOTG 2.0** (`release` `v2.0`). `build` stays `1.13` as a hidden legacy marker so 1.13 PCs keep running silently; compatibility is decided by `protocol` and `minClient` only. Worker and PC package can be deployed in any order and PCs updated one by one. See [docs/CONTRACT.md](docs/CONTRACT.md) and [CHANGELOG.md](CHANGELOG.md).

## Licence

All rights reserved. See [LICENSE](LICENSE). The repository is private.
