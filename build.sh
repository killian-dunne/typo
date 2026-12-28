#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p .build
flags=(-target arm64-apple-macos26.0 -swift-version 5)
engine=(Sources/{Product,Model,Element,Field,Draft,KeyMap,KeyHold,Language,Languages,Spelling,Phrases,InputRun,Timing,PageContext,Engine}.swift)
case "${1:-build}" in
  build|install|update|test|samples|chat|read|iterm) source Tools/gemma.sh; bridge=(-import-objc-header "$header") ;;
esac
case "${1:-build}" in
  test)
    swiftc -swift-version 5 Sources/Analytics.swift Tests/AnalyticsTests.swift -o .build/analyticsTests
    .build/analyticsTests
    swiftc -swift-version 5 Tests/Fixture.swift -o .build/Fixture
    swiftc "${flags[@]}" "${bridge[@]}" -O "${engine[@]}" Tests/{Tests,FieldTests}.swift -o .build/tests
    export TYPING_MODEL="$PWD/$model"
    .build/tests
    .build/tests --field
    exit 0
    ;;
  samples)
    # Accuracy on 100 invented sentences with random slips.
    swiftc "${flags[@]}" "${bridge[@]}" -parse-as-library -O "${engine[@]}" Tests/SampleTests.swift -o .build/samples
    TYPING_MODEL="$PWD/$model" .build/samples "${@:2}"
    exit 0
    ;;
  chat)
    # Types into a hidden chat box from inside the box's own process.
    box=.build/electron-test
    if [[ ! -d "$box/node_modules/@tiptap" ]]; then
        npm install --prefix "$box" --no-audit --no-fund electron@44.10.1 @tiptap/core @tiptap/starter-kit esbuild
        node "$box/node_modules/electron/install.js"
    fi
    NODE_PATH="$PWD/$box/node_modules" "$box/node_modules/.bin/esbuild" Tests/chat/editor.js --bundle \
        --outfile="$box/editor-bundle.js" --log-level=error
    clang -fobjc-arc -c Tests/chat/inside.m -o .build/inside.o
    swiftc "${flags[@]}" -import-objc-header Tests/chat/inside.h -O -emit-library -parse-as-library \
        "${engine[@]}" Tests/InsideTests.swift .build/inside.o -o .build/inside.dylib
    unset ELECTRON_RUN_AS_NODE
    TYPING_MODEL="$PWD/$model" TYPING_INSIDE=1 DYLD_INSERT_LIBRARIES="$PWD/.build/inside.dylib" \
        "$box/node_modules/electron/dist/Electron.app/Contents/MacOS/Electron" Tests/chat/main.cjs \
        --background --accessible --life 1500000
    exit 0
    ;;
  live)
    clang -Wno-deprecated-declarations -c Tests/hardware.c -o .build/hardware.o
    swiftc "${flags[@]}" -import-objc-header Tests/hardware.h -parse-as-library Sources/KeyMap.swift Tests/LiveTests.swift \
        .build/hardware.o -o .build/LiveTests
    # An iPad-style chat box, like WhatsApp for Mac.
    sdk=$(xcrun --show-sdk-path) support=System/iOSSupport
    mkdir -p .build/Touch.app/Contents/MacOS
    cp Tests/touch/Info.plist .build/Touch.app/Contents/
    swiftc -target arm64-apple-ios26.0-macabi -sdk "$sdk" -Fsystem "$sdk/$support/System/Library/Frameworks" \
        -I "$sdk/$support/usr/lib/swift" -L "$sdk/$support/usr/lib/swift" Tests/touch/main.swift -o .build/Touch.app/Contents/MacOS/Touch
    codesign --force --sign - .build/Touch.app
    .build/LiveTests "${@:2}"
    exit 0
    ;;
  download)
    # A local server that drops connections and sends damaged files.
    swiftc "${flags[@]}" Sources/{Product,Model}.swift Tests/DownloadTests.swift -o .build/downloadTests
    python3 Tests/server.py .build/downloadTests
    exit 0
    ;;
  keys)
    clang -Wno-deprecated-declarations -c Tests/hardware.c -o .build/hardware.o
    swiftc "${flags[@]}" -import-objc-header Tests/hardware.h -parse-as-library Sources/KeyHold.swift Tests/HoldTests.swift \
        .build/hardware.o -o .build/holdTests
    .build/holdTests
    exit 0
    ;;
  read)
    # How each running app shows its text box. Prints lengths, never text.
    swiftc "${flags[@]}" "${bridge[@]}" -parse-as-library "${engine[@]}" Tests/ReadTests.swift -o .build/readTests
    .build/readTests
    exit 0
    ;;
  iterm)
    swiftc "${flags[@]}" "${bridge[@]}" "${engine[@]}" Tests/TerminalTests.swift -o .build/terminalTests
    .build/terminalTests
    exit 0
    ;;
  panel)
    mkdir -p .build/AppIcon.iconset
    swift Tools/Icon.swift .build/AppIcon.iconset
    swiftc "${flags[@]}" Sources/{Product,Analytics,Model,Timing,Theme,Panel,Welcome}.swift Tests/PanelTests.swift -o .build/PanelTests
    .build/PanelTests
    exit 0
    ;;
  build|install|update) ;;
  *) echo "Use ./build.sh [build|install|update|test|samples|download|chat|live|keys|read|iterm|panel]" >&2; exit 2 ;;
esac
# The name and the bundle ID live in Info.plist. NAME and ID make a separate
# copy for testing, next to an installed app.
name=${NAME:-$(plutil -extract CFBundleName raw Info.plist)}
id=${ID:-$(plutil -extract CFBundleIdentifier raw Info.plist)}
out=".build/$name.app"
rm -rf "$out"
mkdir -p "$out/Contents/"{MacOS,Resources,Library/LaunchAgents} .build/AppIcon.iconset
cp Info.plist "$out/Contents/"
for key in CFBundleName CFBundleDisplayName CFBundleExecutable; do plutil -replace $key -string "$name" "$out/Contents/Info.plist"; done
plutil -replace CFBundleIdentifier -string "$id" "$out/Contents/Info.plist"
plutil -replace NSAccessibilityUsageDescription -string "$name uses Accessibility to fix typos in the text box you type in." "$out/Contents/Info.plist"
agent="$out/Contents/Library/LaunchAgents/$id.agent.plist"
sed "s/ID/$id/; s/NAME/$name/" Agent.plist > "$agent"
plutil -lint "$out/Contents/Info.plist" "$agent"
cp Tools/Menu.svg LICENSE NOTICES.md "$out/Contents/Resources/"
swift Tools/Icon.swift .build/AppIcon.iconset
iconutil -c icns .build/AppIcon.iconset -o "$out/Contents/Resources/AppIcon.icns"
swiftc "${flags[@]}" "${bridge[@]}" -O -whole-module-optimization "${engine[@]}" \
    Sources/{App,Analytics,Background,Shortcuts,Theme,Panel,Welcome,Uninstall}.swift -o "$out/Contents/MacOS/$name"
strip -x "$out/Contents/MacOS/$name"
# macOS ties the Accessibility permission to the bundle ID and the team, so
# the permission survives an update. Without the certificate, the build gets a
# local signature, and macOS asks for the permission after every build.
# Signing with the certificate can open a Keychain prompt, so a plain build
# never uses it. Tools/release.sh sets STAMP.
team=3KPCKV7VHU identity=""
if [[ "${1:-build}" != build || -n "${STAMP:-}" ]]; then
    identity=$(security find-identity -v -p codesigning | sed -n "s/.*\"\(Developer ID Application.*($team)\)\"/\1/p" | head -1)
fi
if [[ -n "$identity" ]]; then
    codesign --force --sign "$identity" --options runtime "${STAMP:---timestamp=none}" "$out"
    codesign --verify --strict -R="identifier \"$id\" and anchor apple generic and certificate leaf[subject.OU] = \"$team\"" "$out"
else
    # See Background.swift.
    mv "$agent" "$out/Contents/Resources/agent.plist"
    rm -r "$out/Contents/Library"
    codesign --force --sign - "$out"
    echo "Signed for this Mac only. macOS asks for Accessibility again after every update."
fi
case "${1:-build}" in install|update) ;; *) exit 0 ;; esac
dest="$HOME/Applications/$name.app" folder="$HOME/Library/Application Support/$name"
if [[ -e "$dest" && "$1" == install ]]; then
    echo "$dest already exists. Use ./build.sh update to replace it." >&2; exit 1
fi
[[ -e "$dest" || "$1" == install ]] || { echo "Nothing to update at $dest. Use ./build.sh install." >&2; exit 1; }
if [[ -e "$dest" ]]; then
    # A polite request to quit. macOS restarts the app only after a crash.
    pkill -TERM -xf "(.*/)?Contents/MacOS/$name" || true
    for _ in {1..50}; do pgrep -xf "(.*/)?Contents/MacOS/$name" > /dev/null || break; sleep 0.2; done
    pgrep -xf "(.*/)?Contents/MacOS/$name" > /dev/null && { echo "$name did not quit. Quit it from the menu bar and try again." >&2; exit 1; }
    rm -rf .build/previous && mkdir .build/previous
    mv "$dest" .build/previous/
fi
# A clone shares disk space with the build's own copy of the model.
mkdir -p "$HOME/Applications" "$folder"
[[ -f "$folder/$(basename "$model")" ]] || cp -c "$model" "$folder/"
cp -cR "$out" "$dest"
codesign --verify --strict "$dest"
echo "Installed $dest"
[[ "$1" == update ]] || exit 0
if [[ -z "$identity" ]]; then
    # The old permission belongs to the old build. The switch would look on
    # and do nothing, so remove the entry.
    tccutil reset Accessibility "$id" > /dev/null || true
    echo "Turn on $name again under System Settings > Privacy & Security > Accessibility."
fi
open "$dest"
echo "The old copy is in .build/previous."
