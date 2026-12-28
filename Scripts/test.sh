#!/bin/bash
# Runs the core's tests (Tests/OatcakeCoreTests), as the Test and Release workflows do.
#
#   Scripts/test.sh                       every test
#   Scripts/test.sh --filter ParseTests   some of them (swift test's --filter and --skip)
#
# Use this rather than `swift test`:
#   - The tests get a data folder of their own, deleted afterwards. Anything a test reaches through a
#     default in Paths goes there, not in the folder your own Oatcake keeps its data in.
#   - They run one at a time. Side by side on a build machine's three cores, the tests that hold a
#     thread (waiting on a tool, or comparing a whole made-up library) left none for the others, which
#     stood still for up to half a minute, and those that go by the clock failed now and then.
#   - With only the Command Line Tools, Swift is told where the plugin for the tests' macros is.
#   - A test that hangs would otherwise hang for hours and say nothing. After five minutes this says
#     where the tests are stuck, stops them, and fails. Building isn't counted in the five minutes.
set -euo pipefail
cd "$(dirname "$0")/.."

plugin=()
testing="$(xcode-select -p)/usr/lib/swift/host/plugins/testing" # Xcode has it elsewhere, and finds it
if [[ -d "$testing" ]]; then plugin=(-Xswiftc -plugin-path -Xswiftc "$testing"); fi

# The process $1 and all it has started, itself last.
family() {
    local child
    for child in $(pgrep -P "$1"); do family "$child"; done
    echo "$1"
}

tests=""
data="$(mktemp -d "${TMPDIR:-/tmp}/oatcake-tests.XXXXXX")"
finish() {
    # The tests are in the background, where Ctrl-C doesn't reach them.
    if [[ -n "$tests" ]]; then kill $(family "$tests") 2>/dev/null || true; fi
    rm -rf "$data"
}
trap finish EXIT
trap 'exit 130' INT TERM
export OATCAKE_DATA_DIR="$data"

swift build --build-tests ${plugin[@]+"${plugin[@]}"}
swift test --skip-build --no-parallel ${plugin[@]+"${plugin[@]}"} "$@" & tests=$!
SECONDS=0
while kill -0 "$tests" 2>/dev/null; do
    if (( SECONDS >= 300 )); then
        # The workflows' annotation; for anyone else, a line that says so.
        echo "${GITHUB_ACTIONS:+::error::}The tests were still running after five minutes. Where they're stuck:"
        for pid in $(family "$tests"); do
            # sample needs sudo for a program it isn't let into: a build machine gives it without asking.
            { sudo -n sample "$pid" 3 || sample "$pid" 3; } 2>/dev/null | sed -n '1,400p' || true
        done
        exit 1
    fi
    sleep 1
done
status=0
wait "$tests" || status=$?
tests=""
exit "$status"
