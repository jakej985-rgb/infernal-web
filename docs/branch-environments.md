# Branch Environments: nightly, rc, and main

This repo uses three long-lived branches:

- `nightly`: integration branch for new work and experiments.
- `rc`: release candidate branch for final testing.
- `main`: production branch.

`nightly`, `rc`, and `main` are pushed to `origin`. `nightly` is the GitHub
default branch. Branch protection is live on all three branches.

## Branch roles

| Git branch | Vercel | Supabase | Purpose |
| --- | --- | --- | --- |
| `nightly` | Preview deployment | Persistent branch `nightly` (or a separate test project) | New work and experiments |
| `rc` | Preview deployment | Persistent branch `rc` (or a separate test project) | Release candidate testing |
| `main` | Production deployment | Production project `nmrnbwnyivxktbjukspu` | Live app |

## GitHub settings (live)

The GitHub repository has these settings in place:

- Default branch: `nightly`. New pull requests target `nightly` by default.
- Protected branches: `main`, `rc`, and `nightly`.
  - Force pushes and branch deletion are blocked.
  - The rules apply to admins ("Do not allow bypassing the above settings").
  - A pull request is required before merging. Required approvals: `0`.
  - Required status checks:
    - `Flutter analyze and tests`
    - `Deno alert tests`
    - `Supabase security checks`
    - `Promotion flow`
  - "Require branches to be up to date before merging" is on for `rc` and
    `main`, and off for `nightly`.
  - "Require linear history" is off. Merge commits are allowed.

Use **Create a merge commit** for `nightly → rc` and `rc → main`. Do not squash
or rebase between these long-lived branches.

The `Promotion flow` check in `.github/workflows/ci.yml` rejects pull requests
into `main` unless the source branch is `rc`. It also rejects pull requests
into `rc` unless the source branch is `nightly`. Promotion pull requests must
come from branches in this repository. Pull requests from forks cannot promote
into `rc` or `main`.

## Promotion flow

1. Create a feature or fix branch from `nightly`. Open a pull request into
   `nightly`. Merge it after the checks pass.
2. Open a pull request from `nightly` into `rc`. Only `nightly` can open this
   pull request. Merge it with a merge commit after the checks pass.
3. After the `nightly → rc` promotion, open a pull request from `rc` back
   into `nightly`. Merge it with a merge commit after the checks pass. This
   keeps `nightly` up to date with `rc`, so the "Require branches to be up to
   date before merging" rule does not block the next `nightly → rc`
   promotion.
4. Open a pull request from `rc` into `main`. Only `rc` can open this pull
   request. Merge it with a merge commit after the checks pass.
5. After the `rc → main` promotion, bring `main` back into `nightly` and
   `rc`. First open a pull request from `main` into `nightly` and merge it
   with a merge commit after the checks pass. Then open a pull request from
   `nightly` into `rc` and merge it with a merge commit after the checks
   pass. This keeps the `main` merge commit in `nightly` and `rc`, so the
   "Require branches to be up to date before merging" rule on `main` does
   not block the next `rc → main` promotion. The `Promotion flow` check
   allows `main → nightly` and `nightly → rc`.
6. Releases are tagged automatically by `release.yml` after CI passes (see below).

Do not merge feature branches directly into `rc` or `main`.

## Build-time Supabase settings

The web app reads its Supabase URL and client key at build time. It has no
hardcoded production project. The Dart define names are:

- `SUPABASE_URL`
- `SUPABASE_PUBLISHABLE_KEY` (the older `SUPABASE_ANON_KEY` name is also accepted)

`build-vercel.sh` reads these Vercel environment variables for each branch:

- `SUPABASE_URL`
- `SUPABASE_PUBLISHABLE_KEY`, or `SUPABASE_ANON_KEY` when only the older name is set

The build stops with an error when either value is missing. It passes both
values to `flutter build web` with `--dart-define`. Use only the public
publishable or anon key. Never put the service role key or secret key in
Vercel or in the app build.

For local runs, pass the values on the command line:

```bash
cd app
flutter run -d chrome \
  --dart-define=SUPABASE_URL=https://your-project.supabase.co \
  --dart-define=SUPABASE_PUBLISHABLE_KEY=your-publishable-key
```

## Vercel setup

### Keep production on `main`

Check these Vercel project settings after the GitHub default branch changed to
`nightly`:

1. Open the project in the Vercel dashboard.
2. Go to **Settings → Environments → Production → Branch Tracking**. Some
   dashboard views show this as **Settings → Git → Production Branch**.
3. Make sure the branch is `main` itself, not the repository default branch
   and not `nightly`.
4. Select **Save** if you changed it.
5. Open **Deployments** and check the current Production deployment and the
   next push:
   - The current Production deployment must come from `main`, not `nightly`.
   - A push to `main` shows a **Production** deployment.
   - Pushes to `rc` and `nightly` show **Preview** deployments.

Changing the GitHub default branch does not move an existing Vercel project
that already tracks `main`. Vercel uses its own Branch Tracking setting.

Set variables under **Project Settings → Environment Variables**:

| Environment | Scope | Values |
| --- | --- | --- |
| Production | Production | Production Supabase URL and publishable key |
| Preview | Branch `rc` | `rc` Supabase URL and publishable key |
| Preview | Branch `nightly` | `nightly` Supabase URL and publishable key |
| Preview | All preview branches | A safe non-production Supabase URL and key |

The last row is important. It keeps previews for feature branches away from
production data. Branch-specific values override the general Preview values.

Vercel gives each branch a preview URL. To give `rc` a fixed address, add a
domain under **Domains** and assign it to the Git branch `rc`.

## Supabase setup

Supabase Branching needs the Pro plan or higher. In the Supabase dashboard:

1. Connect the GitHub repository to the production project.
2. Enable Branching and automatic branching.
3. Create a persistent branch for Git branch `rc` and one for `nightly`.
4. Set branch secrets separately for each branch. Auth secrets copied from
   production are placeholders.
5. Add test data with a seed file. New branches have no production data.
6. Copy each branch's project URL and publishable (or anon) key into the
   matching Vercel environment scope.

Supabase builds a branch database from the migrations in that Git branch.
Production gets migrations only when you merge `rc` into `main`. If you do not
use Supabase Branching, use separate Supabase projects for `rc` and `nightly`
and apply migrations to them before testing.

## Versioning and guard rules

- `release.yml` runs after CI succeeds on a push to a branch. It publishes
  `v<base>-nightly.N`, `v<base>-rc.N`, or `v<base>` (on `main`). `<base>` is
  the version in `app/pubspec.yaml`.
- Every branch requires all four checks to pass, including on `main` and `rc`.
  Nothing is tagged if CI fails.
- Phase gate: a `nightly → rc` pull request fails while any plan in
  `docs/plans/` is not `Status: complete` or has unchecked items. See
  `docs/plans/README.md`.
- Version guard: an `rc → main` pull request fails if `v<base>` already exists
  or `<base>` is lower than the latest release. Bump `app/pubspec.yaml` on
  `nightly` before promoting.
- Review comments: `rc` and `main` require all conversations to be resolved
  before merging (GitHub "Require conversation resolution"). Before resolving
  a thread, reply with what fixed it (commit or PR link) or why no change is
  needed. GitHub cannot enforce the reply, so reviewers check it.
