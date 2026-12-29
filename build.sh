#!/bin/sh
set -eu
cd "$(dirname "$0")"
mkdir -p build/cache
export CLANG_MODULE_CACHE_PATH="$PWD/build/cache"
sdk=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk
if [ ! -d "$sdk" ]; then sdk=$(xcrun --show-sdk-path); fi
compile() {
    swiftc -sdk "$sdk" -target arm64-apple-macosx14.0 -warnings-as-errors "$@"
}
compile Sources/Sync.swift Sources/Probe.swift Sources/Diagnostic.swift -o build/diagnostic
compile Sources/Stop.swift -o build/stop
compile Sources/Sync.swift Sources/SyncLoop.swift Sources/Slack.swift Sources/Probe.swift Tests/Tests.swift Tests/LoopTests.swift -o build/tests
build/tests
app=build/SlackMusic.app
mkdir -p "$app/Contents/MacOS"
plutil -lint Info.plist
cp Info.plist "$app/Contents/"
compile Sources/SyncLoop.swift Sources/App.swift Sources/Probe.swift Sources/Sync.swift Sources/Slack.swift -o "$app/Contents/MacOS/SlackMusic"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
