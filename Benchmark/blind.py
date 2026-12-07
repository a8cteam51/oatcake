"""Blind grading of the benchmark's summaries (Benchmark/README.md).

  python3 -I Benchmark/blind.py hide <results dir> <grade dir> <result> [<result> ...]
      Copies each result's summaries into <grade dir>/batchN/ under random labels (S01, S02, ...), with
      the call's transcript beside them. Batch N holds run N of every result, so each grader sees every
      model once and a strict or lenient grader falls evenly across them. Which label is which goes in
      <results dir>/labels.json, outside what the graders read.

  python3 -I Benchmark/blind.py tally <results dir> <report> [<report> ...]
      Adds up the graders' reports (in the form Benchmark/grading.md asks for) by result.
"""
import json, os, random, re, shutil, sys


def hide(results, grade, names):
    have = {n: {int(m[1]) for f in os.listdir(os.path.join(results, n)) for m in [re.match(r"summary-(\d+)\.md$", f)] if m} for n in names}
    runs = sorted(set.union(*have.values()))
    short = [f"{n} (has {sorted(r)})" for n, r in have.items() if r != set(runs)]
    if short:
        sys.exit(f"every result needs runs {runs}, but some don't: " + ", ".join(short))
    labels = random.sample(range(1, len(names) * len(runs) + 1), len(names) * len(runs))
    shutil.rmtree(grade, ignore_errors=True)
    key, i = {}, 0
    for run in runs:
        os.makedirs(os.path.join(grade, f"batch{run}"))
        for name in random.sample(names, len(names)):
            label = "S%02d" % labels[i]; i += 1
            key[label] = f"{name} run {run}"
            shutil.copy(os.path.join(results, name, f"summary-{run}.md"), os.path.join(grade, f"batch{run}", label + ".md"))
    call = os.path.join(os.path.dirname(os.path.abspath(results)), "call", "transcript.md")
    shutil.copy(call, os.path.join(grade, "transcript.md"))
    json.dump(dict(sorted(key.items())), open(os.path.join(results, "labels.json"), "w"), indent=2)
    print(f"{i} summaries in {len(runs)} batches of {len(names)}")


def tally(results, reports):
    key = json.load(open(os.path.join(results, "labels.json")))
    found = {}
    for report in reports:
        for block in re.split(r"^### ", open(report).read(), flags=re.M)[1:]:
            label = block.split()[0]
            serious = re.search(r"SERIOUS \((\d+)\)", block)
            minor = re.search(r"MINOR \((\d+)\)", block)
            if label in key and serious and minor:
                found[label] = (int(serious[1]), int(minor[1]))
    missing = sorted(set(key) - set(found))
    if missing:
        print("not graded:", ", ".join(missing))
    by = {}
    for label, (serious, minor) in found.items():
        name, run = key[label].rsplit(" run ", 1)
        by.setdefault(name, []).append((int(run), serious, minor))
    print("%-34s %8s %6s  %s" % ("result", "serious", "minor", "per run (serious/minor)"))
    for name, rows in sorted(by.items(), key=lambda x: sum(r[1] for r in x[1])):
        rows.sort()
        print("%-34s %8d %6d  %s" % (name, sum(r[1] for r in rows), sum(r[2] for r in rows), "  ".join(f"{r[0]}: {r[1]}/{r[2]}" for r in rows)))


if __name__ == "__main__":
    if len(sys.argv) >= 5 and sys.argv[1] == "hide":
        hide(sys.argv[2], sys.argv[3], sys.argv[4:])
    elif len(sys.argv) >= 4 and sys.argv[1] == "tally":
        tally(sys.argv[2], sys.argv[3:])
    else:
        print(__doc__)
        sys.exit(2)
