#!/usr/bin/env bash
# test/recovery-window.sh — open one disposable Croisquessein window on a known fixture queue (S-187).
#
#   test/recovery-window.sh APP RUN     load APP's agent under its own label and store in RUN, set the
#                                       fixture queue, check the agent answers with it, then open APP
#                                       against that same agent and record the window
#   test/recovery-window.sh --stop RUN  quit only the instance RUN records and boot out only its label
#
# APP is a disposable copy of the candidate build, never the installed app. RUN is a fresh private
# folder: it receives the store, an isolated home with the fixture CLIs, the requests, the agent's
# answers and launch.env, the record of what was opened. Nothing here reads a production account,
# credential or store, registers a login item, runs a provider command or dispatches work.
#
# Every check below runs before anything connects, and any failure after the agent is loaded boots
# out that one label (and quits the instance, once opened) before exiting:
#   RECOVERY_LABEL         the agent's label; default com.pipe-nightmare.croisquessein.agent.recovery-187-<random>.
#                          Never the app's own label, and never one launchd already holds.
#   RECOVERY_EXPECT_BUILD  the SHA-256 of the build APP must be (its Contents/MacOS/Croisquessein);
#                          default this checkout's build/dd/Build/Products/Debug/Croisquessein.app.
#   RECOVERY_FIXTURES      the fixture folder the isolated home is made from; default Tests/Fixtures.
#   CROISQUESSEIN_DEV      the built croisquessein-dev; default this checkout's .build/debug one.
#   RECOVERY_OPEN          what opens the app; default /usr/bin/open. Tests replace it.
#   RECOVERY_RESTORE=1     open with saved windows restored instead of fresh.
#   RECOVERY_APPEARANCE    light or dark forces that appearance on this instance only; default the system's.
#   RECOVERY_VIEW          the destination the window opens on, such as projects, config or settings: written as
#                          this Mac's place in the isolated store's workspace-memory.json; default the app's own.
#   RECOVERY_ANSWER_TRIES  how many snapshots, a second apart, may pass before the fixture rows must show; default 30.
#
# Exit statuses: 0 opened one window; 1 setup failed after connecting (cleaned up); 3 opened, but its
# windows could not be read (left running, recorded); 64 refused before connecting.
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
app_id=com.pipe-nightmare.croisquessein
own_label=com.pipe-nightmare.croisquessein.agent
uid=$(id -u)

say() { printf 'recovery-window: %s\n' "$*"; }
refuse() {
  printf 'recovery-window: refused: %s\n' "$*" >&2
  exit 64
}
usage() {
  refuse "usage: test/recovery-window.sh APP RUN | test/recovery-window.sh --stop RUN"
}
# A value from RUN/launch.env, read as data and never sourced.
recorded() {
  sed -n "s/^$1=//p" "$2/launch.env" | head -n 1
}
dev_tool() {
  local dev=${CROISQUESSEIN_DEV:-}
  if [[ -z "$dev" ]]; then
    for candidate in "$repo/.build/debug/croisquessein-dev" "$repo/.build/arm64-apple-macosx/debug/croisquessein-dev"; do
      [[ -x "$candidate" ]] && { dev=$candidate; break; }
    done
  fi
  [[ -n "$dev" && -x "$dev" ]] || refuse "no built croisquessein-dev; build it under the lease or set CROISQUESSEIN_DEV"
  printf '%s\n' "$dev"
}
# Whether PID is still the Croisquessein instance launched for LABEL, so a reused process ID is never touched.
is_instance() {
  local pid=$1 label=$2
  [[ -n "$pid" ]] && ps -p "$pid" -o command= 2>/dev/null | grep -qF -- "-CroisquesseinServiceLabel $label"
}

stop() {
  local run=$1
  [[ -f "$run/launch.env" ]] || refuse "$run/launch.env not found: nothing this script opened"
  local label pid dev
  label=$(recorded label "$run")
  pid=$(recorded pid "$run")
  [[ -n "$label" && "$label" != "$own_label" ]] || refuse "launch.env names no isolated label"
  dev=$(dev_tool)
  if is_instance "$pid" "$label"; then
    kill -TERM "$pid"
    for _ in $(seq 1 20); do is_instance "$pid" "$label" || break; sleep 0.5; done
    if is_instance "$pid" "$label"; then
      say "instance $pid did not quit; left running"
      exit 1
    fi
    say "quit instance $pid"
  else
    say "instance ${pid:-?} already gone"
  fi
  "$dev" service --label "$label" --boot-out
  printf 'stopped=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" >>"$run/launch.env"
}

if [[ "${1:-}" == "--stop" ]]; then
  [[ $# -eq 2 ]] || usage
  stop "$2"
  exit 0
fi
[[ $# -eq 2 ]] || usage
app=$1
run=$2

# 1. The label: its own, and not one launchd holds already.
label=${RECOVERY_LABEL:-$own_label.recovery-187-$(od -An -N4 -tx1 /dev/urandom | tr -d ' \n')}
[[ "$label" != "$own_label" ]] || refuse "$label is the app's own label; give the agent its own"
[[ "$label" == "$own_label".* ]] || refuse "$label is not under $own_label."
[[ "$label" =~ ^[A-Za-z0-9.-]+$ ]] || refuse "$label holds characters a launchd label cannot"
if launchctl print "gui/$uid/$label" >/dev/null 2>&1; then
  refuse "launchd already holds $label; a reused label would meet another run's agent"
fi

# 2. The app: a Croisquessein bundle with its agent, outside the installed locations.
[[ -d "$app" && -f "$app/Contents/Info.plist" ]] || refuse "$app is not an app bundle"
app=$(cd "$app" && pwd -P)
case "$app" in
  /Applications/* | "$HOME/Applications/"*) refuse "$app is an installed location; open a disposable copy" ;;
esac
bundle=$(plutil -extract CFBundleIdentifier raw -o - "$app/Contents/Info.plist" 2>/dev/null || true)
[[ "$bundle" == "$app_id" ]] || refuse "$app is ${bundle:-no} bundle, not $app_id"
agent_list="$app/Contents/Library/LaunchAgents/$own_label.plist"
[[ -f "$agent_list" && -x "$app/Contents/MacOS/CroisquesseinAgent" ]] || refuse "$app carries no background agent"

# 3. The build: exactly the one expected.
expected=${RECOVERY_EXPECT_BUILD:-}
if [[ -z "$expected" ]]; then
  candidate="$repo/build/dd/Build/Products/Debug/Croisquessein.app/Contents/MacOS/Croisquessein"
  [[ -f "$candidate" ]] || refuse "no expected build: set RECOVERY_EXPECT_BUILD or build this checkout"
  expected=$(shasum -a 256 "$candidate" | cut -d ' ' -f 1)
fi
digest=$(shasum -a 256 "$app/Contents/MacOS/Croisquessein" | cut -d ' ' -f 1)
[[ "$digest" == "$expected" ]] || refuse "unexpected app build: $app is $digest, expected $expected"

# 4. The fixture home: fake CLIs and the known queue.
fixtures=${RECOVERY_FIXTURES:-$repo/Tests/Fixtures}
queue_fixture="$fixtures/queues/recovery-187.json"
for need in bin/queue bin/claude bin/codex queues/recovery-187.json; do
  [[ -e "$fixtures/$need" ]] || refuse "missing fixture home: $fixtures/$need not found"
done

# 5. The run folder: fresh, private, outside the user's own store.
[[ "$run" == /* ]] || refuse "RUN must be an absolute path"
[[ "$run" != *[[:space:]]* ]] || refuse "RUN must hold no spaces; the queue command is split on them"
case "$run/" in
  "$HOME/Library/Application Support/Croisquessein/"*) refuse "$run is inside your own store" ;;
esac
if [[ -e "$run" ]]; then
  [[ -d "$run" && -z "$(ls -A "$run")" ]] || refuse "$run is not fresh; a reused store would carry another run's state"
fi

# 6. The dev tool that talks to the agent, and the destination to open on.
dev=$(dev_tool)
view=${RECOVERY_VIEW:-}
[[ -z "$view" || "$view" =~ ^[a-z]+$ ]] || refuse "RECOVERY_VIEW names no destination"

mkdir -p "$run"
chmod 700 "$run"
store="$run/store"
home="$run/home"
mkdir -p "$store" "$home/bin" "$run/requests" "$run/answers"
cp "$fixtures/bin/claude" "$fixtures/bin/codex" "$home/bin/"
cp -R "$fixtures/bin" "$run/fixture-bin"
cp "$queue_fixture" "$run/queue.json"
printf '{"setWorkSourceSettings":{"_0":{"queueCommand":"%s %s"}}}\n' "$run/fixture-bin/queue" "$run/queue.json" \
  >"$run/requests/set-queue.json"
printf '{"snapshot":{}}\n' >"$run/requests/snapshot.json"
if [[ -n "$view" ]]; then
  python3 -c 'import json,sys; json.dump({sys.argv[1]: {"view": sys.argv[2], "pinned": [], "pinsCollapsed": False, "places": {}}}, open(sys.argv[3], "w"))' \
    "$(scutil --get ComputerName)" "$view" "$store/workspace-memory.json"
fi
# The rows the agent must answer with, as Projects lists them.
python3 -c 'import json,sys; print("\n".join(sorted(i["id"] for i in json.load(open(sys.argv[1]))["items"])))' \
  "$run/queue.json" >"$run/expected-ids.txt"

pid=""
loaded=false
finished=false
cleanup() {
  [[ "$finished" == true ]] && return
  if is_instance "$pid" "$label"; then
    kill -TERM "$pid" 2>/dev/null || true
    say "quit instance $pid after the failure"
  fi
  if [[ "$loaded" == true ]]; then
    "$dev" service --label "$label" --boot-out >/dev/null 2>&1 || true
    say "booted out $label after the failure"
  fi
}
trap cleanup EXIT
fail() {
  printf 'recovery-window: failed: %s\n' "$*" >&2
  exit 1
}
service() {
  "$dev" service --app "$app" --label "$label" --store "$store" --home "$home" --request "$run/requests/$1.json" \
    --out "$run/answers/$1.json"
}

say "loading $label from $app"
loaded=true
service set-queue || fail "the agent did not take the fixture queue"
answered=false
for _ in $(seq 1 "${RECOVERY_ANSWER_TRIES:-30}"); do
  if service snapshot >/dev/null 2>&1 &&
    python3 -c 'import json,sys; print("\n".join(sorted(i["id"] for i in json.load(open(sys.argv[1]))["queue"]["items"])))' \
      "$run/answers/snapshot.json" 2>/dev/null | cmp -s - "$run/expected-ids.txt"; then
    answered=true
    break
  fi
  sleep 1
done
[[ "$answered" == true ]] || fail "the agent never answered with the fixture queue; see $run/answers"
engine=$(python3 -c 'import json,sys; e=json.load(open(sys.argv[1]))["engine"]; print(e["id"], e["processID"])' \
  "$run/answers/set-queue.json" 2>/dev/null || echo "unknown")

open_args=(-n)
[[ "${RECOVERY_RESTORE:-0}" == 1 ]] || open_args+=(-F)
appearance=()
case "${RECOVERY_APPEARANCE:-system}" in
  light) appearance=(-NSRequiresAquaSystemAppearance YES) ;;
  dark) appearance=(-AppleInterfaceStyle Dark) ;;
  system) ;;
  *) fail "RECOVERY_APPEARANCE is light, dark or system" ;;
esac
"${RECOVERY_OPEN:-/usr/bin/open}" "${open_args[@]}" "$app" --args \
  -CroisquesseinStoreFolder "$store" -CroisquesseinServiceLabel "$label" ${appearance[@]+"${appearance[@]}"} ||
  fail "could not open $app"
for _ in $(seq 1 30); do
  pid=$(pgrep -f -- "-CroisquesseinServiceLabel $label" | while read -r p; do
    ps -p "$p" -o command= | grep -qF "$app/Contents/MacOS/Croisquessein " && echo "$p"
  done | head -n 1 || true)
  [[ -n "$pid" ]] && break
  sleep 0.5
done
[[ -n "$pid" ]] || fail "no instance of $app started with $label"

# The instance's windows from the window server, by process ID, which needs no accessibility access:
# one line per normal-layer window taller than a title strip, "id|title|x,y wxh|onscreen".
windows_of() {
  osascript -l JavaScript - "$1" <<'JS'
ObjC.import('CoreGraphics');
function run(argv) {
  var pid = parseInt(argv[0], 10);
  var all = ObjC.deepUnwrap(ObjC.castRefToObject($.CGWindowListCopyWindowInfo($.kCGWindowListOptionAll, 0))) || [];
  return all.filter(function (w) {
    return w.kCGWindowOwnerPID === pid && w.kCGWindowLayer === 0 && w.kCGWindowBounds.Height > 100;
  }).map(function (w) {
    var b = w.kCGWindowBounds;
    return [w.kCGWindowNumber, w.kCGWindowName || '', b.X + ',' + b.Y + ' ' + b.Width + 'x' + b.Height,
      w.kCGWindowIsOnscreen ? 'onscreen' : 'offscreen'].join('|');
  }).join('\n');
}
JS
}
windows=""
status=3
for _ in $(seq 1 30); do
  if windows=$(windows_of "$pid" 2>/dev/null); then
    status=0
    printf '%s\n' "$windows" | grep -q '|onscreen$' && break
  fi
  sleep 0.5
done
count=$(printf '%s\n' "$windows" | grep -c '|onscreen$' || true)
[[ $status -ne 0 || "$count" -eq 1 ]] || fail "expected one window on screen, found $count: ${windows:-none}"

{
  printf 'revision=%s\n' "$(git -C "$repo" rev-parse HEAD 2>/dev/null || echo unknown)"
  printf 'app=%s\nbuild=%s\nlabel=%s\nstore=%s\nhome=%s\n' "$app" "$digest" "$label" "$store" "$home"
  printf 'agent=%s\npid=%s\nqueue=%s\nqueue_sha256=%s\n' "$engine" "$pid" "$run/queue.json" \
    "$(shasum -a 256 "$run/queue.json" | cut -d ' ' -f 1)"
  printf 'view=%s\n' "${view:-default}"
  printf 'appearance=%s\nrestored=%s\nwindows=%s\n' "${RECOVERY_APPEARANCE:-system}" "${RECOVERY_RESTORE:-0}" "$([[ $status -eq 0 ]] && echo "$count" || echo unread)"
  [[ -n "$windows" ]] && printf '%s\n' "$windows" | sed 's/^/window=/'
  printf 'opened=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
} >"$run/launch.env"
finished=true
say "opened $app as pid $pid on $label with $(grep -c . "$run/expected-ids.txt") fixture rows"
[[ $status -eq 0 ]] && say "window: $windows" || say "windows unread: the window server gave no answer for pid $pid"
say "stop with: test/recovery-window.sh --stop $run"
exit $status
