# PC-to-Worker contract and change control

RxOTG has two halves that are deployed separately: the **Worker** (Cloudflare, one per clinic) and the **PC package** (Bridge, Uploader, Controller, Launcher on the pharmacy PC). Clinics may run PCs of different versions against one Worker, so only what touches the queue itself is tied to a version. Everything else is free to change.

## Version numbers

| Value | Where | Meaning |
|---|---|---|
| `build` | Worker `/health`, `/api/owner` | **Legacy marker, frozen at `1.13`.** R5 (1.13) Controllers refuse any Worker whose build is not 1.13, so changing it would stop every old PC. Nothing new reads it. |
| `release` | same | The visible version (`v2.0`). Informational. |
| `protocol` | same | The contract version (A1 below). Currently **2**. A Worker without it counts as 1. |
| `minClient` | same | The lowest PC `protocol` this Worker accepts. Currently **1**, so 1.13 PCs run silently. |
| `uiRules` | `/health` | The calling display rules version (A2 below). Currently `last-called-v6` (b8: counter card ignores QMS re-shows of an older ticket, `settleCounters`; b9: card and list share a 140 s re-show window, `effectiveCalls`, so later sightings count as recalls). |

The 2.0 Controller and Uploader carry `protocol` 2 and accept Workers from protocol 1. The Controller stops only when the Worker's protocol is below what it needs, or its own protocol is below the Worker's `minClient`. Build and release are never compared.

## What is in the contract

**A1: PC-to-Worker data (gated by `protocol`).** Owner lease (`/api/owner`, release, 60 s lease, owner token), the upload body and result codes (`UPGRADE_REQUIRED`, `OWNER_BUSY`, `INSTANCE_RETIRED`, `RETRY_SNAPSHOT`, `CLOCK_SKEW`), read-back, the meaning of the status fields, time rules (stale 90 s, clock skew), the key, and the local PC files the Controller reads.

**A2: calling display rules (gated by `uiRules` and the calling-parity suite).** `normaliseSnapshot`, `ticketState` (called, near, waiting, missed), the automatic counter and the 12 s idle rule, the last-called list, and `/health.uiRules`.

**B: free to change.** Links, carousel, games, feedback, Bantuan farmasi (assistance), `/tasks`, PIN, task log, ticket-prefix hint, the editor, Setup, posters, guides and wording. These never change a 200 response to an upload (covered by `tools/hint.test.mjs`).

## Rules

1. **New fields are optional.** A new status field must be optional and ignored by older readers. The Worker must never require a new field from an older PC and must degrade when it is absent.
2. **A1 change = raise `protocol`.** Raise `RXOTG_PROTOCOL` (and `RXOTG_MIN_CLIENT` only if old PCs must stop), run the version matrix (`reg/matrix.sh`), then re-pin.
3. **A2 change = raise `uiRules`.** Pass the 15-scenario calling parity (`reg/chain2.sh`), then re-pin.
4. **Re-pin:** `CONTRACT_UPDATE=1 node tools/contract.test.mjs`. It refuses if the matching number was not raised. `node --test tools/contract.test.mjs` fails on any unpinned change to the A1 or A2 regions, and checks that the Worker, Controller, Uploader and Setup constants agree.
5. **A PC update is needed only when the Changelog says the protocol number rose.** A release that only changes B, or the Worker alone, never requires touching the PCs.

## Deploy order

Deploy the Worker first. 1.13 PCs keep running silently; update PCs one by one afterwards. Setup still checks the portal is a 2.0 Worker before it generates a folder.
