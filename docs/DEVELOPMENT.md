# Developing Croisquessein

## Requirements

macOS 14 or later, Xcode 26 or later (its Swift 6 toolchain, and Icon Composer support for
the app icon, `App/Croisquessein/AppIcon.icon`), and `python3`. No third-party packages, at
build or run time. The built app still runs on macOS 14: Xcode generates its older icon images.

## The one command

```sh
./test/run.sh
```

It is the same command CI runs on every pull request, and on `master` once a day (03:17 UTC) and
when the workflow is run by hand. A push to `master` runs nothing: the pull request it came from
already passed. In order:

1. **Planning checks** (`test/check_planning.py`): every relative link in the Markdown
   resolves, every slice named in `LANES.md` exists in `SLICES.md`, and every feature in
   `ROADMAP-LINKS.md` appears in `ROADMAP.md`. Then the **brand checks**
   (`test/check_brand.py`) on `docs/brand/`.
2. **Package tests**: `swift test`, Swift Testing suites under `Tests/`, with
   `--build-system swiftbuild` wherever the toolchain offers it. SwiftPM's older native build
   system copies string catalogs without compiling them, so under it the localisation tests
   fail with every string showing its key. Before Swift 6.4, pass the flag yourself when
   running a suite by hand.
3. **App build**: `xcodebuild` of the `Croisquessein` scheme into `build/dd` (git ignores
   `build/`). When `security find-identity -v -p codesigning` lists an Apple Development
   identity, the app and its agent are signed with it (`CODE_SIGN_IDENTITY="Apple Development"`
   and `DEVELOPMENT_TEAM` read from that certificate), so every build keeps the same designated
   requirement and macOS remembers the file and keychain access it granted the last one
   ([B-28](issues/B-28.md)). Without one, as on CI, it signs ad-hoc (`CODE_SIGN_IDENTITY=-`).
   `CROISQUESSEIN_SIGNING=adhoc` forces ad-hoc; `CROISQUESSEIN_TEAM=<team>` picks one team when
   the keychain holds several. The script prints the choice on its `signing:` line.
4. **Bundle check**: `test/check_brand.py --app build/dd/Build/Products/Debug/Croisquessein.app`.
   The built `Info.plist` names the icon, and the compiled `Assets.car` (read with
   `assetutil --info`) holds it at every size macOS 14 needs, in dark, and the menu bar
   glyph as a template image. Without a built app it prints `skipped: no app`.

5. **Agent check** verifies the signed Mac bundle and the agent named by its launch property list.
6. **iPad build** compiles the shared `CroisquesseinPad` scheme for the generic iOS Simulator
   into `build/dd-pad`. Install the iOS SDK with Xcode. A simulator build does not test networking
   on a physical device.

The script stops at the first failure and exits non-zero. When `xcode-select -p` points at
the Command Line Tools and `/Applications/Xcode.app` exists, it uses that Xcode for the run.
When `~/.claude/scripts/build-lease.sh` is executable (the maintainer's machine), the
heavy steps run through it; otherwise they run plainly.

While developing, run the suite you touched, for example
`swift test --build-system swiftbuild --filter LocalisationTests`, and the whole script once
before landing.

## Running the iPad Board

Open `App/Croisquessein.xcodeproj`, select `CroisquesseinPad` and choose an iPad simulator
running iPadOS 17 or newer. To build and test just this client from the repository root:

```sh
swift test --build-system swiftbuild --filter RemoteBoardPresentationTests
xcodebuild -project App/Croisquessein.xcodeproj -scheme CroisquesseinPad \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath build/dd-pad CODE_SIGNING_ALLOWED=NO build
```

Run the scheme in Xcode. Use an isolated Mac host and a dedicated client identity.
In the Mac's Studio connection settings, enable access at an explicit private address
(loopback works for the simulator on the host), add a client and copy its private code.
Enter that code once in the secure field and tap Connect. The client saves the authenticated
enrollment in Keychain. Leave the field empty to reconnect. Never put codes in logs or arguments.

The Sessions tab shows the Studio's active sessions with the same item, account, status, lease
and counters as the Mac's remote Sessions pane, read beside the Board on each refresh. The
Accounts tab shows each Studio account's windows, source, reset, cooldown, pause and workers,
read the same way. Each card can pause or resume new work there; rules and canaries stay on
the Studio. A running session's row has Stop cleanly, which asks the Studio to stop that one
execution through its own clean stop (see below).

Compare the items with the Mac Board. Narrow the iPad window below 600 points for a
vertical stack of lanes. Tap a card to see its dependencies and the items it unblocks.
Pull down to refresh. Backgrounding suspends polling and returning refreshes the queue.
Disconnecting the listener should mark the last snapshot stale. Rejected credentials
or a changed host identity clear it.

For device evidence, select a signed iPad destination and enroll a separate client over
the private route. Record any local network prompt, host name and an observed queue change
after refresh. Revoke the test client on the Mac when done.

### Stopping a Studio session from a client

Stop cleanly on a remote Sessions row (Mac remote mode or the iPad) sends one typed action
naming that row's execution identity under a fresh request ID. The Studio claims the client and
request before any effect, finds the execution among the rows a Sessions read shows, and runs
the same clean stop, capture and lease release as its own Stop cleanly. A later execution of the
same item has another identity, so a stale row is refused rather than stopping the replacement.
A lost reply shows "No answer" until a Sessions read carries the host's record for that request;
the client never sends it again, and a row that has gone confirms nothing.

To walk it across devices, use a scoped fixture agent rather than your own:

1. Load an isolated agent with `croisquessein-dev service --label com.pipe-nightmare.croisquessein.agent.<name>
   --store <fresh folder> --home <fresh home>` (see [Talking to a built app's agent](#talking-to-a-built-apps-agent)).
   In that home put fixture `codex` and `claude` wrappers that wait for a `release-worker` file
   before running `Tests/Fixtures/bin/codex` or `claude`, as `EngineBench` does, and set the CLI
   search path, worktree root, checkout, prompt template and work source to match.
2. Mark both canaries passed, then send two `work` drops (one per account) so two fixture
   sessions run and each holds its lease.
3. Enable remote access at an explicit private address and enroll one client per device. Keep
   the Studio app closed: the agent answers on its own.
4. On the MacBook (remote mode) and the iPad, open Sessions and check both show the same items,
   accounts, statuses and leases. Drop one device's link (Wi-Fi off, or stop the listener) and
   check its view turns stale with Stop disabled; restore it and check the next read is fresh.
5. Tap Stop cleanly on one row. The row shows "Stopping on the Studio…", then the row leaves
   and a notice says it stopped cleanly. On the Studio, `remote_actions` in the store holds one
   row for that client and request with result `applied`, the session's exit is `killed`, its
   lease is gone, and the other session still runs with its lease.
6. Release the other worker, boot the agent out with `--boot-out`, and revoke the clients.

### Dispatching a Board item from a client

Each Board row whose work source gives a `sourceRevision` carries an opaque `target`, a digest
of its repository, item, revision and landing route. A client starts that one item by sending a
typed `dispatch` action with the target and a fresh request ID, and nothing else: a command,
prompt, account or override field makes the whole request unreadable (S-125). The Studio claims
the client and request in `remote_actions`, reads its queue again, and refuses a failed read, a
target no current row carries, an ineligible or parked item, an unknown landing route, or a
direct push to a repository with a merge queue. Otherwise the start waits in line with the
Board's own actions and goes through local Dispatch, so a second client or a local Dispatch of
the same row is refused as already started. The receipt names the chosen account and the
execution a Sessions read shows, or one safe reason. A repeat answers from the record; a claim
left unsettled by a crash is settled from the item's lease before another start is tried.
`swift test --filter RemoteDispatchTests` exercises all of it over loopback with fixture CLIs.

On the clients (S-126), the Mac's remote Board lists every eligible card that carries a target in
a Dispatch column beside the Board, and the iPad offers Dispatch under the selected card. Both
use one action model: Dispatch is offered only on a fresh authenticated Board whose source read
cleanly, a tap sends that row's target once, and further taps while it is pending send nothing.
A start names the Studio's chosen account and links to its session; a wait or refusal shows the
Studio's reason. A lost reply shows "No answer" until a Sessions read carries the host's record
of that request (each Sessions read carries the reader's own recent dispatches); a row that
appears or vanishes confirms nothing, and nothing is sent again. A later attempt on the same
item, with a new target, shows no earlier outcome. Trust loss or a host switch clears it all.
`swift test --filter 'RemoteBoardPresentationTests|RemoteModeTests'` covers the model and both
shells; `capture --view remote-dispatch-<state>` and `pad-dispatch-<state>` draw each state.

Since S-158 neither client sends from a list. Both search the Board by item label, title or lane,
keeping its order, and selecting an item opens one review: the item, that it starts on the Studio,
that the Studio chooses the account, that nothing wider than this item can start, and whether it is
ready. Its Dispatch is the only confirmation, and Back starts nothing. The Mac's review replaces
its browse column; on an iPad narrower than 600 points it replaces the queue. Reconnecting with
the saved enrollment keeps a Dispatch whose reply was lost as unknown until the Studio's record of
that request settles it. `swift test --filter Workspace158Tests` covers it, and
`capture --view workspace-158-<state> --state Tests/Fixtures/state/workspace-158.json` draws each state.

Every Board read also carries the executions the Studio follows for remote Dispatches (S-127), the
same for every enrolled client: the newest eight starts, each with its account and state. Each
outcome a session leaves is tagged with that execution's identity, and every later landing step
keeps the tag, so the state comes only from that execution's own record. A later attempt of the
item, or a same-label item in another repository, never lends it a result. Only the Studio's own
check reads as confirmed. A merge still waiting for that check reads as landing, and a rejection,
stop or unreadable queue never reads as confirmed. With no outcome and no session or lease, the
state is unknown. Once its session has left the Sessions read, the client that dispatched shows
the state under its own entry; every other client lists it under "Followed to master". The suites
`RemoteDispatchTests`, `LandingWatchTests` and `RemoteBoardPresentationTests` cover it, and
`capture --view remote-follow-<pending|confirmed>` and `pad-follow-<pending|confirmed>` draw it.

## Running the app

After `./test/run.sh`, open the built app:

```sh
open build/dd/Build/Products/Debug/Croisquessein.app
```

It opens a window titled Croisquessein and a menu bar item of the same name. Or open
`App/Croisquessein.xcodeproj` in Xcode and run the `Croisquessein` scheme.

**Installing a copy you keep.** Install only a build signed with your Apple Development identity.
The keychain lets only the signature that wrote an item read it back. An ad-hoc signature
changes with every build, so a reinstalled ad-hoc copy cannot read the remote listener's
configuration (`studio`) or the Mac client's enrollment (`mac`) without a keychain prompt on
that Mac, and remote access stays closed until someone answers it ([B-15](issues/B-15.md)).
`./test/run.sh` signs this way when it finds the identity (its `signing:` line says which), or
build it yourself:

```sh
xcodebuild -project App/Croisquessein.xcodeproj -scheme Croisquessein -configuration Debug \
  -destination platform=macOS -derivedDataPath build/dd \
  CODE_SIGN_IDENTITY="Apple Development" DEVELOPMENT_TEAM=<your team> build
codesign -dv build/dd/Build/Products/Debug/Croisquessein.app 2>&1 | grep TeamIdentifier  # your team
ditto build/dd/Build/Products/Debug/Croisquessein.app /Applications/Croisquessein.app
```

Each later copy signed the same way reads the items the last one wrote, with no prompt. Do not
turn on remote access in an ad-hoc copy (`TeamIdentifier=not set`) that you will replace.

**The background agent.** The run service lives in its own process, `CroisquesseinAgent`, bundled in the app
([D-06](../DECISIONS.md)). On launch the app connects to it over XPC; when it is not loaded, the app loads it into
your launchd session from the bundled property list ([D-16](../DECISIONS.md)). The agent owns the runtime store, so
closing the window (the app keeps running in the menu bar), quitting the app or the app crashing leaves it running,
and reopening the app reads the same state. The menu says whether the background service answers, and has
"Open Croisquessein" to bring the window back.

```sh
pgrep -x CroisquesseinAgent                                           # still there after quitting the app
launchctl print gui/$(id -u)/com.pipe-nightmare.croisquessein.agent   # the job launchd holds
launchctl bootout gui/$(id -u)/com.pipe-nightmare.croisquessein.agent # stop it; the app loads it again
```

launchd brings the agent back within seconds when it exits abnormally (`KeepAlive`), and the app reconnects. On the
first launch the app also registers the agent with macOS's login-item service (`SMAppService`), so it starts at
login before the app opens; Settings → Background service turns that off and shows what macOS reports: starting at
login, not registered, or waiting for your approval, with a button to System Settings → Login Items. A run with
`-CroisquesseinServiceLabel` or `-CroisquesseinStoreFolder` never touches Login Items. With starting at login off,
the job lasts until you log out or boot it out.

```sh
kill -9 "$(pgrep -x CroisquesseinAgent)"; sleep 3; pgrep -x CroisquesseinAgent   # a new process id
sfltool dumpbtm | grep -A6 croisquessein                                         # the login item macOS holds
```

## Layout

| Path | Holds |
|---|---|
| `Package.swift` | The package `Croisquessein`: everything except the app target |
| `Sources/CroisquesseinKit` | The engine. Never imports SwiftUI |
| `App/CroisquesseinPad` | iPad entry point and localized network prompt |
| `Sources/CroisquesseinRemoteUI` | Shared Board and Sessions presentation, design, strings and the tablet layout. Depends only on `CroisquesseinRemote` |
| `Sources/CroisquesseinUI` | The Mac views, and their string tables in `Resources/<Area>.xcstrings` |
| `Sources/CroisquesseinTestSupport` | Test doubles and fixture helpers; tests only |
| `Sources/croisquessein-dev` | The dev tool: `swift run croisquessein-dev <command>` |
| `Tests/CroisquesseinKitTests`, `Tests/CroisquesseinUITests`, `Tests/CroisquesseinRemoteUITests` | Swift Testing suites |
| `Tests/Fixtures` | Fixture files the tests read |
| `App/Croisquessein.xcodeproj` | The app target and scheme. It refers to the package at `..` |
| `App/Croisquessein/CroisquesseinApp.swift` | The app: composes the package's scenes, nothing more |
| `App/CroisquesseinAgent/` | The background agent's `main.swift` and its launchd property list, bundled in the app's `Contents/MacOS/` and `Contents/Library/LaunchAgents/` |
| `Sources/CroisquesseinKit/Service/` | The run service the agent hosts, its XPC protocol, the app's client and the launcher |
| `App/Croisquessein/AppIcon.icon`, `Assets.xcassets` | The app icon (Icon Composer) and the menu bar glyph, from `docs/brand/` ([brand README](brand/README.md#in-the-app)) |

The project refers to the root package as a local package, so a new source file goes into the
package and never touches the project file.

## The dev tool

```sh
swift run croisquessein-dev version
```

prints the package version (`AppIdentity.version`). Each subcommand is one entry in the
`commands` list in `Sources/croisquessein-dev/main.swift`.
### Captures
```sh
swift run croisquessein-dev capture --view empty --state Tests/Fixtures/state/empty.json \
  --appearance dark --out /tmp/captures [--size 1280x800]
```
draws one view headless, without opening a window, and writes `<out>/<view>-<appearance>.png`
at twice the point size (2560 × 1600 by default). A **capture pair** is the same command with
`--appearance light` and `--appearance dark`. The views are the entries in
`Sources/CroisquesseinUI/Capture/ViewCatalog.swift`; each is built from a
`CroisquesseinSnapshot` (`Sources/CroisquesseinKit/Snapshot/`) decoded from the state file, and
state fixtures live in `Tests/Fixtures/state/`. Exit statuses: 2 for a view not in the catalog
(it lists the known ones), 64 for bad arguments, 65 for a state file that does not decode (it
names the failing field), 66 for one it cannot read. Nothing is written unless it succeeds.
`ImageRenderer` draws AppKit-backed views (lists, scroll views, split views, text fields) blank,
so a view meant for capture uses plain stacks or provides a capture body, as
`MainWindow.CaptureBody` does. Captures are pixel-identical for the same state: a view must not
read the clock or anything random.

`--frames 0,0.25,0.5,0.75,1` draws the view once per phase instead, with the environment's
`motionPhase` set to it, into `<view>-<appearance>-<phase>.png`, and lays the frames side by
side in `<view>-<appearance>-strip.png`. Phases are distinct numbers from 0 to 1; anything else
exits 64. A view with motion reads `motionPhase` and asks `Motion` for its values
([DESIGN.md](DESIGN.md#motion)); a plain capture draws every motion at rest (phase 1).

`--focus <item>` draws the item with that id as hovered, since a capture has no pointer; the
board shows that item's dependency lines. An id not in the state file's queue exits 64.
`--filter account=codex` draws the decision log with that filter set, since a capture has no menus; it takes `run=`,
`item=` and `account=`, comma-separated, and anything else exits 64. While
`Capture` draws, the environment's `drawsForCapture` is true, so a view that scrolls in the
window (the board) lays its content out in plain stacks instead. A state file's optional `now`
(ISO 8601) is the moment it describes: views compute ages and countdowns from it, never from
the clock.

```sh
swift run croisquessein-dev render --source Tests/Fixtures/source --codex-override CODEX.md --home "$(mktemp -d)"
```

renders a config source into the given home folder and lists what it wrote and what it refused;
[ADAPTERS.md](ADAPTERS.md#render-targets) describes the targets.

### Talking to a built app's agent

```sh
app=build/dd/Build/Products/Debug/Croisquessein.app
label=com.pipe-nightmare.croisquessein.agent.dev
printf '{"setWorkSourceSettings":{"_0":{"queueCommand":"%s %s"}}}' \
  "$PWD/Tests/Fixtures/bin/queue" "$PWD/Tests/Fixtures/queues/mixed.json" > /tmp/set-queue.json
printf '{"snapshot":{}}' > /tmp/snapshot.json
swift run croisquessein-dev service --app "$app" --label "$label" --store /tmp/croisquessein-dev \
  --request /tmp/set-queue.json --out /tmp/state.json
swift run croisquessein-dev service --app "$app" --label "$label" --store /tmp/croisquessein-dev \
  --request /tmp/snapshot.json --out /tmp/board.json
swift run croisquessein-dev capture --view board --state /tmp/board.json --appearance light --out /tmp/captures
swift run croisquessein-dev service --label "$label" --boot-out
```

`service` loads the built app's background agent under the label and store folder you give, as the
app's launch arguments do, sends it the one request in the file and writes its answer. It opens no
window. It refuses the app's own label and your own store folder, so it never meets your agent or
your state. A request is a `ServiceRequest` as JSON (`Sources/CroisquesseinKit/Service/ServiceProtocol.swift`):
`{"snapshot":{}}` asks for what the window shows, and its answer is a state file that `capture --state`
reads. Settings requests answer with the service's state. A `work` request answers with the
dispatch, wait, override or refusal. For example, send this request to dispatch a row in the agent's
current queue:

```json
{"work":{"_0":{"dispatch":{"item":"S-14"}},"requestID":"171e77f9-0406-4b55-afaf-87662d89d158"}}
```

Use a new request ID for each action, and reuse that ID to retry the same action. Once the agent
starts an item it continues through client disconnects. `--boot-out` removes the isolated agent
from launchd when you are done. Exit statuses: 1 when the agent could not be reached or refused
the request itself, 64 for bad arguments, 65 for a request that does not decode, 66 for one it
cannot read.

The window reads the same snapshot ([D-06](../DECISIONS.md)): the agent reads the queue command when
it starts, whenever Configuration → Project sources sets the work source (sending `/tmp/set-queue.json` again reads an edited
fixture straight away, and the next snapshot after that read answers shows it) and every five minutes, and the open window asks for the snapshot every two seconds. A queue command that is slow or failing never holds up an answer: the
snapshot keeps the last good rows, with the failure beside them.

### Talking to the installed agent

```sh
swift build --product croisquessein-dev
dev=$(swift build --show-bin-path)/croisquessein-dev
printf '{"state":{}}' > /tmp/state.json
"$dev" agent --request /tmp/state.json --out /tmp/agent-state.json
printf '{"setCheckout":{"repository":"%s","folder":"%s"}}' owner/name "$HOME/Projects/name" > /tmp/checkout.json
"$dev" agent --request /tmp/checkout.json
printf '{"work":{"_0":{"dispatch":{"item":"%s"}},"requestID":"%s"}}' B-33 "$(uuidgen)" > /tmp/dispatch.json
"$dev" agent --request /tmp/dispatch.json
```

`agent` sends one request to the agent the installed app runs, on its own store: the screen-free way to
set up and dispatch on a Mac nobody is sitting at ([H-02](issues/H-02.md)). It is the same client and the
same requests as the window, so every setting is checked and stored as from Settings, and a dispatch meets
the same duplicate, canary and account checks as Board → Dispatch. It never loads, starts or boots out an
agent, and it takes no `--app`, `--label`, `--store` or `--home`: open the app once to start the agent. It
reaches the agent from a process in the logged-in user's session, such as a Claude Code session on that
Mac. The requests and exit statuses are those of `service` above; a setting the service refuses, such as a
folder that is no main checkout, exits 1 with the reason.

### Enrolling a client with nobody at it

```sh
dev=$(swift build --show-bin-path)/croisquessein-dev
"$dev" remote enable 192.168.0.10:7482 Studio      # once: the Studio's own private address
"$dev" remote enroll --out ~/code-macbook          # a new file, mode 0600; the code is never printed
ssh mac 'mkdir -p "$HOME/Library/Application Support/Croisquessein"'
scp -p ~/code-macbook 'mac:Library/Application Support/Croisquessein/enrollment-code'
ssh mac 'pkill -x Croisquessein; open -a Croisquessein; sleep 5;
  cat "$HOME/Library/Application Support/Croisquessein/enrollment-result"'   # connected Studio
"$dev" remote enroll --out ~/code-ipad
xcrun devicectl device copy to --device <ipad> --domain-type appDataContainer \
  --domain-identifier com.pipe-nightmare.croisquessein.pad --source ~/code-ipad \
  --destination 'Library/Application Support/Croisquessein/enrollment-code'
xcrun devicectl device process launch --device <ipad> --terminate-existing com.pipe-nightmare.croisquessein.pad
rm ~/code-macbook ~/code-ipad
```

`remote` is Settings → Remote access without the window ([H-03](issues/H-03.md)): `status`, `enable
<ip>:<port> <name>`, `disable`, `enroll --out <file>` and `revoke <client>`, each one request to the
installed agent, as the Settings sheet sends it. `enroll` creates its file before it asks, so no client is
added whose code has nowhere to go, and it refuses a file that exists. The code is written only there.

A client takes a code file once, when it restores at launch: `enrollment-code` in its Application Support
folder, `Croisquessein` (on the iPad, inside the app's data container). It removes the file first, then
enrolls exactly as with a pasted code (the same validation, the same authenticated connect, saved to the
keychain only when the Studio accepts it) and writes the outcome, a status word and no secret, to
`enrollment-result` beside it. On the Mac the file must be the user's own with mode 0600, or it is removed
unused (`refused-file`) and the saved enrollment stays. The iPad needs the app in front, so an unlocked
screen. Two things still need a person once per app identity: the operating system's local network prompt
on each client, and the Studio's keychain if its app is ad-hoc signed ([B-15](issues/B-15.md)).

### Working a queue without a client

`./test/run.sh` includes `EndToEndTests`. It starts the same run service as the agent, schedules
three items from [end-to-end.json](../Tests/Fixtures/queues/end-to-end.json), disconnects and
advances a manual clock. The first item blocks the second, so a Codex limit triggers an immediate
hand-off to Claude Code. Each successful fixture worker pushes a commit to a disposable bare
repository. A new client reads the final snapshot and compares its decision log to the run folder.

To repeat the check with a built agent, use the isolated label and store above and pass
`--home` with a fresh home on each request. Install [the fixture wrapper](../Tests/Fixtures/bin/end-to-end)
as both `bin/codex` and `bin/claude` in that home. Alongside the home put copies of the fixture
`bin` (named `fixture-bin`), `streams` and `source` folders, a seeded bare `origin.git` with branch
`master` and its clone. Use the test's settings with these paths, including `~/bin` for the CLI
search and a sibling `worktrees` directory for checkouts. Render the config and run both canaries
before starting. Set the queue command to `fixture-bin/end-to-end-queue` with the paths to
`end-to-end.json` and the bare `origin.git`. It reads the remote to clear the second item's
dependency when the first lands. Use a fresh request ID for the unattended start, with a bound of three items.
After the run stops, capture `board`, `sessions` and `decisions` from the same snapshot. Sessions
should have no running workers. Direct Git landings have no merge queue journey.

When extending the snapshot, add the live producer and check the exported value in
`EndToEndTests`. Window action checks live in `MainWindowModelTests` in the UI test target.

## Runtime state

Croisquessein keeps its runtime state in one SQLite file,
`~/Library/Application Support/Croisquessein/croisquessein.sqlite`, opened through Apple's
`SQLite3` module by the `Store` actor (`Sources/CroisquesseinKit/Store/`). The file is in WAL
mode, and `PRAGMA user_version` is its schema version. Read it headless with:

```sh
sqlite3 ~/Library/Application\ Support/Croisquessein/croisquessein.sqlite 'select * from accounts'
```

- **Migrations** are listed in order in `Store/Schema.swift`; a migration's version is its
  place in that list, counted from 1. A slice that stores something adds one file under
  `Store/Migrations/` and one line at the end of the list, taking the next place when it
  rebases onto `master`. Each migration runs in its own transaction, so one that fails leaves
  the file at the version and tables it had.
- **A newer file is refused.** When `user_version` is higher than this build knows, the store
  is not opened, nothing is written to the file, and the menu says the database is from a
  newer Croisquessein, with both versions.
- **Accounts** are keyed by provider: Claude Code and Codex are seeded, and a second row for
  either cannot exist. **Settings** go in the `settings` key/value table
  (`Store.setting(_:)`, `Store.setSetting(_:for:)`).
- **Who opens it.** The background agent is the store's only owner; the app reads and changes it
  through the agent's run service (`RunService`). Tests run the service in-process through
  `InProcessServiceConnection` (`Sources/CroisquesseinTestSupport/`), over the same encoded messages.
- **Another folder.** Tests pass a temporary folder to `Store(folder:)`. To run the app against
  a scratch store instead of your own, launch it with launch arguments, which are never saved. Give
  the agent its own label too, so the scratch run never meets your own agent, and boot it out after:

  ```sh
  open -n build/dd/Build/Products/Debug/Croisquessein.app --args -CroisquesseinStoreFolder /tmp/croisquessein-scratch \
    -CroisquesseinServiceLabel com.pipe-nightmare.croisquessein.agent.scratch
  launchctl bootout gui/$(id -u)/com.pipe-nightmare.croisquessein.agent.scratch
  ```

## Design system

Views draw colour roles from `Palette`, surfaces from `SurfaceLevel` and type from `TypeStyle`
(`Sources/CroisquesseinRemoteUI/`), never raw colours or fonts. [DESIGN.md](DESIGN.md) lists
every role with its light and dark value; `--view specimen` captures all of them, and
`--view motion --frames 0,0.25,0.5,0.75,1` the three motions from `Motion`.
`PaletteTests` checks the WCAG contrast of every role against every ground in both appearances,
the hue spacing and saturation of the account and tier hues, and that DESIGN.md matches
`Palette.swift`.

## Strings

Every user-facing string lives in a string catalog, one per area, under
`Sources/CroisquesseinUI/Resources/` or `Sources/CroisquesseinRemoteUI/Resources/`, with en, es, de, fr and ja values. `LocalisationTests`
fails naming any key that lacks one. Look strings up in the package's bundle
(`bundle: .module`); otherwise SwiftUI searches the app bundle and shows the raw key. The
app's name, `AppIdentity.name`, is not translated.

## Troubleshooting

- **`could not build module '_DarwinFoundation1'`** or other module errors naming
  `/Library/Developer/CommandLineTools/SDKs`: a `CPATH` (or `C_INCLUDE_PATH`) in your shell
  points at the Command Line Tools SDK, which clashes with Xcode's. Run without it:
  `env -u CPATH ./test/run.sh`.

## External commands and fixtures

Croisquessein drives provider CLIs and, in the maintainer's reference setup, a few private scripts
(the work queue, owed decisions, the build lease). Every one of them sits behind an adapter
protocol with a fixture double, so the app builds, runs and tests from a fresh clone with no
provider account and none of those scripts. A slice that needs a real CLI says so in its brief
and keeps that check out of `./test/run.sh`.

Each adapter's command, inputs and output are in [ADAPTERS.md](ADAPTERS.md). The fake `claude` and
`codex` in `Tests/Fixtures/bin/` replay a stream file and print fixture versions; their directives are
in [its README](../Tests/Fixtures/bin/README.md). Code that runs a command takes a `ProcessRunner`, and
code that waits or stamps the time takes a `CroisquesseinClock`, so tests use `FakeProcessRunner` and
`ManualClock` and never sleep.

To see the menu find the fake CLIs, open the app against a scratch store, then set Settings →
Command-line tools → CLI search path to the clone's `Tests/Fixtures/bin`: the menu lists Claude Code
and Codex with their fixture versions. Clear the field and both read "not found".
If the clone sits under `~/Documents`, `~/Desktop` or `~/Downloads`, macOS's privacy protection
checks the app's first read of the fake scripts there, and that first lookup can say the version
could not be read, with the reason underneath. Relaunch the app once the check has passed, or copy
`Tests/Fixtures/bin` somewhere else, such as `/tmp`, and point the search path there.

## Repository hosting

GitHub under [Pipe Nightmare](https://github.com/Pipe-Nightmare) is the authoritative source.
