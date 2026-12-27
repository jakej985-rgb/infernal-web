# Stage B2.17 — Phase A: Authenticated Staging Test-Identity Enablement

**Date:** 2026-12-26 (UTC)  
**Target Staging Project:** `infernal-web-preview` (`lciosyezfsmbyyxhbonn`, `us-east-2`, PostgreSQL `17.12.0.010`, `pg_net 0.20.4`)  
**Production (`nmrnbwnyivxktbjukspu`):** NOT accessed or modified.  
**Verdict:** `BLOCKED — SAFE IDENTITY PROVISIONING UNAVAILABLE`

---

## 1. Objective & Hard Boundaries

Assess supported, staging-only ways to obtain authenticated sessions for the Track C and Track E live JWT test matrix **without**:
- Changing or resetting existing staging users' passwords.
- Reading or exporting password hashes.
- Exporting or provisioning `SUPABASE_SERVICE_ROLE_KEY`.
- Triggering `/auth/v1/signup` emails (`mailer_autoconfirm = false`).
- Using customer accounts or production credentials.

---

## 2. Environment & Auth-Setting Findings

### Shell Environment Check (presence only; zero values inspected or printed)
| Variable | Present? |
|---|---|
| `SUPABASE_ACCESS_TOKEN` | `False` |
| `SUPABASE_SERVICE_ROLE_KEY` | `False` |
| `SUPABASE_ANON_KEY` | `False` |
| `SUPABASE_URL` | `False` |
| `STAGING_TEST_JWT` / `SHOP_A_ADMIN_JWT` | `False` |
| `SMTP_HOST` / `SMTP_USER` / `SMTP_PASS` | `False` |

Only `.env.example` exists locally; no `.env` credential files are present in `/home/m3tal` or the worktree.

### GoTrue Auth Configuration (from B2.6 read-only `/auth/v1/settings` check)
- `disable_signup`: `false`
- **`mailer_autoconfirm`: `false`** (not re-queried by signup; no `/auth/v1/signup` call attempted in B2.7)
- `phone_autoconfirm`: `false`

---

## 3. Existing Staging Identity Inventory (Read-Only, Masked)

Queried read-only from `public.users` left-joined to `auth.users` on `lciosyezfsmbyyxhbonn` (zero emails, zero password hashes, zero tokens exposed):

| User ID | `org_id` | Role | `is_deleted` | Email Confirmed | Has Password | Email Domain | Signed In Previously |
|---|---|---|---|---:|---:|---|---:|
| `0212b906-eb03-4e4d-b204-4e7852716c71` | `NULL` | `su` | `false` | `true` | `true` | `gmail.com` | `true` |
| `9d230f24-8e0c-437c-8a01-d8e41d891b53` | `NULL` | `su` | `false` | `true` | `true` | `infernal-staging.invalid` | `true` |
| `7a7a09d7-6996-4201-bb26-1aba7c24269f` | `staging-shop-a` | `admin` | `false` | `true` | `true` | `infernal-staging.invalid` | `true` |
| `6d257573-c649-466b-9596-64eaf5be09bb` | `staging-shop-a` | `artist` | `false` | `true` | `true` | `infernal-staging.invalid` | `true` |
| `d33ad9bf-4555-4530-a0f9-f32b42afaf4e` | `staging-shop-b` | `admin` | `false` | `true` | `true` | `infernal-staging.invalid` | `true` |
| `1faebc60-9b9f-4304-bf7d-78f2c4e4ccc7` | `staging-shop-b` | `artist` | `false` | `true` | `true` | `infernal-staging.invalid` | `true` |

All four required roles exist as dedicated `@infernal-staging.invalid` accounts, but their passwords are not held by this session and must not be reset or altered.

---

## 4. Evaluation of Approved Session Enablement Options

| Option | Safe Without Violating B2.7 Boundaries? | Available in This Session? | Notes |
|---|---|---|---|
| **Existing authorized browser session** | Yes | No (none provided) | Operator can sign into staging UI and execute Track C/E or export short-lived access tokens strictly in memory |
| **Supabase Dashboard Auth UI (manual `Auto Confirm User`)** | Yes (zero email sent; separate temp users) | No (requires operator dashboard action) | Recommended path for creating disposable test users without altering existing 6 accounts |
| **Approved invitation flow (`claim-shop-request` / invite)** | Only with approved test inbox | No (no approved inbox) | Would trigger email; out of scope until Track D/email destination approved |
| **Automated Auth Admin API (`SUPABASE_SERVICE_ROLE_KEY`)** | Prohibited to export/provision for convenience | No (`False`) | Must remain restricted |
| **Direct `/auth/v1/signup`** | **No** (`mailer_autoconfirm=false`) | N/A — prohibited | Would attempt unapproved confirmation email |
| **Reset existing staging passwords** | **No** — prohibited | N/A — prohibited | Existing 6 accounts untouched |

---

## 5. Required Operator Action to Unblock
1. Either supply short-lived staging-only access tokens (via protected in-memory channel, never committed or logged) for the existing `@infernal-staging.invalid` accounts (`staging-shop-a` `admin`, `staging-shop-a` `artist`, `staging-shop-b` `admin`, optional `su`), **or**
2. Create dedicated disposable staging identities via the Supabase Dashboard Auth UI with **Auto Confirm User** enabled (no email dispatched) and matching `public.users` rows, then provide short-lived sessions solely for Track C/E execution and clean up afterward.
3. For every supplied session, verify staging `iss`, `aud`, `exp`, `sub`, `org_id`, and `role` prior to running Track C/E.

---

## 6. Verdict

`BLOCKED — SAFE IDENTITY PROVISIONING UNAVAILABLE`
