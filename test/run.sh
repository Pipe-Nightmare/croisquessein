#!/usr/bin/env bash
# test/run.sh — Croisquessein's one check command, run the same way locally and in CI.
#
# The planning and brand checks first, then the package tests (`swift test`) and the app builds
# (`xcodebuild` of the Croisquessein scheme into build/dd). The heavy commands run through
# the maintainer's build lease when ~/.claude/scripts/build-lease.sh is executable, and plainly
# when it is not.
#
# `--docs-only` runs the planning and brand checks and stops: CI uses it, on Linux, for a change
# test/docs_only.py classes as documentation. It needs only Python 3, no Xcode.
set -euo pipefail
cd "$(dirname "$0")/.."

docs_only=false
if [[ "${1:-}" == "--docs-only" ]]; then
  docs_only=true
elif [[ $# -gt 0 ]]; then
  echo "usage: test/run.sh [--docs-only]" >&2
  exit 2
fi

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
python3 test/docs_only.py --self-test

if [[ "$docs_only" == true ]]; then
  echo "docs only: package tests and app build skipped"
  exit 0
fi

echo "== package tests"
# SwiftPM's older native build system copies .xcstrings files without compiling them, so the
# package bundle holds no .lproj tables and every string shows its key. Ask for the Swift Build
# engine (Xcode's, the default from Swift 6.4) wherever the toolchain offers it.
swift_test=(swift test)
if swift test --help 2>/dev/null | grep -q swiftbuild; then
  swift_test+=(--build-system swiftbuild)
fi
# Swift Testing otherwise starts hundreds of cases together. Bound the simultaneous
# Git and CLI fixtures so they can finish within their individual time limits.
SWT_EXPERIMENTAL_MAXIMUM_PARALLELIZATION_WIDTH=4 heavy_step "${swift_test[@]}"

echo "== app build"
# B-28: an ad-hoc signature changes with every build, so macOS treats each build as a new app
# and asks again for file and keychain access. When the keychain holds a valid Apple
# Development identity, sign the Mac app and agent with it: the team comes from that
# certificate, so the designated requirement stays the same from build to build. Otherwise,
# as on CI, sign ad-hoc. CROISQUESSEIN_SIGNING=adhoc forces ad-hoc; CROISQUESSEIN_TEAM picks
# one team when the keychain holds several.
signing_team() {
  local name pem
  while IFS= read -r name; do
    pem=$(security find-certificate -c "$name" -p 2>/dev/null) || continue
    openssl x509 -noout -subject <<<"$pem" 2>/dev/null |
      sed -nE 's/.*OU ?= ?([A-Z0-9]{10}).*/\1/p'
  done < <(security find-identity -v -p codesigning 2>/dev/null |
    sed -nE 's/.*"(Apple Development: [^"]+)".*/\1/p') |
    { if [[ -n "${CROISQUESSEIN_TEAM:-}" ]]; then grep -xF "$CROISQUESSEIN_TEAM"; else cat; fi; } |
    head -n 1
}
signing=(CODE_SIGN_IDENTITY=-)
if [[ "${CROISQUESSEIN_SIGNING:-auto}" != adhoc ]] && command -v security >/dev/null; then
  team=$(signing_team || true)
  if [[ -n "$team" ]]; then
    signing=("CODE_SIGN_IDENTITY=Apple Development" "DEVELOPMENT_TEAM=$team")
  fi
fi
echo "signing: ${signing[*]}"
heavy_step xcodebuild -quiet \
  -project App/Croisquessein.xcodeproj -scheme Croisquessein -configuration Debug \
  -destination platform=macOS -derivedDataPath build/dd \
  "${signing[@]}" build
echo "built build/dd/Build/Products/Debug/Croisquessein.app"
echo "== bundle check"
python3 test/check_brand.py --app build/dd/Build/Products/Debug/Croisquessein.app

echo "== agent bundle check"
# S-10: the background agent and its launchd property list ride inside the app, and the
# list's BundleProgram names the bundled executable. The strict signature check holds for both
# the team-signed local build and the ad-hoc one on CI (B-28).
app=build/dd/Build/Products/Debug/Croisquessein.app
agent_list="$app/Contents/Library/LaunchAgents/com.pipe-nightmare.croisquessein.agent.plist"
plutil -lint "$agent_list"
program=$(plutil -extract BundleProgram raw -o - "$agent_list")
[[ -x "$app/$program" ]] || { echo "FAIL $app/$program is not an executable in the bundle"; exit 1; }
codesign --verify --deep --strict "$app"
echo "agent bundled at $program"

echo "== iPad simulator build"
heavy_step xcodebuild -quiet \
  -project App/Croisquessein.xcodeproj -scheme CroisquesseinPad -configuration Debug \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath build/dd-pad \
  CODE_SIGNING_ALLOWED=NO build
pad=build/dd-pad/Build/Products/Debug-iphonesimulator/CroisquesseinPad.app
[[ -x "$pad/CroisquesseinPad" && ! -e "$pad/Contents/Library/LaunchAgents" ]]
# Check the actual linked simulator image, including statically linked Swift packages.
image="$pad/CroisquesseinPad.debug.dylib"
[[ -f "$image" ]] || image="$pad/CroisquesseinPad"
xcrun nm "$image" | xcrun swift-demangle | awk '
  /CroisquesseinRemoteUI\./ { presentation = 1 }
  /CroisquesseinRemote\./ { client = 1 }
  /CroisquesseinKit\.|CroisquesseinAgent\.|CroisquesseinUI\./ { engine = 1 }
  END {
    if (!client || !presentation || engine) {
      print "FAIL iPad must link the remote client and presentation without the Mac engine"
      exit 1
    }
  }'
echo "built $pad"
