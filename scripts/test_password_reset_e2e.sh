#!/usr/bin/env bash
# Run the password reset end-to-end test against a fresh local Supabase stack.
#
# Needs Node packages (npm install) and a Playwright Chromium browser
# (npx playwright install chromium). Builds the Flutter web app with the local
# Supabase URL and anon key, then sends a real reset email, opens the link in
# headless Chromium, and completes recovery and sign-in.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
APP_VERSION="$(bash "${SCRIPT_DIR}/read_app_version.sh")"
SUPABASE_VERSION="${SUPABASE_VERSION:-3.7.0}"
SUPABASE=(npx --yes "supabase@${SUPABASE_VERSION}")
FUNCTIONS_ENV="${ROOT_DIR}/supabase/functions/.env"
CREATED_FUNCTIONS_ENV=0
if [ ! -f "${FUNCTIONS_ENV}" ]; then
  printf 'ALLOWED_ORIGINS=http://localhost:3000,http://127.0.0.1:3000\n' > "${FUNCTIONS_ENV}"
  CREATED_FUNCTIONS_ENV=1
fi
SNAPSHOT_DIR="$(mktemp -d)"
SNAPSHOT_TAKEN=0

snapshot_build_files() {
  local files=()
  while IFS= read -r file; do
    if [ -f "${ROOT_DIR}/${file}" ]; then
      files+=("${file}")
    fi
  done < <(git -C "${ROOT_DIR}" ls-files \
    'app/analysis_options.yaml' \
    'app/lib/**/*.g.dart' \
    'app/lib/**/*.freezed.dart')
  if [ "${#files[@]}" -gt 0 ]; then
    tar -cf "${SNAPSHOT_DIR}/build-files.tar" -C "${ROOT_DIR}" "${files[@]}"
    SNAPSHOT_TAKEN=1
  fi
}

restore_build_files() {
  if [ "${SNAPSHOT_TAKEN}" -eq 1 ]; then
    tar -xf "${SNAPSHOT_DIR}/build-files.tar" -C "${ROOT_DIR}"
    SNAPSHOT_TAKEN=0
  fi
}

cleanup() {
  restore_build_files
  rm -rf "${SNAPSHOT_DIR}"
  "${SUPABASE[@]}" stop --workdir "${ROOT_DIR}" --no-backup >/dev/null 2>&1 || true
  if [ "${CREATED_FUNCTIONS_ENV}" = "1" ]; then
    rm -f "${FUNCTIONS_ENV}"
  fi
}
trap cleanup EXIT

if ! node -e "require.resolve('@playwright/test')" >/dev/null 2>&1; then
  echo "Run 'npm install' and 'npx playwright install chromium' first." >&2
  exit 1
fi

cd "${ROOT_DIR}"

"${SUPABASE[@]}" start --workdir "${ROOT_DIR}" \
  --exclude realtime,storage-api,imgproxy,postgres-meta,studio,logflare,vector,supavisor
"${SUPABASE[@]}" db reset --workdir "${ROOT_DIR}" --yes

STATUS_ENV="$("${SUPABASE[@]}" status -o env --workdir "${ROOT_DIR}" 2>/dev/null | grep -E '^[A-Z_]+=' || true)"

status_value() {
  local key="$1"
  printf '%s\n' "${STATUS_ENV}" \
    | grep -m1 "^${key}=" \
    | cut -d= -f2- \
    | sed -e 's/^"//' -e 's/"$//' || true
}

API_URL="$(status_value API_URL)"
ANON_KEY="$(status_value ANON_KEY)"
SERVICE_ROLE_KEY="$(status_value SERVICE_ROLE_KEY)"
MAILPIT_URL="$(status_value MAILPIT_URL)"

if [ -z "${API_URL}" ] || [ -z "${ANON_KEY}" ] || [ -z "${SERVICE_ROLE_KEY}" ] || [ -z "${MAILPIT_URL}" ]; then
  echo "Could not read local Supabase status values." >&2
  exit 1
fi

# Flutter and build_runner can refresh tracked generated files and
# analysis_options.yaml. Restore those files after the build so the test
# leaves the working tree unchanged.
snapshot_build_files
(
  cd "${ROOT_DIR}/app"
  flutter pub get
  dart run build_runner build --delete-conflicting-outputs
  flutter build web --release --no-web-resources-cdn \
    --dart-define=APP_VERSION="${APP_VERSION}" \
    --dart-define=SUPABASE_URL="${API_URL}" \
    --dart-define=SUPABASE_PUBLISHABLE_KEY="${ANON_KEY}"
)
restore_build_files

SUPABASE_TEST_URL="${API_URL}" \
SUPABASE_TEST_ANON_KEY="${ANON_KEY}" \
SUPABASE_TEST_SERVICE_ROLE_KEY="${SERVICE_ROLE_KEY}" \
MAILPIT_URL="${MAILPIT_URL}" \
PASSWORD_RESET_E2E_WEB_DIR="${ROOT_DIR}/app/build/web" \
node "${ROOT_DIR}/scripts/test_password_reset_e2e.mjs"
