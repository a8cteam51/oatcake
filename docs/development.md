# Development

How to build Oatcake, try a build without touching your own data, and find your way around the
code. [CONTRIBUTING.md](../CONTRIBUTING.md) covers pull requests.

## Build from source

Needs Xcode's command line tools (`xcode-select --install`, Swift 6.2 or later); Xcode itself
isn't needed.

```sh
swift build                  # debug build of everything
Scripts/test.sh              # the core's tests (Tests/OatcakeCoreTests, a file for each area)
Scripts/bundle.sh            # build/Oatcake.app, release build, recorder and llama.cpp inside
Scripts/bundle.sh debug      # the same, debug build
```

`Scripts/test.sh` is how the Test and Release workflows run the tests too: one at a time, in a data
folder of their own that's deleted afterwards, and stopped after five minutes with a note of where
they're stuck. `Scripts/test.sh --filter ParseTests` runs one file's. Run by itself, `swift test` lets
a test that forgets to name its own files reach the folder your own Oatcake keeps its data in.

`Scripts/bundle.sh` signs with the "Oatcake Release" certificate when that's in your keychain,
and ad-hoc otherwise. macOS ties the recorder's microphone and system-audio permission to the
signature: an ad-hoc build is a new app to macOS every time (so it asks again), and only a
release-signed copy can update itself. `OATCAKE_SIGN_IDENTITY` and `OATCAKE_SIGN_KEYCHAIN` choose
another identity or keychain, `OATCAKE_REQUIRE_SIGNING=1` stops rather than sign ad-hoc, and
`OATCAKE_BIN` names a folder of binaries already built (the Release workflow uses these). The
icon is `assets/icon.svg`; `assets/Oatcake.icns` is built from `assets/icon.png` with `iconutil`.

`Scripts/bundle.sh` also puts llama.cpp's server in the app: one fixed build from llama.cpp's
releases, downloaded once into `.build/llama` and checked against its SHA-256. A copy run straight
from `swift build` has no llama.cpp beside it; point `OATCAKE_LLAMA_DIR` at a folder that holds
`llama-server` and its libraries (`build/Oatcake.app/Contents/Resources/llama` will do). Only the
llama.cpp inside an app is checked before it starts (against the app's signature; see
[Security](security.md)), so a bundled copy whose files you've changed won't start the model:
build it again.

macOS draws an app the way apps built with its SDK look: one that says it was built before
macOS 26 gets no Liquid Glass. Swift 6.4's default build system records the deployment target
(15.0) as the SDK, so a copy run straight from `swift build` looks like a macOS 15 app.
`Scripts/bundle.sh` records the SDK it built with (`xcrun --sdk macosx --show-sdk-version`), so
its copy looks the way a release does; releases are built with Xcode 27.2 and its macOS 27.2 SDK.
Check what a program says with `vtool -show-build`.

With only the command line tools, SwiftUI's `@State` macro isn't available (its plugin ships with
Xcode), so views use the `State` property wrapper through the `ViewState` alias.

## Trying a build

To try a build without touching your own recordings, settings and voiceprints, point it at
another data folder (and set a different Meetings folder in its Settings):

```sh
open -n --env OATCAKE_DATA_DIR=/tmp/oatcake-test build/Oatcake.app
```

Environment variables that help when trying things out:

- `OATCAKE_DATA_DIR` points a development copy at another data folder, with its own saved calendar
  address. A copy started with it doesn't move a calendar address out of the login Keychain. The
  models are kept in the data folder too (`models`), so a copy on a new folder downloads them
  again, apart from a language model it can use from Ollama's folder.
- `OATCAKE_LLAMA_DIR` names the folder llama.cpp's server is in, for a copy that isn't a bundle.
  Only a copy signed ad hoc reads it (what `swift build` makes); one signed with the release
  certificate doesn't.
- `OATCAKE_CALENDAR_URL` supplies a calendar address without saving the URL or an on-disk feed cache
  (a local `.ics` served over HTTP will do). Oatcake keeps the calendar’s local badge ID separately
  from private settings so saved meetings can still recognise it after a restart.
- `OATCAKE_CALL_APPS` names a file listing the apps to treat as on a call, one per line, so the
  call notice, the countdown to recording and the automatic stop can be tried without making a call.
- `OATCAKE_UPDATE_FEED` points the updater at another `latest.json` (see
  [Releasing](releasing.md)).

`OATCAKE_DATA_DIR` doesn't move the Reminders app: a test copy with **Add my to-dos to
Reminders** on adds to your own lists, which Reminders may sync to your other devices.

A development copy has the same bundle ID as an installed Oatcake, so macOS can hand a click on
one of its notification buttons to the installed copy, which then acts on your own data. Leave a
test copy's notifications alone.

It also shares the installed copy's UserDefaults (the `local.oatcake` defaults domain), which
`OATCAKE_DATA_DIR` doesn't move: the notes that the permissions given to versions before 0.5.0
have been withdrawn (`earlierPermissionsWithdrawn`) and that the Electron version's files have
been cleared away (`electronCleanUpDone`), the newest release the updater has been offered
(`newestVersionOffered`), and small things like the sidebar's open folders. So a release-signed
test copy on a Mac where Oatcake has never run 0.5.0 or later withdraws the installed copy's
microphone and system-audio permissions too.

## When something fails

Oatcake and its helpers (not the recorder) put what fails in the Mac's own log, whether or not it was
said on screen: what was being done, and the kind of error, never what it was done to (see
[Security](security.md)). To see the last day's:

```sh
/usr/bin/log show --last 1d --predicate 'subsystem == "local.oatcake"'
```

(With its full path, as `log` alone is another command in zsh.) The categories are `files`,
`calendar`, `calls`, `models` and `app`. What's tried again and again is logged the first time in
each run, or when the reason changes. Only a bundled `Oatcake.app` with its own bundle ID writes
there: a copy straight from `swift build`, the tests and the copies `Scripts/screenshots.sh` makes
don't. In code, use `logFailure`, or `orLog` in place of a `try?` that someone would later ask about
(`Sources/OatcakeCore/FailureLog.swift`).

## Screenshots

`Scripts/screenshots.sh` takes the before and after screenshots for a pull request. It builds
`origin/trunk` as last fetched (in a worktree at `.build/screenshots/base`) and your checkout,
opens each in the background on a made-up library, and captures Home, a meeting's summary and
transcript, To-dos, People and a call waiting under Who's who, at 1280×800. The last line says
which folder under `$TMPDIR` they're in.

```sh
Scripts/screenshots.sh                          # before (origin/trunk) and after, every screen
Scripts/screenshots.sh --base v0.9.0            # before from another commit
Scripts/screenshots.sh --base none summary      # after only, one screen
```

Each copy has a bundle ID, data folder and settings of its own, which the script deletes when it
stops, so it never touches your own Oatcake, settings or meetings. The terminal you run it from
needs Accessibility and Screen Recording (System Settings › Privacy & Security), given once; the
script says if either is missing.

`python3 -I Scripts/sample-library.py <folder>` writes the made-up library on its own:
`<folder>/data`, whose `config.json` keeps a copy to `<folder>/Meetings`, dated back from today.
Open a build on it with `OATCAKE_DATA_DIR=<folder>/data`, as above.

## Layout

- `Sources/OatcakeRecorder/` — system-audio + mic recorder (helper app)
- `Sources/RecorderContract/` — the files the recorder and Oatcake pass between them, the
  check that the recorder only records for Oatcake, how audio gets from Core Audio to a track's
  file, and the recorder's decisions (where its times start, keeping its tracks lined up, pausing,
  as it does while the Mac sleeps, restarting a capture, stopping by itself), where tests can reach
  them
- `Sources/OatcakeCore/` — recordings, speech pipeline, the live transcript, voiceprints, the
  language model and its download, summaries and templates, meeting folders, categories and tags,
  renaming speakers, regenerating a transcript, calendar and its private address, imports (an audio
  or video file, Granola, Quill), noticing calls, carrying a meeting on, to-dos for Reminders, the
  script or Shortcut run after a save, Ask and search by meaning, updates, the MCP server
- `Sources/Oatcake/` — the app (SwiftUI); `--analyse` runs the analysis helper, `--live` the live
  transcript's, `--speech-models <model>` the one that fetches a transcription model's speech
  models for Settings › Models, `--menu-bar` the menu bar item's and `--mcp` the MCP server other
  apps start
- `Tests/OatcakeCoreTests/` — tests, a file for each area, including the calendar against
  ical.js's output
- `Sources/OatcakeBench/`, `Benchmark/` — the language-model benchmark: Oatcake's own summary,
  names and Ask on a made-up call with an answer key ([Benchmark/README.md](../Benchmark/README.md))
- `Scripts/` — running the tests, bundling, versioning, signing `latest.json`, screenshots and their made-up library
