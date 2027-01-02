#!/usr/bin/env bash
# Run the Supabase security checks against a fresh local Supabase CLI stack.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
SUPABASE_VERSION="${SUPABASE_VERSION:-3.7.0}"
SUPABASE=(npx --yes "supabase@${SUPABASE_VERSION}")

FUNCTIONS_ENV="${ROOT_DIR}/supabase/functions/.env"
CREATED_FUNCTIONS_ENV=0
if [ ! -f "${FUNCTIONS_ENV}" ]; then
  printf 'PLATFORM_SMTP_ENCRYPTION_KEY=local-platform-smtp-test-key\n' > "${FUNCTIONS_ENV}"
  CREATED_FUNCTIONS_ENV=1
fi

cleanup() {
  "${SUPABASE[@]}" stop --workdir "${ROOT_DIR}" --no-backup >/dev/null 2>&1 || true
  if [ "${CREATED_FUNCTIONS_ENV}" = "1" ]; then
    rm -f "${FUNCTIONS_ENV}"
  fi
}
trap cleanup EXIT

cd "${ROOT_DIR}"

"${SUPABASE[@]}" stop --workdir "${ROOT_DIR}" --no-backup >/dev/null 2>&1 || true
"${SUPABASE[@]}" start --workdir "${ROOT_DIR}" \
  --exclude realtime,storage-api,imgproxy,postgres-meta,studio,logflare,vector,supavisor,inbucket

eval "$("${SUPABASE[@]}" status -o env --workdir "${ROOT_DIR}" 2>/dev/null | grep -E '^[A-Z_]+=')"

SUPABASE_TEST_URL="${API_URL}" \
SUPABASE_TEST_ANON_KEY="${ANON_KEY}" \
SUPABASE_TEST_SERVICE_ROLE_KEY="${SERVICE_ROLE_KEY}" \
node "${ROOT_DIR}/scripts/test_supabase_security.mjs"
