# Language-model benchmark

Measures how well and how quickly one of Oatcake's own models writes. It uses Oatcake's own code
for the summary (with its to-dos and chapters), the name suggestions and Ask, with the same prompts,
sampling and llama.cpp server as the app, on a made-up call that comes with an answer key. Use it
before you change a model, a llama.cpp build or a reasoning default, and record what you find in
[docs/models.md](../docs/models.md).

## The test call

`call.py` writes it: a 35-minute product-launch planning call between six people with placeholder
names, plus `key.json`, which lists the 10 decisions a summary should keep, the 14 to-dos (with
owners and due dates), the ideas that were rejected or reversed, who's who for name suggestions
(one person's name is never said), and two Ask questions with what a right answer contains.

## Running it

```sh
Scripts/bundle.sh                         # once, for the llama.cpp server it runs
Benchmark/run.sh qwen3.6-35b-a3b off      # every task with reasoning off, 3 runs
Benchmark/run.sh qwen3.6-35b-a3b on       # and with it on
python3 -I Benchmark/score.py .build/benchmark/results .build/benchmark/call/key.json --scale=9.6,2.9 -v
```

`run.sh <model id> [on|off|default] [runs] [tasks]` takes any id in `LocalModels.all`. `default`
leaves each task as the model starts in Oatcake. A missing model file is downloaded the way Oatcake
downloads it. Everything goes in `OATCAKE_BENCH_DIR` (default `.build/benchmark`), so your own
Oatcake folder and Ollama's aren't touched. The model files are large: remove that folder when
you're done. `OatcakeBench` started by hand, without the data folder the script gives it, stops before
it does anything. The script waits while Oatcake is recording or running its own model, because they share
the Mac's memory and GPU. Quit Oatcake for the most even timings.

To try a model Oatcake doesn't offer yet, add its `LocalModel` on a branch, with the sampling its
model card gives, and run it the same way.

To try one of llama.cpp's server options, set its `LLAMA_ARG_` variable (`llama-server --help` names
them) and a tag, so the results go in a folder of their own. An option Oatcake already starts the server
with wins over the variable. This is how Qwen4's multi-token prediction could be tried, with Qwen4 added
on a branch as above, before Oatcake started Qwen4 with it (`--spec-type draft-mtp`):

```sh
OATCAKE_BENCH_TAG=mtp LLAMA_ARG_SPEC_TYPE=draft-mtp LLAMA_ARG_SPEC_DRAFT_MODEL=/path/to/mtp-Qwen4-35B-A3B-Q8_0.gguf \
    Benchmark/run.sh qwen4-35b-a3b off
```

## Reading the table

`score.py` checks each result against the key:

- **decisions**: how many of the 10 the summary mentions (keywords only).
- **todos, owner, due**: how many of the 14 to-dos it found, and how many of those have the right owner and due date.
- **extras, rejected**: to-dos that aren't in the key, and rejected ideas listed as to-dos.
- **names, inv**: name suggestions right out of those that could be, and names invented for the person who's never named.
- **ask**: Ask answers that hold what the key expects. With `-v`, answers that mention a wrong version
  (the clips Joe Bloggs didn't take, Android being dropped) are listed: read those, because a right
  answer can mention one to say it was reversed.
- **summ s**: the slowest summary here, from start to finish, including starting the model.
- **there s**: the same work on another Mac, with `--scale=READ,WRITE` (below).
- **gen t/s, summ tokens**: writing speed, and the tokens written for each summary (with reasoning on, the reasoning is in them).
- **RSS GB**: the server's peak memory.

The keyword check can't tell a right number from a wrong one, so the summaries are also read
against the transcript, blind. See [grading.md](grading.md):

```sh
python3 -I Benchmark/blind.py hide .build/benchmark/results .build/benchmark/grade qwen3.6-35b-a3b-reasoning-off qwen3.6-35b-a3b-reasoning-on
# one grader per .build/benchmark/grade/batchN, each report saved to a file
python3 -I Benchmark/blind.py tally .build/benchmark/results report-1.md report-2.md report-3.md
```

## Another Mac's time

Oatcake aims for a summary within two minutes on a 2023 MacBook Pro (M3 Pro, 14-core GPU), the
slowest Pro chip since 2022. `--scale=READ,WRITE` says how many times slower that Mac reads the
prompt and writes the reply than the Mac you ran on. Work them out from llama.cpp's speed table for
Apple silicon ([discussion #4167](https://github.com/ggml-org/llama.cpp/discussions/4167)), Q4_0
columns. Reading scales with GPU cores and writing with memory bandwidth. For a 32-core M5 Max,
which the table doesn't list, scale its 40-core row: reading 3,220 t/s × 32/40 against the M3 Pro's
269 gives 9.6; writing 120 t/s × 460/614 against 30.7 gives 2.9. The table measures a small dense
model, so treat the result as an estimate.

## What varies

Models are sampled as their makers advise, never greedily, so runs differ. The same model has scored
several mistakes apart on different days, so compare models measured in the same session, run at
least three times each, and don't rank models a mistake or two apart.
