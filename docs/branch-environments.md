# Branch Environments: nightly, rc, and main

This repo is ready for a three-branch flow. The branches and remote settings
are not created yet. Use this guide to finish the setup in GitHub, Vercel, and
Supabase.

## Branch roles

| Git branch | Vercel | Supabase | Purpose |
| --- | --- | --- | --- |
| `nightly` | Preview deployment | Persistent branch `nightly` (or a separate test project) | New work and experiments |
| `rc` | Preview deployment | Persistent branch `rc` (or a separate test project) | Release candidate testing |
| `main` | Production deployment | Production project `nmrnbwnyivxktbjukspu` | Live app |

Feature pull requests go to `nightly`. Promote with pull requests from
`nightly` to `rc`, then from `rc` to `main`. Use merge commits between these
long-lived branches. Do not squash them.

CI runs on pull requests and on pushes to `main`, `rc`, and `nightly`. The
required checks are:

- `Flutter analyze and tests`
- `Deno alert tests`
- `Supabase security checks`

Protect all three branches from force pushes and deletion. Require the CI
checks before merging into `rc` and `main`. If you make `nightly` the GitHub
default branch, set the Vercel **Production Branch** to `main` in the Vercel
project settings.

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
