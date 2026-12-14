# Automatic portal deploy (GitHub Actions)

Workflow: `.github/workflows/deploy-portal.yml` ("Deploy portal Worker").
Portal: `https://rxotg.farmasikksungkai.workers.dev/` (Worker `rxotg`).

## What it does

**For now it runs only by hand** (owner's decision, 8 Dec 2026): Actions > Deploy portal Worker > Run workflow.
Merging to `main` does not deploy anything. Deploy on merge stays off until the first live run has gone cleanly.

1. Checks the shipped Worker against `Sistem/Baseline.sha256.txt` (and Setup's own hash list). Any mismatch stops it.
2. Reads the portal's live `/config.json` and stops if the name is not "Farmasi KK Sungkai".
3. Builds the clinic Worker with Setup's own `Convert-Worker`, using the live name, ticket series and
   feedback link. This is the same file Setup's "Kod & Key Portal" gives you to paste by hand.
4. Reads the live Worker's compatibility date, flags and bindings from Cloudflare and keeps them as they are.
   It stops if the Worker has a binding other than the `DB` database and the `UPDATE_KEY` secret.
5. Uploads the file unchanged (wrangler `--no-bundle`; the dry run proves the upload is byte-identical).
6. Checks `/health` shows the new release and that the clinic settings in `/config.json` did not change.

It does not touch the Launcher, Bridge, Controller, Uploader, the clinic PCs, the D1 data or `UPDATE_KEY`.
Merging never deploys anything while deploy on merge is off.

Notifications: the workflow itself sends no email or message to anyone, and never contacts the Cloudflare
account. Deploy results reach only the GitHub owner (git-zars) through GitHub's own Actions notifications
(the run you started, and its summary page) and this repository's pull requests. To choose email or web for
those, use GitHub > Settings > Notifications > Actions. It only reads the public portal pages and the Worker's settings, and uploads the Worker.
Cloudflare may send its own automatic security emails to the account (for example when an API token is
created). Those come from Cloudflare's account settings, not from this workflow.

## Turning on deploy on merge (later)

After a clean manual live run, open `.github/workflows/deploy-portal.yml` and remove the `#` from the six
`push:` lines under `on:`. From then on, a merge to `main` that changes `Sistem/Baseline/RxOTG-Worker.js` (or
`Baseline.sha256.txt`) deploys automatically. Do this in its own pull request.

## One-time setup (repository secrets)

1. Cloudflare dashboard > My Profile > API Tokens > Create Token > **Create Custom Token** (narrowed in b10, audit SEC-007).
   Permissions: **Account > Workers Scripts > Edit** only. Account Resources: only the account that owns the portal.
   No zone permissions and no zone resources: the portal runs on workers.dev, so the token needs no zone.
   Create it and copy the token (shown once). If a live run ever fails with an authentication or permission
   error, add **Account > Account Settings > Read** to the same token and run again; do not go back to "All zones".
   After the new token works, delete the old "Edit Cloudflare Workers" token in Cloudflare.
2. Cloudflare dashboard > Workers & Pages: copy the **Account ID** (right-hand side of the overview page).
3. GitHub > `zar-iffs/rxotg` > Settings > Environments > **portal-kk-sungkai** (create it if it is not there):
   tick **Required reviewers** and add `git-zars`, and limit deployment branches to `main`. Every run then waits
   for your approval on the run page before it can read the secrets. Put the two secrets below in this environment
   (Environment secrets), then delete the repository-level copies.
   Until you do this, repository secrets still work and the environment is created without protection on the first run.
4. The two secrets (environment secrets as above, or repository secrets while setting up):
   - `CLOUDFLARE_API_TOKEN` = the token from step 1
   - `CLOUDFLARE_ACCOUNT_ID` = the account ID from step 2
5. First run: Actions > Deploy portal Worker > Run workflow, ref `main`, tick **dry_run**. It should finish
   green without uploading. When you are ready, run it again without dry_run. That is the first live run.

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
