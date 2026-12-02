# Security and privacy rules for this repository

This is a **private** repository for software used in a pharmacy. Treat everything here as if it could leak one day.

## Never commit

- **Keys and secrets**: the portal `UPDATE_KEY` (Editor key), staff PINs, Cloudflare API tokens, `wrangler` credentials, `.dev.vars`, `sim/key.txt` or any `*key*.txt`.
- **Real operating configs**: `RxOTG-Uploader.config.json`, `RxOTG-Controller.config.json`, and any file that holds `"secret"` with a real value. Only `*.config.example.json` with `REPLACE_WITH_YOUR_UPDATE_KEY` may be committed.
- **Generated Setup output**: the `Kod & Key Portal RxOTG` printout, `Cloudflare/RxOTG-Worker.txt` made for a clinic, QR posters, and the clinic's operating folder.
- **Patient or clinic data**: `Logs/` (including `Logs/Tasks` weekly CSVs), D1 exports, screenshots of live portals or `/tasks`, QMS screenshots, ticket histories.
- **Release ZIPs and built PDFs.** Publish them as release assets, not as commits.

## Before every commit

```
pwsh -File scripts/check-secrets.ps1
```

The script refuses if it finds a key-like value, a real config, a log or a ZIP. Run it, then `git status`, and read the staged file list.

## Known items to clean before the first commit

- Example addresses use the placeholder `https://NAMA-PORTAL.workers.dev/` (the example Uploader config and the Setup field hint). Never put a clinic's real portal address in committed files. The one exception is `reference/v13-R5/`, an untouched copy of the R5 package that must stay byte-identical for the regression tests; its example config shows the public patient portal address that is already printed on the QR posters.
- Test fixtures use the sample facility "KKUL" and sample tickets. They are fine to keep because they hold no real patient data.

## If a key is committed by mistake

1. Treat the key as exposed. Create a new key in Setup (step 3) and update the Cloudflare Worker secret `UPDATE_KEY`.
2. If a staff PIN was set, set a new PIN in `/editor`. This logs out every remembered device.
3. Remove the file from history (`git filter-repo` or GitHub support). Deleting it in a new commit is **not** enough.

## Reporting

Send security concerns to the repository owner directly, not through public issues.
