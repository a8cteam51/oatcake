#!/bin/bash
# Runs one of Oatcake's language models through the benchmark (Benchmark/README.md).
#
#   Benchmark/run.sh <model id> [on|off|default] [runs] [tasks]
#
#   on / off    every task's reasoning switch on, or off (default: each as the model starts in Oatcake)
#   runs        how many summaries and name suggestions (default 3; Ask gets one fewer of each question)
#   tasks       summary,names,ask (the default) or any of them
#
# Everything goes in OATCAKE_BENCH_DIR (default .build/benchmark): the model files in data/, the test
# call in call/, and each run's replies, timings, llama.cpp log and memory in results/<model>-<switch>/
# (with -<OATCAKE_BENCH_TAG> on the end when that's set). llama.cpp's server takes its options from
# LLAMA_ARG_ variables too, so one can be tried without changing Oatcake: give the run a tag.
# Your own Oatcake folder and Ollama's are left alone. It uses the llama.cpp server from
# build/Oatcake.app (Scripts/bundle.sh first), or the folder OATCAKE_LLAMA_DIR names.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIR="${OATCAKE_BENCH_DIR:-$ROOT/.build/benchmark}"
LLAMA="${OATCAKE_LLAMA_DIR:-$ROOT/build/Oatcake.app/Contents/Resources/llama}"
id="${1:?usage: Benchmark/run.sh <model id> [on|off|default] [runs] [tasks]}"
switch="${2:-default}"; runs="${3:-3}"; tasks="${4:-summary,names,ask}"
if [[ ! -x "$LLAMA/llama-server" ]]; then
    echo "error: no llama-server in $LLAMA. Run Scripts/bundle.sh, or set OATCAKE_LLAMA_DIR." >&2
    exit 1
fi
case "$switch" in on|off) reasoning=(--reasoning "$switch"); name="$id-reasoning-$switch" ;; default) reasoning=(); name="$id" ;;
    *) echo "error: the reasoning switch is on, off or default, not $switch." >&2; exit 1 ;; esac
tag="${OATCAKE_BENCH_TAG:-}"
if [[ -n "$tag" ]]; then reasoning+=(--tag "$tag"); name="$name-$tag"; fi

mkdir -p "$DIR/data" "$DIR/results"
[[ -f "$DIR/call/key.json" ]] || python3 -I "$ROOT/Benchmark/call.py" "$DIR/call"
swift build --quiet --product OatcakeBench
BIN="$(swift build --show-bin-path)/OatcakeBench"

# Never beside a recording, or beside Oatcake's own model: the Mac's memory and GPU are shared.
while pgrep -xq oatcake-recorder || pgrep -f "Application Support/Oatcake/models/llm" >/dev/null; do
    echo "$(date +%T) waiting: Oatcake is recording or running its model"; sleep 60
done

out="$DIR/results/$name"; mkdir -p "$out"
touch "$out/.watching"
( while [[ -f "$out/.watching" ]]; do
    for pid in $(pgrep -f "llama-server -m $DIR/data/models/llm" || true); do
        echo "$(date +%s) $pid rss_kb=$(ps -o rss= -p "$pid" | tr -d ' ') $(footprint "$pid" 2>/dev/null | awk '{ for (i = 1; i < NF; i++) if ($i == "Footprint:") { print "footprint=" $(i + 1) $(i + 2); exit } }')"
    done; sleep 2
  done ) >> "$out/memory.log" &
trap 'rm -f "$out/.watching"' EXIT  # stops the watcher if the run fails, too
start=$(date +%s)
OATCAKE_DATA_DIR="$DIR/data" OATCAKE_LLAMA_DIR="$LLAMA" OLLAMA_MODELS="$DIR/no-ollama" \
    "$BIN" "$id" --call "$DIR/call" --out "$DIR/results" --runs "$runs" --tasks "$tasks" ${reasoning[@]+"${reasoning[@]}"} 2>&1 | tee "$out/harness.log"
rm -f "$out/.watching"; wait
echo "$(date +%T) $name finished in $(( $(date +%s) - start )) s"
