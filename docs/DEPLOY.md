# Automatic portal deploy (GitHub Actions)

Workflow: `.github/workflows/deploy-portal.yml` ("Deploy portal Worker").
Portal: `https://rxotg.farmasikksungkai.workers.dev/` (Worker `rxotg`).

## What it does

It runs when a merge to `main` changes `package/RxOTG-Setup-v2.0/Sistem/Baseline/RxOTG-Worker.js` (or
`Baseline.sha256.txt`). You can also run it by hand: Actions > Deploy portal Worker > Run workflow.

1. Checks the shipped Worker against `Sistem/Baseline.sha256.txt` (and Setup's own hash list). Any mismatch stops it.
2. Reads the portal's live `/config.json` and stops if the name is not "Farmasi KK Sungkai".
3. Builds the clinic Worker with Setup's own `Convert-Worker`, using the live name, ticket series and
   feedback link. This is the same file Setup's "Kod & Key Portal" gives you to paste by hand.
4. Reads the live Worker's compatibility date, flags and bindings from Cloudflare and keeps them as they are.
   It stops if the Worker has a binding other than the `DB` database and the `UPDATE_KEY` secret.
5. Uploads the file unchanged (wrangler `--no-bundle`; the dry run proves the upload is byte-identical).
6. Checks `/health` shows the new release and that the clinic settings in `/config.json` did not change.

It does not touch the Launcher, Bridge, Controller, Uploader, the clinic PCs, the D1 data or `UPDATE_KEY`.
Merging this workflow on its own does not deploy anything.

## One-time setup (repository secrets)

1. Cloudflare dashboard > My Profile > API Tokens > Create Token > template **Edit Cloudflare Workers**.
   Under Account Resources choose only the account that owns the portal. Under Zone Resources choose
   "All zones from an account" for that same account. Create it and copy the token (shown once).
2. Cloudflare dashboard > Workers & Pages: copy the **Account ID** (right-hand side of the overview page).
3. GitHub > `zar-iffs/rxotg` > Settings > Secrets and variables > Actions > New repository secret:
   - `CLOUDFLARE_API_TOKEN` = the token from step 1
   - `CLOUDFLARE_ACCOUNT_ID` = the account ID from step 2
4. First run: Actions > Deploy portal Worker > Run workflow, ref `main`, tick **dry_run**. It should finish
   green without uploading. Then run it again without dry_run, or let the next Worker merge deploy.

Never put the token, the account ID or `UPDATE_KEY` in the repository, chat or screenshots.

## Rollback

- Clean way: Actions > Deploy portal Worker > Run workflow, set **ref** to the previous good commit
  (for example the commit of the previous build), leave dry_run unticked. The deploy steps always come from
  `main`, so older commits can be redeployed the same way.
- Emergency (portal broken or unreachable, the workflow stops if it cannot read the live portal):
  Cloudflare dashboard > Workers & Pages > `rxotg` > Deployments > pick the previous version > Rollback.
- Clinic PCs need nothing when rolling back between 2.0 builds (all use protocol 2).

## Using it for another clinic

Copy the workflow and change `PORTAL_URL`, `WORKER_NAME` and `EXPECTED_FACILITY` at the top.
Each clinic's Cloudflare account needs its own token and account ID (use GitHub environments for that).
