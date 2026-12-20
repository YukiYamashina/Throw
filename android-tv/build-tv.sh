#!/bin/bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
TV_DIR="$ROOT_DIR/android-tv"
OUT_DIR="$ROOT_DIR/build/android-tv"
APK_OUT="$ROOT_DIR/build/throw-tv.apk"

SDK_DIR="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}"
if [[ -z "$SDK_DIR" ]]; then
  if [[ -d "/opt/homebrew/share/android-commandlinetools" ]]; then
    SDK_DIR="/opt/homebrew/share/android-commandlinetools"
  else
    SDK_DIR="$HOME/Library/Android/sdk"
  fi
fi
if [[ ! -d "$SDK_DIR" ]]; then
  echo "Android SDK not found at $SDK_DIR" >&2
  exit 1
fi

BUILD_TOOLS=$(ls -d "$SDK_DIR"/build-tools/* 2>/dev/null | sort -V | tail -n 1)
PLATFORM_JAR=$(ls "$SDK_DIR"/platforms/android-*/android.jar 2>/dev/null | sort -V | tail -n 1)

if [[ -z "${BUILD_TOOLS:-}" || -z "${PLATFORM_JAR:-}" ]]; then
  echo "Missing build-tools or platform android.jar in $SDK_DIR" >&2
  exit 1
fi

mkdir -p "$OUT_DIR/classes" "$OUT_DIR/dex" "$TV_DIR/res/drawable"

if [[ ! -f "$TV_DIR/res/drawable/tv_banner.png" || ! -f "$TV_DIR/res/drawable/ic_launcher.png" ]]; then
  swift "$ROOT_DIR/scripts/make-icon.swift" --tv "$TV_DIR/res/drawable"
fi

"$BUILD_TOOLS/aapt2" compile --dir "$TV_DIR/res" -o "$OUT_DIR/res.zip"
"$BUILD_TOOLS/aapt2" link \
  -o "$OUT_DIR/unaligned.apk" \
  -I "$PLATFORM_JAR" \
  --manifest "$TV_DIR/AndroidManifest.xml" \
  --java "$OUT_DIR/gen" \
  "$OUT_DIR/res.zip"

rm -rf "$OUT_DIR/classes" "$OUT_DIR/dex"
mkdir -p "$OUT_DIR/classes" "$OUT_DIR/dex"
javac --release 8 -cp "$PLATFORM_JAR" -d "$OUT_DIR/classes" \
  "$TV_DIR"/src/local/throwtv/*.java \
  "$OUT_DIR/gen/local/throwtv/R.java"

D8_BIN="$(command -v d8 || echo "$BUILD_TOOLS/d8")"
"$D8_BIN" --min-api 24 --lib "$PLATFORM_JAR" --output "$OUT_DIR/dex" \
  $(find "$OUT_DIR/classes" -name '*.class')

(cd "$OUT_DIR/dex" && zip -q -u "$OUT_DIR/unaligned.apk" classes.dex)

"$BUILD_TOOLS/zipalign" -f 4 "$OUT_DIR/unaligned.apk" "$OUT_DIR/aligned.apk"

KEYSTORE="$HOME/.android/debug.keystore"
mkdir -p "$HOME/.android"
if [[ ! -f "$KEYSTORE" ]]; then
  keytool -genkeypair -v -keystore "$KEYSTORE" -storepass android \
    -alias androiddebugkey -keypass android -keyalg RSA -keysize 2048 -validity 10000 \
    -dname "CN=Throw,O=Local,C=JP" >/dev/null 2>&1
fi

"$BUILD_TOOLS/apksigner" sign \
  --ks "$KEYSTORE" --ks-pass pass:android --key-pass pass:android \
  --out "$APK_OUT" "$OUT_DIR/aligned.apk"

echo "built: $APK_OUT ($(du -h "$APK_OUT" | cut -f1))"

if [[ "${1:-}" == "--install" && -n "${2:-}" ]]; then
  adb connect "$2"
  adb -s "$2" install -r "$APK_OUT"
fi
