# Stage B2.26 — Phase A: Staging Operator Session Access Runbook

**Date:** 2026-12-26 (UTC)  
**Target Staging Project:** `infernal-web-preview` (`lciosyezfsmbyyxhbonn`, `us-east-2`)  
**Production (`nmrnbwnyivxktbjukspu`):** STRICTLY prohibited.  
**Session Readiness Verdict:** `PASS — OPERATOR SESSION PROCEDURE READY` *(note: **operator session input is still required** — live Tracks C/E remain `BLOCKED` until sessions are supplied).*

---

## 1. Verified Facts vs. External Prerequisites

- **Verified fact:** All 6 staging accounts already exist and are confirmed (`auth.users = 6`, `public.users = 6`):
  - Platform `su` (`gmail.com`)
  - Platform `su` (`infernal-staging.invalid`)
  - `staging-shop-a` `admin` (`infernal-staging.invalid`) — `7a7a09d7-6996-4201-bb26-1aba7c24269f`
  - `staging-shop-a` `artist` (`infernal-staging.invalid`) — `6d257573-c649-466b-9596-64eaf5be09bb`
  - `staging-shop-b` `admin` (`infernal-staging.invalid`) — `d33ad9bf-4555-4530-a0f9-f32b42afaf4e`
  - `staging-shop-b` `artist` (`infernal-staging.invalid`) — `1faebc60-9b9f-4304-bf7d-78f2c4e4ccc7`
- **Verified fact:** `mailer_autoconfirm = false`; do **not** run `/auth/v1/signup`, create duplicate accounts, or reset existing passwords.
- **External prerequisite:** Operator must sign in to the required 3 accounts (**Shop A `admin`**, **Shop A `artist`**, **Shop B `admin`**, plus optional **`su`**) and provide short-lived **access tokens only** via a protected channel.

---

## 2. Step-by-Step Operator Procedure

1. **Confirm staging identity first:** Verify the app/browser targets **`https://lciosyezfsmbyyxhbonn.supabase.co`** (`infernal-web-preview`), **never** `nmrnbwnyivxktbjukspu`.
2. **Authenticate one identity at a time** in an isolated incognito/private browser profile against the staging web origin (`https://infernal-web-git-nightly-m3tal-creates.vercel.app` or local `http://localhost:3000` pointed strictly at staging).
3. **Copy only the short-lived `access_token` (NOT `refresh_token`)** from the session storage key (`sb-lciosyezfsmbyyxhbonn-auth-token`) in DevTools console **without** saving screenshots or exporting browser storage. Do not share the `refresh_token`.
4. **Transmit through a protected channel** into memory or a temporary mode-`0600` tmpfs file (e.g., `/dev/shm/.b29-jwt-*`), **never** in Git, Markdown docs, chat history, `.env` files, or CLI arguments (`curl -H "Authorization: Bearer ..."` leaks to `ps`/shell history!).
5. **Run Track C & Track E** reading tokens from stdin / mode-`0600` tmpfs inside Python/Deno memory (see [stage-b2-27-track-c-e-execution-package.md](file:///home/m3tal/apps/infernal-web-private-docs/docs/stage-b2-27-track-c-e-execution-package.md)).
6. **Revoke & clean up immediately after testing:**
   - Click **Sign out** in each browser profile (revokes session server-side).
   - Overwrite with zeros and unlink any mode-`0600` tmpfs file; close incognito profiles.
   - Optionally call `revoke_user_sessions` (via approved `su`/ops path) if any token might have lingered.

---

## 3. Token Validation Utility Assessment (§6)

- **Decision:** Do **not** add a new persistent CLI token-decoding script to the repo — a custom script invites misuse with real tokens on CLI args. Instead, use the **manual offline validation procedure** below reading from stdin (never printing raw payloads, emails, tokens, or signatures; zero network calls; zero external JWT decoder websites!).
- **Manual/offline claim checks (all must pass before any Track C/E request):**
  1. `iss === "https://lciosyezfsmbyyxhbonn.supabase.co/auth/v1"`
  2. `aud === "authenticated"`
  3. `exp > now` and `(exp - now) <= 3600` (short-lived; reject long-lived tokens)
  4. `sub` matches exactly one approved staging UUID above
  5. Cross-check `sub` read-only in staging `public.users` (`org_id`, `role`, `is_deleted = false`) — **do not trust JWT metadata alone** for `org_id`/`role`!
  6. Output **only** non-sensitive status labels (e.g., `shop_a_admin: VALID ttl=3412s`).

```bash
# Example offline validator (reads token from stdin via IFS=read -rs; prints NO claims or token bytes)
python3 - <<'PY'
import base64, json, sys, time
APPROVED = {
    "7a7a09d7-6996-4201-bb26-1aba7c24269f": "shop_a_admin",
    "6d257573-c649-466b-9596-64eaf5be09bb": "shop_a_artist",
    "d33ad9bf-4555-4530-a0f9-f32b42afaf4e": "shop_b_admin",
    "9d230f24-8e0c-437c-8a01-d8e41d891b53": "staging_su",
}
tok = sys.stdin.read().strip()
parts = tok.split(".")
if len(parts) != 3:
    raise SystemExit("INVALID: malformed_jwt")
pad = "=" * (-len(parts[1]) % 4)
claims = json.loads(base64.urlsafe_b64decode(parts[1] + pad))
now = int(time.time())
ok_iss = claims.get("iss") == "https://lciosyezfsmbyyxhbonn.supabase.co/auth/v1"
ok_aud = claims.get("aud") == "authenticated"
exp = int(claims.get("exp", 0))
ok_exp = now < exp <= now + 3700
label = APPROVED.get(claims.get("sub", ""))
print(f"iss={ok_iss} aud={ok_aud} exp_ok={ok_exp} ttl_s={exp-now} identity={label or 'REJECTED'}")
if not (ok_iss and ok_aud and ok_exp and label):
    raise SystemExit(1)
PY
```

---

## 4. Required Approvals & Verdict

- **Approval needed to run Tracks C/E:** Operator supplies the short-lived staging access tokens (or executes the suite in an authorized staging browser session).
- **Verdict:**
  - Operator session procedure: **`PASS — OPERATOR SESSION PROCEDURE READY`**
  - Session availability for live tests: **`BLOCKED — OPERATOR SESSION INPUT REQUIRED`**
