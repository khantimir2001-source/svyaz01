#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

export PATH="/opt/development/flutter/bin:/opt/android-sdk/cmdline-tools/latest/bin:/opt/android-sdk/platform-tools:$PATH"
export ANDROID_HOME="${ANDROID_HOME:-/opt/android-sdk}"
export ANDROID_SDK_ROOT="${ANDROID_SDK_ROOT:-$ANDROID_HOME}"
export JAVA_TOOL_OPTIONS="${JAVA_TOOL_OPTIONS:--XX:ActiveProcessorCount=2 -Djava.io.tmpdir=/root/svyaz-build/tmp}"
mkdir -p /root/svyaz-build/tmp "$ROOT/dist"

command -v flutter >/dev/null 2>&1 || { echo 'Flutter SDK не найден в /opt/development/flutter/bin'; exit 1; }
[[ -d "$ANDROID_HOME/platforms" ]] || { echo "Android SDK не найден: $ANDROID_HOME"; exit 1; }

flutter --version
flutter pub get
flutter test
SVYAZ_SERVER_URL="${SVYAZ_SERVER_URL:?Укажи адрес сервера через SVYAZ_SERVER_URL}"
flutter build apk --release --dart-define=SVYAZ_SERVER_URL="$SVYAZ_SERVER_URL"

APK="$ROOT/build/app/outputs/flutter-apk/app-release.apk"
[[ -s "$APK" ]] || { echo 'APK не найден после успешной сборки'; exit 1; }
cp "$APK" "$ROOT/dist/svyaz-1.5.0.apk"
sha256sum "$ROOT/dist/svyaz-1.5.0.apk" | tee "$ROOT/dist/svyaz-1.5.0.apk.sha256"
echo
echo "Готово: $ROOT/dist/svyaz-1.5.0.apk"
