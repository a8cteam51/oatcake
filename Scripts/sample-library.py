"""A made-up Oatcake library, for screenshots and for trying a build without your own meetings.

    python3 -I Scripts/sample-library.py <folder>

writes <folder>/data, a data folder to start a copy of Oatcake on (OATCAKE_DATA_DIR), and
<folder>/Meetings, the Meetings folder its settings name. Dated back from today:

  Work/Launches/… Pebble launch planning   Benchmark/call.py's 35-minute call, with a summary,
                                           to-dos (two ticked), chapters and notes
  Work/Team weekly/… Team weekly           two weeks of it
  Clients/Acme/… Acme kickoff              a meeting carried on after a break
  … John & Jane 1-1                        at the top level
  data/recordings/…                        a call waiting under Who's who, already analysed

Its settings (data/config.json) keep a copy to itself: your name is John Doe, there's no calendar,
no update checks, call reminders, call notices, menu bar item or running in the background, and the
language model is a server "of your own" at an address nothing listens on, so nothing is ever
downloaded. <folder>/sample.json says where the long meeting is and what the waiting call is
called, for Scripts/screenshots.sh. Every name is made up.
"""
import datetime, importlib.util, json, os, re, sys, tempfile, wave

HERE = os.path.dirname(os.path.abspath(__file__))
MY_NAME = "John Doe"

sys.dont_write_bytecode = True  # no __pycache__ left in Benchmark/
spec = importlib.util.spec_from_file_location("call", os.path.join(HERE, "..", "Benchmark", "call.py"))
call = importlib.util.module_from_spec(spec)
spec.loader.exec_module(call)

NOW = datetime.datetime.now().astimezone()
TODAY = NOW.date()
DAYS = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
MONTHS = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]


def workday(days_ago):
    """The day `days_ago` days back, or the weekday before it."""
    day = TODAY - datetime.timedelta(days=days_ago)
    while day.weekday() >= 5:
        day -= datetime.timedelta(days=1)
    return day


def tuesday():
    """The latest Tuesday two days back or more: the day call.py's call is set on, so a due date keeps
    the weekday it was said with."""
    day = TODAY - datetime.timedelta(days=2)
    while day.weekday() != 1:
        day -= datetime.timedelta(days=1)
    return day


def later(day, days):
    """`days` after `day`, or the weekday after that."""
    day += datetime.timedelta(days=days)
    while day.weekday() >= 5:
        day += datetime.timedelta(days=1)
    return day


def at(day, hour, minute):
    """That day at that time, here."""
    return datetime.datetime(day.year, day.month, day.day, hour, minute).astimezone()


def iso(moment):
    return moment.astimezone(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%S.") + "%03dZ" % (moment.microsecond // 1000)


def recording_id(moment):
    """A recording's ID is when it started: 2026-11-05T14-00-02-000Z."""
    return moment.astimezone(datetime.timezone.utc).strftime("%Y-%m-%dT%H-%M-%S-000Z")


def due(day):
    """As the model writes a due date: "Fri, 11 Dec"."""
    return "%s, %d %s" % (DAYS[day.weekday()], day.day, MONTHS[day.month - 1])


def write(path, text):
    """A new file: nothing that's there already is written over."""
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "x", encoding="utf-8") as f:
        f.write(text)


def write_json(path, value):
    write(path, json.dumps(value, indent=2, ensure_ascii=False) + "\n")


def transcript(lines):
    """transcript.md: "**[mm:ss] Name:** text", or a line of its own (a part carried on)."""
    rows = [text if name is None else "**[%s] %s:** %s" % (call.clock(int(t)), name, text) for t, name, text in lines]
    return "\n\n".join(rows) + "\n"


def meeting(meetings, folder, title, start, minutes, participants, lines, summary="", todos=(), notes=(), chapters=(), extra=None):
    """Writes a meeting's folder and returns its path relative to the Meetings folder."""
    rel = os.path.join(folder, "%s %s" % (start.strftime("%Y-%m-%d %H%M"), title))
    out = os.path.join(meetings, rel)
    meta = {"title": title, "startedAt": iso(start), "endedAt": iso(start + datetime.timedelta(minutes=minutes)),
            "participants": participants, "recording": recording_id(start)}
    meta.update(extra or {})
    write_json(os.path.join(out, "meeting.json"), meta)
    write(os.path.join(out, "transcript.md"), transcript(lines))
    notes_md = "".join("- [%s] %s\n" % (call.clock(int(t)), text) for t, text in notes)
    if notes_md:
        write(os.path.join(out, "notes.md"), notes_md)
    if summary:
        # Oatcake copies your notes to the end of the summary, under their own heading.
        write(os.path.join(out, "summary.md"), summary.strip() + ("\n\n## Your notes\n\n" + notes_md if notes_md else "\n"))
    if todos:
        write(os.path.join(out, "todo.md"), "".join(line + "\n" for line in todos))
    if chapters:
        write(os.path.join(out, "chapters.md"), "".join("- [%s] %s\n" % (call.clock(int(t)), title) for t, title in chapters))
    return rel


def todo(task, owner, day=None, stamp=None, done=False):
    line = "- [%s] %s — %s" % ("x" if done else " ", task, owner)
    if day:
        line += " — due " + due(day)
    if stamp is not None:
        line += " — [%s]" % call.clock(int(stamp))
    return line


# --- The long call: Benchmark/call.py's, on a Tuesday last week or this.

CHAPTERS = [  # The line each topic starts with, and its title.
    ("Morning everyone.", "Opening"),
    ("Sure. So, overall we're in decent shape", "Status round"),
    ("Actually, before we get to the date", "Beta feedback themes"),
    ("So, the launch date.", "Moving the launch date"),
    ("Before we do the pricing proper", "Competitor comparison"),
    ("Pricing next.", "Pro pricing"),
    ("Right, support.", "Support plan"),
    ("OK, Android. Joe.", "Android beta"),
    ("Marketing plan.", "Marketing plan"),
    ("Engineering readiness.", "Engineering readiness"),
    ("OK, we're nearly out of time.", "Loose ends and recap"),
]

# Topic, then each point and the words of the line it rests on.
SUMMARY = [
    ("Launch date", [
        ("John Doe moved the launch from Thursday 3 December to Tuesday 8 December, giving the agency until the 4th for the launch video.", "Launch moves from Thursday the third"),
        ("The duplicate-notes sync bug is a launch blocker; Joe Bloggs expects the fix by Friday 4 December.", "Agreed, it's a blocker"),
    ]),
    ("Pricing", [
        ("Pro goes from £20 to £24 a month for new customers at launch; existing customers keep £20 for twelve months.", "So decided: Pro goes to twenty four"),
        ("Beta testers get three months of Pro free, with their codes emailed on launch day.", "Three months of Pro free for everyone"),
    ]),
    ("Support", [
        ("Two contract support agents are approved, £12,000 in total.", "Twelve thousand is approved"),
        ("No 24/7 phone line for launch: too expensive for now, and the sync fix should cut the tickets.", "I'm going to say no to the phone line"),
    ]),
    ("Android", [
        ("Android was first dropped from the launch, then kept: the Android beta ships a week after iOS, on 15 December, without widgets.", "We're not dropping Android"),
    ]),
    ("Marketing", [
        ("No TikTok campaign for this launch; it's revisited in January.", "I like the idea, but not for this launch"),
        ("No launch event: the launch is online only.", "Agreed. No launch event"),
    ]),
]

NOTES = [  # Typed during the call: the words of the line they were typed beside, and the note.
    ("So, the launch date.", "Launch video: agency needs until the 4th"),
    ("So decided: Pro goes to twenty four", "£24 new / £20 kept for a year"),
    ("I'm going to say no to the phone line", "No phone line, ask again after launch"),
    ("We're not dropping Android", "Android beta on the 15th, no widgets"),
]

TICKED = {"blog", "partners"}


def long_call(meetings, recordings):
    with tempfile.TemporaryDirectory() as scratch:
        # call.py says how long its call is; that isn't wanted here.
        stdout, sys.stdout = sys.stdout, open(os.devnull, "w")
        try:
            call.build(scratch)
        finally:
            sys.stdout.close()
            sys.stdout = stdout
        analysis = json.load(open(os.path.join(scratch, "analysis.json"), encoding="utf-8"))
        key = json.load(open(os.path.join(scratch, "key.json"), encoding="utf-8"))
        participants = json.load(open(os.path.join(scratch, "meeting.json"), encoding="utf-8"))["participants"]

    # analysis.json has the call's lines in order, with their times; call.py, who said each.
    lines = [(line["start"], call.NAMES[who], text) for line, (who, text) in zip(analysis["lines"], call.spliced())]
    minutes = int(lines[-1][0] // 60) + 1

    def time_of(words):
        for t, _, text in lines:
            if text.startswith(words) or words in text:
                return t
        sys.exit("error: no line of Benchmark/call.py's call says “%s”" % words)

    start = at(tuesday(), 10, 0)
    # The answer key's due dates are for a call on Tuesday 24 November 2026: they move with it, by whole weeks.
    shift = start.date() - datetime.date(2026, 11, 24)
    wrap_up = time_of("OK, we're nearly out of time.")
    todos = []
    for item in key["todos"]:
        if item.get("optional"):
            continue
        said = [t for t, _, text in lines if t >= wrap_up and re.search(item["match"], text, re.I)]
        day = datetime.date.fromisoformat(item["due"]) + shift if item["due"] else None
        todos.append(todo(item["task"], item["owner"], day, said[0] if said else None, item["id"] in TICKED))

    summary = "\n\n".join("## %s\n\n%s" % (topic, "\n".join("- %s [%s]" % (point, call.clock(int(time_of(words)))) for point, words in points))
                          for topic, points in SUMMARY)
    rel = meeting(meetings, "Work/Launches", "Pebble launch planning", start, minutes, participants, lines, summary=summary,
                  todos=todos, notes=[(time_of(words) + 20, text) for words, text in NOTES],
                  chapters=sorted((time_of(words), title) for words, title in CHAPTERS))

    # The same call again, recorded this morning and waiting under Who's who: analysed already, so
    # nothing is analysed (and no speech model fetched) when it's opened.
    waiting = "Pebble launch check-in"
    begun = (NOW - datetime.timedelta(hours=2)).replace(second=0, microsecond=0)
    folder = os.path.join(recordings, recording_id(begun))
    analysis.update(title=waiting, startedAt=iso(begun), endedAt=iso(begun + datetime.timedelta(minutes=minutes)))
    suggestions = {"A": {"name": "Jane Smith", "how": "transcript", "detail": "“Jane, what's left?”"},
                   "B": {"name": "Joe Bloggs", "how": "transcript", "detail": "“Joe, do you want to start with engineering?”"}}
    for speaker in analysis["speakers"] + [dict(id="me", quotes=[])]:
        said = [line for line in analysis["lines"] if line["speaker"] == speaker["id"] and len(line["text"].split()) >= 6][:3]
        quotes = [{"text": line["text"], "start": line["start"], "end": line["end"], "clip": "%s-%d.wav" % (speaker["id"], n + 1)}
                  for n, line in enumerate(said)]
        for quote in quotes:
            silence(os.path.join(folder, "clips", quote["clip"]))
        if speaker["id"] == "me":
            analysis["me"]["quotes"] = quotes
        else:
            speaker["quotes"] = quotes
            if speaker["id"] in suggestions:
                speaker["suggestion"] = suggestions[speaker["id"]]
    write_json(os.path.join(folder, "call.json"), {"title": waiting, "folder": "Work/Launches", "startedAt": iso(begun),
                                                   "attendees": [p for p in participants if p != MY_NAME]})
    write_json(os.path.join(folder, "analysis.json"), analysis)
    return rel, waiting


def silence(path, seconds=0.2):
    """A clip of nothing: Who's who lists the clips, and nothing plays them here."""
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with wave.open(path, "wb") as clip:
        clip.setnchannels(1)
        clip.setsampwidth(2)
        clip.setframerate(16000)
        clip.writeframes(b"\0\0" * int(16000 * seconds))


# --- The others, short and written out here.

def lines_from(script):
    """(seconds, name, text) from (mm, ss, name, text)."""
    return [(m * 60 + s, name, text) for m, s, name, text in script]


# Each week's: what was said, the summary, and the to-dos (task, owner, days to do it in, the time it was agreed).
WEEKS = {
    "earlier": (
        [(0, 4, "John Doe", "Morning all. Joe, how's the release candidate looking?"),
         (0, 15, "Joe Bloggs", "Two crashes left on older iPhones. I want them fixed before we call it a candidate."),
         (0, 40, "John Doe", "Fair. Jane, where are we with the press list?"),
         (0, 46, "Jane Smith", "About half done. I'll have it finished by Thursday."),
         (1, 30, "Jane Roe", "Two icon options are in the beta this week, to see which people keep."),
         (2, 2, "John Doe", "Good. That's it from me. Thanks all.")],
        """
## Engineering

- The release candidate waits on two crashes on older iPhones, which Joe Bloggs is fixing first. [00:15]

## Press and design

- The press list is about half done; Jane Smith finishes it by Thursday. [00:46]
- Two icon options are in the beta this week. [01:30]
""",
        [("Finish the press list", "Jane Smith", 3, 46)]),
    "latest": (
        [(0, 3, "John Doe", "Morning. Quick one today, I've got a clash at ten. Joe, engineering first?"),
         (0, 12, "Joe Bloggs", "The sync fix is in review. I'd like a second pair of eyes on the merge step before it goes in."),
         (0, 31, "John Doe", "Richard, could you look at it with him this afternoon?"),
         (0, 37, "Richard Roe", "Yes, after lunch. I'll also check the support macros still match the new wording."),
         (1, 2, "Jane Smith", "Press list is done. Twelve outlets, three of them want an embargoed build."),
         (1, 20, "John Doe", "Fine by me. Send the embargo note with the build, not before."),
         (2, 5, "Jane Roe", "The new icon is in the beta. People seem to like the darker one."),
         (2, 26, "John Doe", "Good. Let's keep it. Anything else? No? Thanks all.")],
        """
## Engineering

- The sync fix is in review; Richard Roe will go through the merge step with Joe Bloggs. [00:31]

## Press and design

- The press list has twelve outlets; three want an embargoed build, sent with the embargo note. [01:02]
- The darker icon in the beta is kept. [02:26]
""",
        [("Review the sync fix's merge step with Joe", "Richard Roe", 1, 31),
         ("Send the embargoed build with the embargo note", "Jane Smith", 4, 80)]),
}


def team_weekly(meetings, days_ago, week, ticked):
    """`ticked`: its first to-do is done."""
    start = at(workday(days_ago), 9, 30)
    script, summary, items = WEEKS[week]
    todos = [todo(task, owner, later(start.date(), days), stamp, ticked and n == 0) for n, (task, owner, days, stamp) in enumerate(items)]
    return meeting(meetings, "Work/Team weekly", "Team weekly", start, 3,
                   ["John Doe", "Joe Bloggs", "Richard Roe", "Jane Smith", "Jane Roe"], lines_from(script), summary=summary, todos=todos)


def acme_kickoff(meetings):
    """Carried on after a break: a second part recorded into the same meeting (CarryOn.swift)."""
    start = at(workday(6), 14, 0)
    resumed = at(start.date(), 15, 10)
    first = 40 * 60  # The first part's length, where the second part's times start.
    script = [
        (0, 4, "John Doe", "Thanks for coming over, Jane. Shall we start with what Acme wants from the pilot?"),
        (0, 15, "Jane Doe", "Three teams, about forty people, using it for their weekly calls for six weeks."),
        (3, 40, "John Doe", "And what would make it a success for you?"),
        (3, 48, "Jane Doe", "Fewer follow-up emails. If the to-dos land in the right hands, that's most of it."),
        (12, 30, "Richard Roe", "On support, you'd have one named contact, and we'd check in every Friday."),
        (24, 10, "Jane Doe", "Timeline-wise, we'd like to start on the first Monday of next month."),
        (24, 32, "John Doe", "That works. We'll send the agreement this week."),
        (38, 50, "John Doe", "Let's stop there for the break and pick up data handling after."),
    ]
    second = [
        (40, 3, "John Doe", "Right, data handling. Everything stays on each person's Mac, nothing goes to us."),
        (40, 21, "Jane Doe", "Good. Our security team will want that in writing."),
        (41, 2, "Richard Roe", "I'll add a page on it to the agreement."),
        (48, 40, "Jane Doe", "Then I think we're set. Thanks both."),
    ]
    lines = lines_from(script) + [(0, None, "*Carried on at %s.*" % resumed.strftime("%H:%M"))] + lines_from(second)
    summary = """
## The pilot

- Acme wants three teams, about forty people, using it for their weekly calls for six weeks. [00:15]
- Success for Acme is fewer follow-up emails, with to-dos reaching the right people. [03:48]

## Support and timeline

- Acme gets one named support contact, with a check-in every Friday. [12:30]
- The pilot starts on the first Monday of next month; the agreement goes out this week. [24:32]

## Carried on at %s

### Data handling

- Everything stays on each person's Mac; Acme's security team wants that in writing, so it goes in the agreement. [40:21]
""" % resumed.strftime("%H:%M")
    todos = [todo("Send Acme the pilot agreement", "John Doe", later(start.date(), 4), 24 * 60 + 32, True),
             todo("Add a page on data handling to the agreement", "Richard Roe", later(start.date(), 4), 41 * 60 + 2)]
    meta = {"length": first + 9 * 60,
            "carriedOn": [{"recording": recording_id(resumed), "startedAt": iso(resumed), "at": first}]}
    meta["endedAt"] = iso(resumed + datetime.timedelta(minutes=9))
    rel = meeting(meetings, "Clients/Acme", "Acme kickoff", start, 40, ["John Doe", "Jane Doe", "Richard Roe"], lines,
                  summary=summary, todos=todos, notes=[(3 * 60 + 50, "Success = fewer follow-up emails")], extra=meta)
    return rel


def one_to_one(meetings):
    start = at(workday(2), 16, 0)
    script = [
        (0, 2, "John Doe", "How's the week been?"),
        (0, 6, "Jane Smith", "Busy, but good. The press side is coming together. I'd like to talk about what's next after launch."),
        (4, 15, "Jane Smith", "I'd like to take on the partner programme in January."),
        (4, 40, "John Doe", "I think that's a great fit. Write me a one-pager and we'll take it to the leads."),
        (11, 5, "John Doe", "And take the Friday after launch off. You've earned it."),
    ]
    summary = """
## After launch

- Jane Smith would like to take on the partner programme in January; John Doe agreed and asked for a one-pager. [04:40]
- Jane Smith takes the Friday after launch off. [11:05]
"""
    todos = [todo("Write a one-pager on the partner programme", "Jane Smith", later(start.date(), 9), 4 * 60 + 40)]
    return meeting(meetings, "", "John & Jane 1-1", start, 15, ["John Doe", "Jane Smith"], lines_from(script),
                   summary=summary, todos=todos)


def config(data, meetings):
    """Settings that keep a copy to itself, written and then read back: a copy started without them
    would write its own, with your real name and your real Meetings folder."""
    settings = {
        "myName": MY_NAME,
        "outputDir": meetings,
        # A model server of your own, where nothing listens: nothing is downloaded, and anything that
        # asks the model fails at once.
        "llm": {"model": "own", "own": {"baseUrl": "http://127.0.0.1:9/v1", "model": "none"}},
        "updateCheck": False,
        "callReminders": False,
        "callStart": "off",
        "callNotice": False,
        "runInBackground": False,
        "menuBarNextCall": False,
        "autoStop": False,
        "liveTranscript": False,
        "liveVoices": False,
        "todosToReminders": False,
        "afterSave": "off",
        "mcpEnabled": False,
        "mcpWritesEnabled": False,
        "gravatarPhotos": False,
        "gravatarOnByDefault": True,
    }
    path = os.path.join(data, "config.json")
    write_json(path, settings)
    with open(path, encoding="utf-8") as f:
        if json.load(f) != settings:
            sys.exit("error: %s doesn't say what was written to it." % path)


def main():
    if len(sys.argv) != 2:
        sys.exit(__doc__.split("\n\n")[1])
    root = os.path.abspath(sys.argv[1])
    data, meetings = os.path.join(root, "data"), os.path.join(root, "Meetings")
    for folder in (data, meetings):
        if os.path.exists(folder):
            sys.exit("error: %s is there already. This writes a new library, into a folder without one." % folder)
    os.makedirs(os.path.join(data, "recordings"))
    os.makedirs(meetings)
    config(data, meetings)
    long_meeting, waiting = long_call(meetings, os.path.join(data, "recordings"))
    team_weekly(meetings, 8, "earlier", True)
    team_weekly(meetings, 1, "latest", False)
    acme_kickoff(meetings)
    one_to_one(meetings)
    write_json(os.path.join(root, "sample.json"), {"meetings": meetings, "data": data, "longMeeting": long_meeting, "waiting": waiting})
    print("Wrote %s and %s" % (data, meetings))


if __name__ == "__main__":
    main()
