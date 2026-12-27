#!/bin/bash
# Builds a disk image that opens on any Mac without a warning. Publishes nothing.
#
# Once, before the first release, save the Apple login in the keychain:
#   xcrun notarytool store-credentials typo --team-id 3KPCKV7VHU
#
# Tools/release.sh        builds, signs, sends to Apple and packs
# Tools/release.sh draft  skips Apple, for a look at the disk image
set -euo pipefail
cd "$(dirname "$0")/.."
profile=${PROFILE:-typo}
name=${NAME:-$(plutil -extract CFBundleName raw Info.plist)}
version=$(plutil -extract CFBundleShortVersionString raw Info.plist)
app=".build/$name.app" out=".build/release" dmg=".build/release/$name-$version.dmg"
if [[ "${1:-}" != draft ]]; then
    xcrun notarytool history --keychain-profile "$profile" > /dev/null || { echo "Save the Apple login first. The command is at the top of this script." >&2; exit 1; }
fi
STAMP=--timestamp ./build.sh build
codesign -d --entitlements - "$app" 2>&1 | grep -q get-task-allow && { echo "Debug build" >&2; exit 1; }
if strings -a "$app/Contents/MacOS/$name" | grep -q "$HOME"; then echo "The app names a folder on this Mac." >&2; exit 1; fi
# Every Apple chip from the M1 up runs these instructions.
if otool -tv "$app/Contents/MacOS/$name" | awk '{print $2}' | grep -qE '^(smmla|ummla|usmmla|bfmmla|bfdot|fmopa|smopa|smstart|rdsvl|ptrue|whilelo)$'; then
    echo "The app has instructions that an M1 does not have." >&2; exit 1
fi
mkdir -p "$out"

send() {
    xcrun notarytool submit "$1" --keychain-profile "$profile" --wait --output-format json | tee "$out/answer.json"
    [[ "$(plutil -extract status raw "$out/answer.json")" == Accepted ]] && return
    xcrun notarytool log "$(plutil -extract id raw "$out/answer.json")" --keychain-profile "$profile" >&2
    exit 1
}
if [[ "${1:-}" != draft ]]; then
    ditto -c -k --keepParent "$app" "$out/$name.zip"
    send "$out/$name.zip"
    xcrun stapler staple "$app"
    rm "$out/$name.zip"
fi
swift Tools/Background.swift "$out"
tiffutil -cathidpicheck "$out/background.png" "$out/background@2x.png" -out "$out/background.tiff"
rm -f "$dmg"
uvx --from dmgbuild==1.6.5 dmgbuild -s Tools/dmg.py -D app="$app" -D background="$out/background.tiff" "$name" "$dmg"
codesign --force --timestamp --sign "$(codesign -dvv "$app" 2>&1 | sed -n 's/^Authority=\(Developer ID Application.*\)/\1/p')" "$dmg"
if [[ "${1:-}" != draft ]]; then
    send "$dmg"
    xcrun stapler staple "$dmg"
    spctl --assess --type open --context context:primary-signature --verbose "$dmg"
    spctl --assess --type execute --verbose "$app"
fi
(cd "$out" && shasum -a 256 "$(basename "$dmg")" | tee "$(basename "$dmg").sha256")
echo "Ready: $dmg"
