#!/bin/sh
# Makes what goes on a release, in release/: the APK (retro_e72-<version>.apk) and the files of attachments/files.txt.
# The APK is built from a copy in a neutral folder: Flutter puts the build folder's path in the app, and this keeps
# your home directory out of it. It is signed with the key of android/key.properties, or, without that, the debug key.
#   sh tool/release_apk.sh
set -e
cd "$(dirname "$0")/.."
SRC=$(pwd)
V=$(sed -n 's/^version: *\([^+ ]*\).*/\1/p' pubspec.yaml)
T=$(mktemp -d /tmp/e72_release.XXXXXX)
trap 'rm -rf "$T"' EXIT
rsync -a --exclude build --exclude .dart_tool --exclude .gradle --exclude release --exclude attachments --exclude .git ./ "$T/app/"
cd "$T/app"
flutter pub get >/dev/null
flutter build apk --release --target-platform android-arm64
mkdir -p "$SRC/release"
cp build/app/outputs/flutter-apk/app-release.apk "$SRC/release/retro_e72-$V.apk"
echo "release/retro_e72-$V.apk"
[ -f android/key.properties ] || echo "::warning::signed with the debug key: not for a release"
sh "$SRC/tool/release_files.sh"
