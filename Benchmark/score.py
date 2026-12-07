"""Scores the benchmark's results against the test call's answer key.

python3 -I score.py <results dir> <key.json> [model ...]  -> a table per model, and details on request (-v).
"""
import datetime as dt, json, os, re, statistics, sys

MEETING = dt.date(2026, 11, 24)  # a Tuesday
WEEKDAYS = ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday"]
ORDINALS = {w: i + 1 for i, w in enumerate("first second third fourth fifth sixth seventh eighth ninth tenth eleventh twelfth thirteenth fourteenth fifteenth sixteenth seventeenth eighteenth nineteenth twentieth".split())}
ORDINALS.update({"twenty-first": 21, "twenty-second": 22, "twenty-third": 23, "twenty-fourth": 24, "twenty-fifth": 25, "twenty-sixth": 26, "twenty-seventh": 27, "twenty-eighth": 28, "twenty-ninth": 29, "thirtieth": 30, "thirty-first": 31})
MONTHS = {"nov": 11, "november": 11, "dec": 12, "december": 12}


def due_date(text):
    """The date a to-do's due field means, from the meeting's date. None when it names none."""
    t = text.lower().strip()
    if not t:
        return None
    if "launch day" in t:
        return dt.date(2026, 12, 8)
    if "tomorrow" in t:
        return MEETING + dt.timedelta(days=1)
    m = re.search(r"\b(\d{4})-(\d{2})-(\d{2})\b", t)
    if m:
        return dt.date(int(m[1]), int(m[2]), int(m[3]))
    day = None
    m = re.search(r"\b(\d{1,2})(st|nd|rd|th)?\b", t)
    if m and 1 <= int(m[1]) <= 31:
        day = int(m[1])
    for word, n in sorted(ORDINALS.items(), key=lambda x: -len(x[0])):
        if re.search(r"\b" + word + r"\b", t):
            day = n
            break
    month = next((n for w, n in MONTHS.items() if re.search(r"\b" + w + r"\b", t)), None)
    if day:
        return dt.date(2026, month or (11 if day >= 24 else 12), day)
    for i, w in enumerate(WEEKDAYS):
        if w in t or re.search(r"\b" + w[:3] + r"\b", t):
            ahead = (i - MEETING.weekday()) % 7 or 7
            d = MEETING + dt.timedelta(days=ahead)
            if "next week" in t or re.search(w + r" week", t) or "end of next week" in t:
                d += dt.timedelta(days=7 if d.isocalendar()[1] == MEETING.isocalendar()[1] else 0)
            return d
    if "end of next week" in t:
        return dt.date(2026, 12, 4)
    return None


def parse_todos(text):
    out = []
    for line in text.splitlines():
        m = re.match(r"\s*[-*] \[( |x|X)\] (.*)", line)
        if not m:
            continue
        pieces = [p.strip() for p in re.split(r" [—–-] ", m[2])]
        todo = {"text": pieces[0], "owner": "", "due": "", "line": line.strip()}
        for p in pieces[1:]:
            if re.match(r"^due\b", p, re.I):
                todo["due"] = re.sub(r"^due\s*", "", p, flags=re.I)
            elif re.match(r"^\[\d+:\d+\]$", p):
                pass
            else:
                todo["owner"] = p
        out.append(todo)
    return out


def score_todos(text, key):
    todos = parse_todos(text)
    used, found, owner_ok, due_ok, problems = set(), 0, 0, 0, []
    for item in key["todos"]:
        # Of the to-dos that match, the one with the right owner, so a second to-do that mentions
        # the same thing doesn't take its place.
        hits = [i for i, t in enumerate(todos) if i not in used and re.search(item["match"], t["text"], re.I)]
        hit = next((i for i in hits if todos[i]["owner"].lower() == item["owner"].lower()), hits[0] if hits else None)
        if hit is None:
            if not item.get("optional"):
                problems.append("missing: " + item["id"])
            continue
        used.add(hit)
        if item.get("optional"):
            continue
        found += 1
        t = todos[hit]
        if t["owner"].lower() == item["owner"].lower() or (item["owner"] == "John Doe" and t["owner"].lower() in ("you", "john doe")):
            owner_ok += 1
        else:
            problems.append(f"owner {item['id']}: {t['owner'] or '(none)'} (want {item['owner']})")
        want = dt.date.fromisoformat(item["due"]) if item["due"] else None
        got = due_date(t["due"])
        if got == want:
            due_ok += 1
        else:
            problems.append(f"due {item['id']}: '{t['due']}' -> {got} (want {want})")
    extras = [t["line"] for i, t in enumerate(todos) if i not in used]
    rejected = [r["id"] for r in key["rejected"] for t in todos if re.search(r["match"], t["text"], re.I)]
    return {"todos": len(todos), "found": found, "owner": owner_ok, "due": due_ok, "extras": extras, "rejected": rejected, "problems": problems}


def score_summary(text, key):
    t = text.lower()
    present = [d["id"] for d in key["decisions"] if any(re.search(m, t, re.I) for m in d["match"])]
    return {"decisions": len(present), "missing": [d["id"] for d in key["decisions"] if d["id"] not in present], "words": len(text.split())}


def score_names(path, key):
    got = json.load(open(path))
    right = wrong = invented = 0
    notes = []
    for letter, want in key["names"].items():
        name = got.get(letter, "-")
        name = None if name == "-" else name
        if want is None:
            if name:
                invented += 1
                notes.append(f"{letter}: invented {name}")
        # Most surnames are never said in the call, so the first name alone is right too.
        elif name and name.lower() in (want.lower(), want.split()[0].lower()):
            right += 1
        elif name:
            wrong += 1
            notes.append(f"{letter}: {name} (want {want})")
    if "error" in got:
        notes.append("error: " + got["error"])
    return right, wrong, invented, notes


def score_ask(text, spec):
    """Whether the answer holds everything the key expects, and which of the key's wrong versions it
    mentions. A mention isn't a mistake on its own: "Joe offered, but Jane Roe got the clips" names
    the clips too. So those answers are listed for reading, not marked wrong."""
    t = text.lower().split("\n", 1)[-1]
    ok = all(re.search(e, t) for e in spec["expect"])
    return ok, [n for n in spec["not"] if re.search(n, t)]


def server_stats(path):
    """Per request: the task and run it was for, prompt tokens and ms, generated tokens and ms.
    run.sh's log has a "==== <task> <run>" line before each task's share of llama.cpp's log."""
    rows, task, run = [], None, None
    for line in open(path, errors="replace"):
        m = re.match(r"==== (\S+) (\d+)", line)
        if m:
            task, run = m[1], int(m[2])
            continue
        m = re.search(r"prompt eval time =\s*([\d.]+) ms /\s*(\d+) tokens", line)
        if m:
            rows.append({"task": task, "run": run, "prompt": int(m[2]), "pms": float(m[1])})
            continue
        m = re.search(r"\beval time =\s*([\d.]+) ms /\s*(\d+) tokens", line)
        if m and rows:
            rows[-1].update({"gen": int(m[2]), "gms": float(m[1])})
    return rows


def memory_peak(path):
    rss = fp = 0
    if not os.path.exists(path):
        return 0, 0
    for line in open(path):
        m = re.search(r"rss_kb=(\d+)", line)
        if m:
            rss = max(rss, int(m[1]))
        m = re.search(r"footprint=([\d.]+)(KB|MB|GB)", line)
        if m:
            v = float(m[1]) * {"KB": 1e-6, "MB": 1e-3, "GB": 1}[m[2]]
            fp = max(fp, v)
    return rss / 1e6, fp


def main():
    args = [a for a in sys.argv[1:] if not a.startswith("-")]
    verbose = "-v" in sys.argv
    # --scale=READ,WRITE: how many times slower another Mac reads (prompt) and writes (generates)
    # than this one, from llama.cpp's Apple silicon table (README). Adds that Mac's summary time.
    scale = next((tuple(map(float, a.split("=", 1)[1].split(","))) for a in sys.argv[1:] if a.startswith("--scale=")), None)
    results, key = args[0], json.load(open(args[1]))
    models = args[2:] or sorted(d for d in os.listdir(results) if os.path.isdir(os.path.join(results, d)))
    head = ("model", "decisions", "todos", "owner", "due", "extras", "rejected", "names", "inv", "ask", "summ s", "there s", "gen t/s", "summ tokens", "RSS GB")
    fmt = "%-34s %9s %9s %6s %6s %6s %8s %6s %4s %5s %6s %7s %7s %17s %6s"
    print(fmt % head)
    for model in models:
        d = os.path.join(results, model)
        runs = sorted(int(m[1]) for f in os.listdir(d) for m in [re.match(r"summary-(\d+)\.md", f)] if m)
        dec, found, owner, due, extras, rej, details = [], [], [], [], [], [], []
        for i in runs:
            s = open(os.path.join(d, f"summary-{i}.md")).read()
            if s.startswith("ERROR"):
                details.append(f"run {i}: {s.strip()[:200]}")
                continue
            sc = score_summary(s, key)
            dec.append(sc["decisions"])
            tp = os.path.join(d, f"todo-{i}.md")
            td = score_todos(open(tp).read() if os.path.exists(tp) else "", key)
            found.append(td["found"]); owner.append(td["owner"]); due.append(td["due"]); extras.append(len(td["extras"])); rej.append(len(td["rejected"]))
            details.append(f"run {i}: summary missing {sc['missing']} ({sc['words']} words); to-dos {td['todos']}: " + "; ".join(td["problems"]))
            for e in td["extras"]:
                details.append("    extra: " + e)
            for r in td["rejected"]:
                details.append("    REJECTED listed: " + r)
        nr = nw = ni = 0
        nfiles = sorted(f for f in os.listdir(d) if f.startswith("names-"))
        for f in nfiles:
            r, w, inv, notes = score_names(os.path.join(d, f), key)
            nr += r; nw += w; ni += inv
            if notes:
                details.append(f"{f}: " + "; ".join(notes))
        ask_ok = ask_n = 0
        for f in sorted(x for x in os.listdir(d) if x.startswith("ask-")):
            q = int(f.split("-")[1]) - 1
            ok, mentions = score_ask(open(os.path.join(d, f)).read(), key["ask"][q])
            ask_ok += ok; ask_n += 1
            if not ok:
                details.append(f"{f}: missed")
            if mentions:
                details.append(f"{f}: mentions {', '.join(mentions)}: read it")
        times = {}
        tp = os.path.join(d, "timings.tsv")
        if os.path.exists(tp):
            for line in open(tp):
                task, run, sec = line.split("\t")
                times.setdefault(task, []).append(float(sec))
        stats = server_stats(os.path.join(d, "server.log")) if os.path.exists(os.path.join(d, "server.log")) else []
        # A summary is several requests (summary, to-dos, chapters); add up each run's.
        per_run = {}
        for r in stats:
            if r["task"] == "summary" and "gms" in r:
                p = per_run.setdefault(r["run"], {"ms_read": 0.0, "ms_write": 0.0, "gen": 0})
                p["ms_read"] += r["pms"]; p["ms_write"] += r["gms"]; p["gen"] += r["gen"]
        there = max(((p["ms_read"] * scale[0] + p["ms_write"] * scale[1]) / 1000 for p in per_run.values()), default=0) if scale else None
        written = sum(r.get("gen", 0) for r in stats)
        gps = written / (sum(r.get("gms", 0) for r in stats) / 1000) if written else 0
        rss, fp = memory_peak(os.path.join(d, "memory.log"))
        mean = lambda xs: sum(xs) / len(xs) if xs else 0
        print(fmt % (
            model, "%.1f/%d" % (mean(dec), len(key["decisions"])), "%.1f/%d" % (mean(found), sum(not t.get("optional") for t in key["todos"])),
            "%.1f" % mean(owner), "%.1f" % mean(due), "%.1f" % mean(extras), "%d" % sum(rej), "%d/%d" % (nr, sum(v is not None for v in key["names"].values()) * len(nfiles)),
            ni, "%d/%d" % (ask_ok, ask_n), "%.0f" % max(times.get("summary", [0])), "-" if there is None else "%.0f" % there,
            "%.0f" % gps, ",".join(str(p["gen"]) for _, p in sorted(per_run.items())), "%.1f" % max(rss, fp)))
        if verbose:
            for line in details:
                print("    " + line)


if __name__ == "__main__":
    main()
