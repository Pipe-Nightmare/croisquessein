#!/usr/bin/env bash
# test/run.sh — Croisquessein's one check command, run the same way locally and in CI.
#
# The planning and brand checks first, then the package tests (`swift test`) and the app build
# (`xcodebuild` of the Croisquessein scheme into build/dd). The two heavy commands run through
# the maintainer's build lease when ~/.claude/scripts/build-lease.sh is executable, and plainly
# when it is not.
set -euo pipefail
cd "$(dirname "$0")/.."

# swift and xcodebuild need a full Xcode. When the selected developer directory is only the
# Command Line Tools and Xcode sits at its standard path, use that Xcode for this run.
if [[ -z "${DEVELOPER_DIR:-}" && "$(xcode-select -p 2>/dev/null || true)" == */CommandLineTools* \
      && -d /Applications/Xcode.app/Contents/Developer ]]; then
  export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi

lease="$HOME/.claude/scripts/build-lease.sh"
heavy_step() {
  if [[ -x "$lease" ]]; then
    "$lease" --reason tool --label "croisquessein test/run.sh" -- "$@"
  else
    "$@"
  fi
}

echo "== planning checks"
python3 test/check_planning.py
python3 test/check_brand.py

echo "== package tests"
# SwiftPM's older native build system copies .xcstrings files without compiling them, so the
# package bundle holds no .lproj tables and every string shows its key. Ask for the Swift Build
# engine (Xcode's, the default from Swift 6.4) wherever the toolchain offers it.
swift_test=(swift test)
if swift test --help 2>/dev/null | grep -q swiftbuild; then
  swift_test+=(--build-system swiftbuild)
fi
heavy_step "${swift_test[@]}"

echo "== app build"
heavy_step xcodebuild -quiet \
  -project App/Croisquessein.xcodeproj -scheme Croisquessein -configuration Debug \
  -destination platform=macOS -derivedDataPath build/dd \
  CODE_SIGN_IDENTITY=- build
echo "built build/dd/Build/Products/Debug/Croisquessein.app"
echo "== bundle check"
python3 test/check_brand.py --app build/dd/Build/Products/Debug/Croisquessein.app

echo "== agent bundle check"
# S-10: the background agent and its launchd property list ride inside the app, and the
# list's BundleProgram names the bundled executable. Ad-hoc signed, so this holds on CI too.
app=build/dd/Build/Products/Debug/Croisquessein.app
agent_list="$app/Contents/Library/LaunchAgents/com.pipe-nightmare.croisquessein.agent.plist"
plutil -lint "$agent_list"
program=$(plutil -extract BundleProgram raw -o - "$agent_list")
[[ -x "$app/$program" ]] || { echo "FAIL $app/$program is not an executable in the bundle"; exit 1; }
codesign --verify --deep --strict "$app"
echo "agent bundled at $program"
