#!/usr/bin/env bash
# Resolves the build/display app version matching .github/workflows/release.yml:
# - base = max(app/pubspec.yaml semver, latest stable vX.Y.Z tag)
# - On production/main:
#     * if the commit already has an exact stable tag vX.Y.Z, reuse it (no double bump)
#     * else if pubspec <= latest stable tag, auto-increment patch of latest stable tag
#     * else use pubspec (explicit minor/major bump)
# - On preview (nightly/rc) or local builds: use base.
# Works both with a local .git checkout and in gitless/shallow Vercel builds via ls-remote.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="${APP_ROOT_DIR:-$(cd "${SCRIPT_DIR}/.." && pwd)}"
PUBSPEC_VERSION="$(bash "${SCRIPT_DIR}/read_app_version.sh" "${ROOT_DIR}/app/pubspec.yaml")"
TARGET_ENV="${VERCEL_ENV:-local}"
TARGET_BRANCH="${VERCEL_GIT_COMMIT_REF:-}"
FETCH_TAGS="${RESOLVE_VERSION_FETCH_TAGS:-1}"
REMOTE_URL="${RESOLVE_VERSION_REMOTE_URL:-https://github.com/jakej985-rgb/infernal-web.git}"

has_git=0
if git -C "${ROOT_DIR}" rev-parse --git-dir >/dev/null 2>&1; then
  has_git=1
fi

target_sha="${VERCEL_GIT_COMMIT_SHA:-}"
if [ -z "${target_sha}" ] && [ "${has_git}" = "1" ]; then
  target_sha="$(git -C "${ROOT_DIR}" rev-parse HEAD 2>/dev/null || true)"
fi

if [ "${FETCH_TAGS}" = "1" ] && [ "${has_git}" = "1" ]; then
  git -C "${ROOT_DIR}" fetch --tags --force --quiet 2>/dev/null \
    || echo "WARNING: Could not fetch git tags; falling back to local tags or remote lookup." >&2
fi

latest_tag=""
exact_tag=""

if [ "${has_git}" = "1" ]; then
  latest_tag="$(
    git -C "${ROOT_DIR}" tag -l 'v[0-9]*.[0-9]*.[0-9]*' \
      | grep -E '^v[0-9]+\.[0-9]+\.[0-9]+$' \
      | sort -V \
      | tail -1 \
      || true
  )"
  if [ -n "${target_sha}" ]; then
    exact_tag="$(
      git -C "${ROOT_DIR}" tag --points-at "${target_sha}" \
        | grep -E '^v[0-9]+\.[0-9]+\.[0-9]+$' \
        | sort -V \
        | tail -1 \
        || true
    )"
  fi
fi

# Vercel build containers may omit .git or tags; fall back to read-only ls-remote.
if [ -z "${latest_tag}" ] && [ "${FETCH_TAGS}" = "1" ]; then
  remote_tags="$(git ls-remote --tags "${REMOTE_URL}" 'refs/tags/v[0-9]*.[0-9]*.[0-9]*' 2>/dev/null || true)"
  if [ -n "${remote_tags}" ]; then
    latest_tag="$(
      printf '%s\n' "${remote_tags}" \
        | sed -E 's#^[0-9a-f]+[[:space:]]+refs/tags/##; s#\^\{\}$##' \
        | grep -E '^v[0-9]+\.[0-9]+\.[0-9]+$' \
        | sort -V \
        | tail -1 \
        || true
    )"
    if [ -n "${target_sha}" ]; then
      exact_tag="$(
        printf '%s\n' "${remote_tags}" \
          | awk -v sha="${target_sha}" '$1 == sha { sub(/^refs\/tags\//, "", $2); sub(/\^\{\}$/, "", $2); print $2 }' \
          | grep -E '^v[0-9]+\.[0-9]+\.[0-9]+$' \
          | sort -V \
          | tail -1 \
          || true
      )"
    fi
  else
    echo "WARNING: Could not read remote tags; using pubspec version ${PUBSPEC_VERSION}." >&2
  fi
fi

latest_ver="${latest_tag#v}"
is_prod=0
if [ "${TARGET_ENV}" = "production" ] || [ "${TARGET_BRANCH}" = "main" ]; then
  is_prod=1
fi

if [ "${is_prod}" = "1" ] && [ -n "${exact_tag}" ]; then
  printf '%s\n' "${exact_tag#v}"
  exit 0
fi

max_ver="${PUBSPEC_VERSION}"
if [ -n "${latest_ver}" ]; then
  max_ver="$(printf '%s\n%s\n' "${latest_ver}" "${PUBSPEC_VERSION}" | sort -V | tail -1)"
fi

if [ -n "${latest_ver}" ] && [ "${max_ver}" = "${latest_ver}" ]; then
  if [ "${is_prod}" = "1" ]; then
    IFS='.' read -r maj min pat <<< "${latest_ver}"
    printf '%s.%s.%s\n' "${maj}" "${min}" "$((pat + 1))"
  else
    printf '%s\n' "${latest_ver}"
  fi
else
  printf '%s\n' "${PUBSPEC_VERSION}"
fi
