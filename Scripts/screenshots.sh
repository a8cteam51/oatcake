#!/bin/bash
# Before and after screenshots of Oatcake's main screens, for a pull request. Each copy is built,
# opened in the background on a made-up library (Scripts/sample-library.py) with settings of its
# own, shown each screen in turn and captured, without ever coming to the front or touching your own
# Oatcake, recordings, settings or meetings.
#
#   Scripts/screenshots.sh                      before (origin/trunk) and after (this checkout)
#   Scripts/screenshots.sh --base v0.9.0        before from another commit
#   Scripts/screenshots.sh --base none          after only
#   Scripts/screenshots.sh summary transcript   only these screens
#
# Screens: home, summary and transcript (of a 35-minute call), todos, people and whoswho (a call
# waiting under Who's who). The shots go to before/ and after/ in a new folder under $TMPDIR, never
# into the repository; the last line says where. They follow the Mac's light or dark appearance.
#
# The terminal needs Accessibility and Screen Recording (System Settings › Privacy & Security) for
# the window work and the captures: give them once. The before copy is built in a worktree of the
# base kept at .build/screenshots/base, so later runs rebuild only what changed. Building replaces
# build/Oatcake.app in each.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# Every copy has this bundle ID, so its settings, windows and notifications are its own and never
# your installed Oatcake's (local.oatcake).
BUNDLE_ID=local.oatcake.screenshots
ALL_SCREENS=(home summary transcript todos people whoswho)
WIDTH=1280
HEIGHT=800
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister

die() { echo "error: $*" >&2; exit 1; }

# origin/trunk as last fetched, not a local trunk that may be far behind it.
BASE_REF=origin/trunk
SCREENS=()
while (($#)); do
    case "$1" in
        --base) [[ $# -ge 2 ]] || die "--base needs a commit, or none."; BASE_REF="$2"; shift 2 ;;
        --base=*) BASE_REF="${1#--base=}"; shift ;;
        -h|--help) sed -n '2,19p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        -*) die "Unknown option $1 (see Scripts/screenshots.sh --help)." ;;
        *)
            [[ " ${ALL_SCREENS[*]} " == *" $1 "* ]] || die "There's no screen called $1. The screens: ${ALL_SCREENS[*]}."
            SCREENS+=("$1"); shift ;;
    esac
done
((${#SCREENS[@]})) || SCREENS=("${ALL_SCREENS[@]}")
SIDES=(after)
[[ $BASE_REF == none ]] || SIDES=(before after)

TEMP="${TMPDIR:-/tmp}"
OUT="$(mktemp -d "${TEMP%/}/oatcake-screenshots.XXXXXX")"
WORK="$(mktemp -d "${TEMP%/}/oatcake-screenshots-work.XXXXXX")"
HELPER="$WORK/screenshot-helper"
LIB="$WORK/library"
PRISTINE="$WORK/library-as-written"
COPIES=()
RUNNING=""

# Quits a copy by its process ID: its helpers first (the menu bar item, a language model), then it.
quit_copy() {
    local pid="$1" child
    for child in $(pgrep -P "$pid" || true); do kill "$child" 2>/dev/null || true; done
    kill "$pid" 2>/dev/null || true
    for _ in $(seq 1 40); do
        kill -0 "$pid" 2>/dev/null || return 0
        sleep 0.25
    done
    kill -KILL "$pid" 2>/dev/null || true
}

# However the run ends: every copy quit, unregistered and deleted, with its settings, saved windows
# and caches. A copy left registered could be handed a click on one of its notifications.
cleanup() {
    local status=$? copy pid
    trap - EXIT
    set +e
    if [[ -n $RUNNING ]]; then quit_copy "$RUNNING"; fi
    if [[ -x $HELPER ]]; then
        for copy in ${COPIES[@]+"${COPIES[@]}"}; do
            for pid in $("$HELPER" pids "$BUNDLE_ID" "$copy"); do quit_copy "$pid"; done
        done
    fi
    for copy in ${COPIES[@]+"${COPIES[@]}"}; do
        "$LSREGISTER" -u "$copy/Contents/Resources/OatcakeRecorder.app" >/dev/null 2>&1
        "$LSREGISTER" -u "$copy" >/dev/null 2>&1
    done
    [[ -d $WORK ]] && rm -rf "$WORK"
    # Nothing to show: no folder left behind.
    rmdir "$OUT" 2>/dev/null
    defaults delete "$BUNDLE_ID" >/dev/null 2>&1
    rm -f "$HOME/Library/Preferences/$BUNDLE_ID.plist"
    rm -rf "$HOME/Library/Saved Application State/$BUNDLE_ID.savedState" "$HOME/Library/Caches/$BUNDLE_ID" \
        "$HOME/Library/HTTPStorages/$BUNDLE_ID" "$HOME/Library/HTTPStorages/$BUNDLE_ID.binarycookies" "$HOME/Library/WebKit/$BUNDLE_ID"
    exit "$status"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

swiftc -O -o "$HELPER" "$ROOT/Scripts/screenshot-helper.swift"
"$HELPER" check
if [[ -n "$("$HELPER" running "$BUNDLE_ID")" ]]; then
    die "A copy with the bundle ID $BUNDLE_ID is running already, from another run of this script. Let that finish, or quit it."
fi
defaults delete "$BUNDLE_ID" >/dev/null 2>&1 || true

# The made-up library, written once so that every capture shows the same meetings at the same
# times, and where in it the screens are.
write_library() {
    mkdir -p "$LIB"
    python3 -I "$ROOT/Scripts/sample-library.py" "$LIB" >/dev/null || die "Scripts/sample-library.py couldn't write the sample library."
    LONG_MEETING="$(plutil -extract longMeeting raw -o - "$LIB/sample.json")" || die "The sample library doesn't say where its long meeting is."
    WAITING="$(plutil -extract waiting raw -o - "$LIB/sample.json")" || die "The sample library doesn't say what's waiting under Who's who."
    ditto "$LIB" "$PRISTINE"
}

# The library as it was written, at $LIB again, whatever the copy before changed in it.
fresh_library() {
    rm -rf "$LIB"
    ditto "$PRISTINE" "$LIB" || die "The sample library couldn't be put back at $LIB."
}

# Refuses to go on unless the copy's settings keep it to the library. A copy started without them
# writes its own, which name your own Meetings folder and your own name.
check_library() {
    python3 -I - "$LIB" <<'EOF' || die "The sample library's settings ($LIB/data/config.json) don't keep a copy to it, so nothing was opened."
import json, os, sys
library = os.path.realpath(sys.argv[1])
with open(os.path.join(library, "data", "config.json"), encoding="utf-8") as f:
    config = json.load(f)
sys.exit(0 if os.path.realpath(config.get("outputDir") or "/") == os.path.join(library, "Meetings")
         and config.get("myName") == "John Doe" and (config.get("llm") or {}).get("model") == "own" else 1)
EOF
}

# Builds a copy from a checkout with Scripts/bundle.sh, ad-hoc signed, then gives it the bundle ID.
build_copy() {
    local tree="$1" side="$2"
    local log="$OUT/build-$side.log" copy="$WORK/$side/Oatcake.app"
    echo "Building the $side copy (log: $log)…"
    if ! (cd "$tree" && env -u OATCAKE_BIN -u OATCAKE_REQUIRE_SIGNING -u OATCAKE_SIGN_KEYCHAIN OATCAKE_SIGN_IDENTITY=- \
          Scripts/bundle.sh debug) >"$log" 2>&1; then
        tail -n 30 "$log" >&2
        die "Building the $side copy failed. Its log: $log"
    fi
    mkdir -p "$WORK/$side"
    COPIES+=("$copy")
    ditto "$tree/build/Oatcake.app" "$copy"
    /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $BUNDLE_ID" "$copy/Contents/Info.plist"
    codesign --force --options runtime --entitlements "$tree/Resources/Oatcake.entitlements" --sign - "$copy" >>"$log" 2>&1
    codesign --verify --deep --strict "$copy" >>"$log" 2>&1 || die "The $side copy's signature doesn't check out. Its log: $log"
}

# The base, checked out in a worktree of its own, with llama.cpp's archive from this checkout so it
# isn't downloaded again.
prepare_base() {
    local base="$ROOT/.build/screenshots/base" commit archive
    commit="$(git -C "$ROOT" rev-parse --verify --quiet "$BASE_REF^{commit}")" \
        || die "There's no commit called $BASE_REF here. Name one with --base, or say --base none."
    echo "Before: $BASE_REF, $(git -C "$ROOT" log -1 --format='%h %s' "$commit")"
    if [[ -e $base/.git ]]; then
        git -C "$base" checkout --quiet --force --detach "$commit"
    else
        rm -rf "$base"
        mkdir -p "$(dirname "$base")"
        git -C "$ROOT" worktree add --quiet --force --detach "$base" "$commit"
    fi
    mkdir -p "$base/.build/llama"
    for archive in "$ROOT"/.build/llama/llama-*-bin-macos-arm64.tar.gz; do
        if [[ -f $archive && ! -f $base/.build/llama/${archive##*/} ]]; then
            cp -c "$archive" "$base/.build/llama/" 2>/dev/null || cp "$archive" "$base/.build/llama/"
        fi
    done
    BASE_TREE="$base"
}

# What the copy opens on: Home, a meeting on a tab, To-dos or People, as it was left the time before.
# Who's who isn't kept, so it's chosen in the sidebar once the window is up.
set_defaults() {
    defaults delete "$BUNDLE_ID" >/dev/null 2>&1 || true
    # Things done once, at a first launch, that have no business in a copy like this.
    defaults write "$BUNDLE_ID" earlierPermissionsWithdrawn -bool YES
    defaults write "$BUNDLE_ID" electronCleanUpDone -bool YES
    defaults write "$BUNDLE_ID" openFolders -array Work Clients
    defaults write "$BUNDLE_ID" lastFolder -string ""
    # Each person's colour, the same in every capture. Left alone, people take the next free colour
    # in the order they're first drawn, which isn't the same on every screen.
    defaults write "$BUNDLE_ID" personColors -dict john -int 0 jane -int 1 joe -int 2 richard -int 3
    case "$1" in
        home|whoswho) defaults write "$BUNDLE_ID" lastScreen -string home ;;
        summary|transcript)
            defaults write "$BUNDLE_ID" lastScreen -string meeting
            defaults write "$BUNDLE_ID" lastMeeting -string "$LONG_MEETING"
            defaults write "$BUNDLE_ID" meetingTab -string "$1" ;;
        todos|people) defaults write "$BUNDLE_ID" lastScreen -string "$1" ;;
    esac
}

# Captures the window once it has stopped changing: two captures half a second apart the same.
capture() {
    local window="$1" file="$2" previous="$WORK/previous.png"
    rm -f "$previous"
    sleep 1
    for _ in $(seq 1 16); do
        screencapture -x -o -l "$window" "$file" || return 1
        if [[ -f $previous ]] && cmp -s "$file" "$previous"; then return 0; fi
        cp "$file" "$previous"
        sleep 0.5
    done
    echo "(still changing after 8 seconds, so the last capture is kept) " >&2
}

# One screen of one copy, opened fresh: a new library, the screen's defaults, and the copy started
# in the background on them.
shoot() {
    local side="$1" screen="$2" copy="$WORK/$1/Oatcake.app" pid window
    for pid in $("$HELPER" pids "$BUNDLE_ID" "$copy"); do quit_copy "$pid"; done
    fresh_library
    set_defaults "$screen"
    check_library
    open -g -n -a "$copy" --env "OATCAKE_DATA_DIR=$LIB/data" --env "REGISTRY_URL=http://127.0.0.1:9" \
        --args -ApplePersistenceIgnoreState YES
    pid="$("$HELPER" pid "$BUNDLE_ID" "$copy" 30)" || return 1
    RUNNING="$pid"
    local ok=0
    if window="$("$HELPER" window "$pid" main "$WIDTH" "$HEIGHT" 30)"; then
        if [[ $screen != whoswho ]] || "$HELPER" select "$pid" main "$WAITING" 15; then
            capture "$window" "$OUT/$side/$screen.png" && ok=1
        fi
    fi
    "$HELPER" front "$pid" || echo "warning: the $side copy came to the front." >&2
    quit_copy "$pid"
    RUNNING=""
    # Nothing on these screens downloads a model; if anything ever did, it would be here.
    if [[ -d $LIB/data/models ]] && [[ -n "$(find "$LIB/data/models" -type f -print -quit)" ]]; then
        die "The $side copy downloaded model files ($LIB/data/models) on the $screen screen. Stopped."
    fi
    ((ok))
}

write_library
build_copy "$ROOT" after
if [[ $BASE_REF != none ]]; then
    prepare_base
    build_copy "$BASE_TREE" before
fi

FAILED=()
for side in "${SIDES[@]}"; do
    mkdir -p "$OUT/$side"
    for screen in "${SCREENS[@]}"; do
        printf '%s %s… ' "$side" "$screen"
        if shoot "$side" "$screen"; then echo done; else echo failed; FAILED+=("$side/$screen"); fi
    done
done

echo "Screenshots: $OUT"
if ((${#FAILED[@]})); then
    echo "Not taken: ${FAILED[*]}" >&2
    exit 1
fi
