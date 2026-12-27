#!/bin/bash

# Exit immediately if a command exits with a non-zero status
set -e

echo "============================================="
echo "  Starting Vercel Build for Flutter Web      "
echo "============================================="

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_VERSION="$(bash "${SCRIPT_DIR}/scripts/resolve_build_version.sh")"

# 1. Check build environment
echo "Vercel environment: ${VERCEL_ENV:-local}"
echo "Git branch: ${VERCEL_GIT_COMMIT_REF:-local}"
echo "App version: ${APP_VERSION}"

trim() {
  local value="$1"
  value="${value#"${value%%[![:space:]]*}"}"
  value="${value%"${value##*[![:space:]]}"}"
  printf '%s' "$value"
}

check_key() {
  local name="$1"
  local value="$2"
  if [ -z "$value" ]; then
    return 0
  fi
  if [[ "$value" == sb_secret_* ]]; then
    echo "ERROR: $name looks like a Supabase secret key. Use the publishable or anon key." >&2
    return 1
  fi
  if [[ "$value" == *.*.* ]]; then
    local payload="${value#*.}"
    payload="${payload%%.*}"
    while [ $(( ${#payload} % 4 )) -ne 0 ]; do
      payload="${payload}="
    done
    local decoded
    if decoded=$(printf '%s' "$payload" | tr '_-' '/+' | base64 -d 2>/dev/null); then
      if printf '%s' "$decoded" | grep -Eq '"role"[[:space:]]*:[[:space:]]*"(service_role|supabase_admin)"'; then
        echo "ERROR: $name is a Supabase service role key. Use the publishable or anon key." >&2
        return 1
      fi
    fi
  fi
  return 0
}

SUPABASE_URL="$(trim "${SUPABASE_URL:-}")"
SUPABASE_PUBLISHABLE_KEY="$(trim "${SUPABASE_PUBLISHABLE_KEY:-}")"
SUPABASE_ANON_KEY="$(trim "${SUPABASE_ANON_KEY:-}")"

if [ -z "$SUPABASE_URL" ] || { [ -z "$SUPABASE_PUBLISHABLE_KEY" ] && [ -z "$SUPABASE_ANON_KEY" ]; }; then
  echo "ERROR: Supabase settings are missing for this build." >&2
  echo "Set SUPABASE_URL and SUPABASE_PUBLISHABLE_KEY (or SUPABASE_ANON_KEY) in Vercel environment variables for this branch." >&2
  exit 1
fi

if [[ ! "$SUPABASE_URL" =~ ^https://[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?)*(:[0-9]+)?(/[^[:space:]]*)?$ ]] && [[ ! "$SUPABASE_URL" =~ ^http://(localhost|127\.0\.0\.1)(:[0-9]+)?(/[^[:space:]]*)?$ ]]; then
  echo "ERROR: SUPABASE_URL must be an https URL (or local http://localhost / http://127.0.0.1)." >&2
  exit 1
fi

check_key "SUPABASE_PUBLISHABLE_KEY" "$SUPABASE_PUBLISHABLE_KEY" || exit 1
check_key "SUPABASE_ANON_KEY" "$SUPABASE_ANON_KEY" || exit 1

echo "Supabase URL: $SUPABASE_URL"
if [ -n "$SUPABASE_PUBLISHABLE_KEY" ]; then
  echo "Supabase key variable: SUPABASE_PUBLISHABLE_KEY"
else
  echo "Supabase key variable: SUPABASE_ANON_KEY"
fi

# 2. Determine Flutter path
# Pin the SDK so builds use the version the lockfile was resolved with.
FLUTTER_VERSION="${FLUTTER_VERSION:-3.47.3}"
if command -v flutter &> /dev/null; then
  echo "Using existing Flutter SDK found in PATH."
else
  FLUTTER_DIR="$HOME/flutter-sdk"
  if [ ! -d "$FLUTTER_DIR/.git" ]; then
    rm -rf "$FLUTTER_DIR"
    echo "Flutter SDK not found in environment. Cloning Flutter $FLUTTER_VERSION..."
    git clone https://github.com/flutter/flutter.git -b "$FLUTTER_VERSION" --depth 1 "$FLUTTER_DIR"
  else
    echo "Using cached Flutter SDK, switching to $FLUTTER_VERSION..."
    git -C "$FLUTTER_DIR" fetch --depth 1 origin tag "$FLUTTER_VERSION"
    git -C "$FLUTTER_DIR" checkout -f "$FLUTTER_VERSION"
  fi
  # Add Flutter to PATH
  export PATH="$PATH:$FLUTTER_DIR/bin"
fi

# 3. Verify installation
echo "Flutter version details:"
flutter --version

# 4. Enable web platform
flutter config --enable-web

# 5. Navigate to app directory and build
echo "Navigating to app directory..."
cd app

echo "Fetching packages..."
flutter pub get

echo "Running code generation (build_runner)..."
dart run build_runner build --delete-conflicting-outputs

echo "Building web bundle..."
flutter build web --release \
  --dart-define=APP_VERSION="$APP_VERSION" \
  --dart-define=SUPABASE_URL="$SUPABASE_URL" \
  --dart-define=SUPABASE_PUBLISHABLE_KEY="$SUPABASE_PUBLISHABLE_KEY" \
  --dart-define=SUPABASE_ANON_KEY="$SUPABASE_ANON_KEY"

# Keep Flutter's generated version.json aligned with the resolved release version
# (e.g. when main auto-increments patch without mutating app/pubspec.yaml).
if [ -f "build/web/version.json" ]; then
  APP_VERSION="$APP_VERSION" node -e '
    const fs = require("fs");
    const file = "build/web/version.json";
    const data = JSON.parse(fs.readFileSync(file, "utf8"));
    data.version = process.env.APP_VERSION;
    fs.writeFileSync(file, JSON.stringify(data) + "\n");
  '
fi

# 6. The Vercel project output directory is app/build/web.
# Routing is owned by vercel.json, so no Build Output API files are needed.
echo "Web bundle built at app/build/web. Vercel serves it with vercel.json routing."

echo "============================================="
echo "  Build Complete!                            "
echo "============================================="
