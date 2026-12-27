#!/usr/bin/env bash
# Prints the base app version from app/pubspec.yaml (before "+build").
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
PUBSPEC="${1:-${ROOT_DIR}/app/pubspec.yaml}"

version=$(
  grep -E '^version:' "${PUBSPEC}" \
    | head -1 \
    | sed -E 's/version:[[:space:]]*//; s/\+.*//' \
    | tr -d '[:space:]' \
    || true
)
if ! [[ "${version}" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo "ERROR: Could not read app version from app/pubspec.yaml." >&2
  exit 1
fi
printf '%s\n' "${version}"
