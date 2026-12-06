#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

: "${SVYAZ_SERVER_URL:?Укажи staging URL через SVYAZ_SERVER_URL}"

if [[ "$SVYAZ_SERVER_URL" == "http://100.113.139.60:8787" ]]; then
  echo "ОШИБКА: production URL запрещён для этой сборки."
  exit 1
fi

export PATH="/opt/development/flutter/bin:/opt/android-sdk/cmdline-tools/latest/bin:/opt/android-sdk/platform-tools:$PATH"
export ANDROID_HOME="${ANDROID_HOME:-/opt/android-sdk}"
export ANDROID_SDK_ROOT="${ANDROID_SDK_ROOT:-$ANDROID_HOME}"
export JAVA_TOOL_OPTIONS="${JAVA_TOOL_OPTIONS:--XX:ActiveProcessorCount=2 -Djava.io.tmpdir=/root/svyaz-build/tmp}"

mkdir -p /root/svyaz-build/tmp "$ROOT/dist"

flutter --version
flutter pub get
flutter test
flutter build apk --release --dart-define="SVYAZ_SERVER_URL=$SVYAZ_SERVER_URL"

APK="$ROOT/build/app/outputs/flutter-apk/app-release.apk"
[[ -s "$APK" ]] || { echo "APK не найден"; exit 1; }

cp "$APK" "$ROOT/dist/svyaz-1.6.0.apk"
sha256sum "$ROOT/dist/svyaz-1.6.0.apk" | tee "$ROOT/dist/svyaz-1.6.0.apk.sha256"

echo "Готово: $ROOT/dist/svyaz-1.6.0.apk"
