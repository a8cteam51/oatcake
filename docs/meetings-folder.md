# The Meetings folder

Oatcake keeps each meeting as a folder of Markdown files and one `meeting.json`, inside a folder
you choose. There's no database behind them: what's in the folder is what Oatcake shows, and a
script, an agent or another app can read it and change it. This page says what's there, the format
of each file, and what's safe to change. It's written to be handed to an agent as it is.

## Where it is

Settings › Storage › **Meetings folder** says where: `~/Documents/Meetings` to start with.
**Choose…** picks another and moves nothing: meetings in the old folder stay there.

Oatcake makes the folder the first time it runs, and when you choose one that isn't there yet.
It never makes it again by itself. If it isn't there later (moved or renamed in Finder, deleted,
or on a drive that isn't plugged in), the window says so, with **Choose folder…** and **Look
again**, until it's back or another is chosen; it notices by itself when it comes back. Meanwhile
calls are still recorded, and wait under **Who's who** rather than being saved; a call set to save
by itself says why it couldn't. Nothing is imported into it, no folder is made in it, and the
recordings' working folders aren't cleared away. Audio kept for a meeting that can't be found goes
to the Trash only from a Meetings folder that holds meetings and was there when the call was saved:
an empty one, or one made since in its place, says nothing of where that meeting went.

Symbolic links are followed only inside the Meetings folder (see [Security](security.md)):

- A folder in it that's a link to somewhere outside isn't listed, read or written through, even if
  it holds a meeting. A link to a meeting elsewhere inside the folder works as that meeting.
- A meeting's own file that's a link out of the folder counts as not there, and saving replaces
  the link rather than writing through it.
- The [MCP server](settings.md#other-apps-local-mcp-server) follows no links at all.

## Layout

```
Meetings/
├── todo.md                                 the To-dos page's own list
├── People/                                 people's notes, not meetings
│   └── Jane Smith.md
├── 2026-11-04 0930 Call with Acme/         a meeting
├── Team/                                   a folder, for organising
│   ├── 2026-11-05 1400 Weekly sync/        a meeting
│   └── 2026-11-05 1400 Weekly sync (2)/    another one, in the same minute
└── Granola/
    └── Weekly sync/
        └── 2026-01-05 1200 Weekly sync/
```

- **A folder holding `meeting.json` is a meeting.** Any other folder is for organising, at any
  depth. Nothing inside a meeting's folder is looked through for meetings, so meetings don't nest.
- **A meeting's folder is named** for the date and time it started, in the Mac's time zone, and
  its title: `2026-11-05 1400 Weekly sync`. `/` and `:` in the title become `-`, a run of spaces
  becomes one, and a meeting with no title is `Call`. (Earlier versions made `\` a `-` too, and
  kept runs of spaces.) When another meeting has that name already, this one gets ` (2)`, then
  ` (3)`. A title too long for a folder's name is cut short in the name, between two characters,
  and kept whole in `meeting.json`. A name can have up to 255 bytes, counting the
  date and ` (2)`, and up to 255 UTF-16 units once its accents are taken apart, which is what the
  Mac's disk counts. Folders named after a calendar event or an imported series are named the same
  way, without the date and without any dots the title starts with, which would hide the folder.
- **Rename…** changes `title` in `meeting.json` and the folder's name, which keeps its date. A
  folder whose name doesn't start with a date keeps it, and so does one whose new name is taken.
- **Imports** from Granola and Quill go in `Granola/` and `Quill/`. Meetings in one export that
  share a title, like a weekly meeting, go in a subfolder named after it.
- **Moving** a meeting, in Oatcake or in Finder, is an ordinary move. Oatcake finds its meetings
  wherever they've gone, by `recording` in `meeting.json`. A meeting or folder renamed or moved
  within the Meetings folder takes along what Oatcake is doing with it: a summary or draft being
  written goes into the meeting where it is now, and a call waiting to be saved into a folder goes
  where the folder is now. Moved out of the Meetings folder, the summary or draft isn't written, and
  the call is saved in a folder made again under the old name.
- **Move to Trash** sends a meeting or folder to the macOS Trash.

Oatcake passes over:

- names starting with `.`, which is where its half-written files and imports are made;
- files outside a meeting's folder, but for the Meetings folder's own `todo.md`: the list you add
  to on the To-dos page;
- the `People` folder at the top, which holds [people's notes](#peoples-notes), when it holds no
  meetings;
- links that lead out of the Meetings folder.

## A meeting's files

An hour's call, saved with notes and with **Keep call audio after saving** on:

```
2026-11-05 1400 Weekly sync/
├── transcript.md    at the save
├── notes.md         at the save
├── meeting.json     at the save, last
├── audio.m4a        after the save, in the background
├── summary.md       after the save, once the model has written it
├── todo.md          with the summary
└── chapters.md      with the summary
```

| File | What it holds | Written | Not there when |
| --- | --- | --- | --- |
| `meeting.json` | Its title, times, people, tags and category ([below](#meetingjson)) | At the save; by the importers | Never: without it, the folder isn't a meeting |
| `transcript.md` | Who said what, and when | At the save; by the importers; again by [Regenerate Transcript…](how-it-works.md#regenerate-the-transcript) | Never. A Granola import's has no times or names, and can be empty |
| `notes.md` | Your notes | At the save, when you took any; added to over MCP | You took none; a Quill import, or a Granola one with none |
| `summary.md` | The model's summary, then a copy of your notes | After the save, in the background; by the importers | Not written yet, or it couldn't be; saved with **Save the transcript only**; a Quill import with no notes from Quill |
| `todo.md` | To-dos | With the summary, below any there; added to in the window and over MCP | Nothing was agreed; **Collect to-dos** is off; saved with the transcript only; Granola and Quill imports |
| `chapters.md` | The call's topics, and when each starts | With the summary | **Chapters** is off in Settings › Summaries; a call under ten minutes, or a transcript without times; the model's reply for them couldn't be read; Granola and Quill imports |
| `draft.md` | A draft for sharing | By **Draft for Sharing…** | Until one is asked for |
| `audio.m4a` | The call's audio, both sides mixed | After the save, with **Keep call audio after saving** on; by the Quill importer | Keep call audio is off; Granola imports; a Quill backup without the recording |
| `summary (your version).md`, and the same for the other `.md` files | What you typed, kept beside a file that changed while you typed it | When typing couldn't be saved over its file | Nearly always |

Each Markdown file is UTF-8 text.

Saving a transcript made with [Regenerate Transcript…](how-it-works.md#regenerate-the-transcript)
empties `summary.md`, `chapters.md`, `draft.md` and, with **Collect to-dos** on, `todo.md`. They're
written again from the new transcript: the draft only when there was one.

## `meeting.json`

The `meeting.json` of the meeting above, which was recorded from a recurring calendar event, has
a summary template and has been tagged:

```json
{
  "calendarIDs" : [
    "6F9619FF-8B86-D011-B42D-00C04FC964FF"
  ],
  "endedAt" : "2026-11-05T15:05:00.000Z",
  "participants" : [
    "John Doe",
    "Jane Smith",
    "Voice 2"
  ],
  "recording" : "2026-11-05T14-00-02-682Z",
  "series" : "weekly-sync-series@example.com",
  "startedAt" : "2026-11-05T14:00:02.682Z",
  "tags" : [
    "launch",
    "Q4 planning"
  ],
  "template" : "Stand-up",
  "title" : "Weekly sync"
}
```

- It's one JSON object in UTF-8, its keys in alphabetical order and indented by two spaces, with a
  newline at the end. Read it as JSON: don't rely on how it's laid out.
- A key with nothing to say is left out rather than written as `null`. To a reader, every key is
  optional: meetings saved by earlier versions, and imports, have fewer.
- A time is ISO 8601 in UTC, with milliseconds: `2026-11-05T14:00:02.682Z`. Times without
  milliseconds are read too.

| Key | Type | What it is | Set by | Yours to change? |
| --- | --- | --- | --- | --- |
| `title` | string | The meeting's title. A change made here doesn't rename its folder. Without one, or with a blank one, the meeting goes by its folder's name without the date: `Weekly sync`. | The save (the title in Who's who); **Rename…**; the importers | Yes |
| `startedAt` | string (time) | When the call started; for a meeting carried on, when its first part did. | The save; the importers | No |
| `endedAt` | string (time) | When it ended; for a meeting carried on, when its last part did. | The save; **Carry On Recording**; the Quill importer | No |
| `participants` | array of strings | Who was in it, by the names its transcript uses: on a call, you first, then the others in the order they first spoke, with a voice nobody named as `Voice 2` and so on, and never `Several people` or `Call audio`. The People page and Ask go by it. | The save; **Check who's who…**; **Rename People…**; **Carry On Recording**; **Regenerate Transcript…**; the Quill importer | Yes |
| `recording` | string | The recording it was saved from, named for the time it started: `2026-11-05T14-00-02-682Z`. | The save | No |
| `length` | number | Seconds recorded, for a call that was paused or carried on: its end less its start would count the time between. | The save, of a call that was paused; **Carry On Recording** | No |
| `pauses` | array of numbers | Where the recording was paused, in seconds into the meeting, in order: the transcript starts a new paragraph there, when it's regenerated too. Each track's own, so one pause can be here twice, a moment apart. Not there when it was never paused, or for a meeting saved before Oatcake kept them. | The save, of a call that was paused; **Carry On Recording**, of a part that was | No |
| `template` | string | The summary template its summaries are written with, by name. When it isn't there, they're written with the summary instructions in Settings › Summaries. | The save (the call's template); **Regenerate Summary** with a template | No |
| `calendarIDs` | array of strings (UUIDs) | Which of the calendars in Settings › Calendars the call's event came from, for its label in the meeting list. Oatcake's own identifiers for them, never a calendar's address or name. | The save, of a call from a calendar event | No |
| `series` | string | The recurring calendar event's own identifier, which every occurrence shares: how the series' later calls find this meeting, for their folder and summary template. | The save, of a call from a recurring event | No |
| `tags` | array of strings | What the meeting is tagged, in the order the tags were added: words to find it by across folders, with `tag:` in search. Each is kept with no `#` in front, no space at either end, one space between words and no double quotes, and once, whatever its capitals and accents: the first spelling stays. | **Tags** under the meeting's title | Yes |
| `suggestedTags` | array of strings | Tags the model suggested with a summary, kept as `tags` are, until each is added to `tags` or dismissed, or the next summary asked for them suggests others in their place: none the meeting has. A meeting's tags don't change until you choose one. | Writing or regenerating the summary; **Tags** under the meeting's title | Yes |
| `category` | string | The one category the meeting is in: calls about the same subject, whose briefs and Ask draw on each other, found with `category:` in search. Kept as a tag is (no `#` in front, no space at either end, one space between words, no double quotes), and the same category whatever its capitals and accents. Only ever set by you, never by the model. Not there for a meeting with none. | The save (the call's: the one its series' latest meeting has, or the one chosen on Record a call); **Category** under the meeting's title; a folder's **Apply Category to All Meetings** | Yes |
| `imported` | boolean | `true`: saved from an audio or video file, so there's no call to carry on. Files imported before Carry On Recording came along don't say. | The save, of a file | No |
| `carriedOn` | array of objects | The parts recorded after the first, in order ([below](#parts-carried-on)). | **Carry On Recording** | No |
| `carriedOn[].recording` | string | That part's recording. | **Carry On Recording** | No |
| `carriedOn[].startedAt` | string (time) | When that part's recording started: the time its line in the transcript and its heading in the summary give. | **Carry On Recording** | No |
| `carriedOn[].at` | number | Seconds into the meeting that part starts at. | **Carry On Recording** | No |
| `source` | string | `"granola"` or `"quill"`: imported from there. | The importers | No |
| `granolaNote` | string | The Granola note it was imported from: a link ending in the note's id. | The Granola importer | No |
| `quillMeeting` | string | The id of the Quill meeting it was imported from. | The Quill importer | No |

Another tool may change `title`, `participants`, `tags`, `suggestedTags` and `category`. A tag or
category written another way (`#launch`, or twice in other capitals) is read as Oatcake would keep
it. The other keys are Oatcake's, and
other parts of Oatcake depend on them:

- `recording`, and each part's in `carriedOn`, is how Oatcake finds a meeting wherever it has been
  moved or renamed: to put a call's kept audio in it, to name its voices later (**Check who's
  who…**), to send its to-dos to Reminders, to run the script or Shortcut set for saved meetings,
  and to carry it on. Change it and those stop, and audio kept for a meeting that can't be found
  goes to the Trash.
- `granolaNote` and `quillMeeting` are how importing again knows a meeting is here already.
  Without them it's imported a second time. A meeting from Quill, which has no `recording`, also
  keeps its voices' fingerprints by `quillMeeting` once its transcript is regenerated, and
  **Rename People…** finds them by it.
- `startedAt`, `endedAt`, `length` and `carriedOn` place a meeting's parts on its clock: a part
  carried on later starts where they say the meeting ended. `pauses` are on the same clock.

Keys Oatcake doesn't know are kept when a meeting is renamed, given a template, has its people
renamed, is tagged, has a tag taken off or suggested, is given a category or taken out of one, is
carried on, or has its transcript regenerated. They're lost when **Check who's who…** › **Update
meeting** names the voices of a meeting that was saved without checking and hasn't been carried
on: that writes its `meeting.json` again, whole, from what Oatcake knows, its pauses, tags,
suggested tags and category included. Keep your own data in a file of your own (see
[What may change](#what-may-change)).

### Parts carried on

A meeting recorded in parts with [Carry On Recording](how-it-works.md#carry-on-recording) has
`carriedOn`, an entry for each part after the first, in the order they were recorded. `recording`
and `startedAt` stay the first part's, `endedAt` becomes the last part's, and `length` is how far
the last part ends on the meeting's clock. The meeting above, carried on five minutes after it
ended:

```json
{
  "calendarIDs" : [
    "6F9619FF-8B86-D011-B42D-00C04FC964FF"
  ],
  "carriedOn" : [
    {
      "at" : 3898,
      "recording" : "2026-11-05T15-10-00-115Z",
      "startedAt" : "2026-11-05T15:10:00.115Z"
    }
  ],
  "endedAt" : "2026-11-05T15:20:00.000Z",
  "length" : 4497.885,
  "participants" : [
    "John Doe",
    "Jane Smith",
    "Voice 2"
  ],
  "recording" : "2026-11-05T14-00-02-682Z",
  "series" : "weekly-sync-series@example.com",
  "startedAt" : "2026-11-05T14:00:02.682Z",
  "tags" : [
    "launch",
    "Q4 planning"
  ],
  "template" : "Stand-up",
  "title" : "Weekly sync"
}
```

A part starts where the meeting before it ended, rounded up to a whole second: here 3,898 seconds
in (`1:04:58`). With the call's audio kept, it's also an eighth to a fifth of a second or more
after the end of `audio.m4a`, or of where it will end once the audio of the parts before it that's
still to go on the end is there, so sometimes the whole second after: the part's audio is joined
onto what's there without that being made again. Its lines in the transcript, its notes,
its chapters and its audio in `audio.m4a` all count from the meeting's start, so the first thing
said in it is at `[1:04:58]` or later.

### A value of the wrong type

One key of the wrong type (a number where a string goes, say), or a file that isn't JSON, and
Oatcake reads none of `meeting.json`. The meeting is listed under its folder's name and date, with
no people, and what the keys give it is gone: it can't be carried on, its to-dos don't go to
Reminders, and a script or Shortcut set for saved meetings doesn't run for it. JSON that doesn't
parse also stops **Rename…**. `null` is the same as leaving a key out, and a key Oatcake doesn't
know can have any value.

Nothing is written over what can't be read. Saving into the meeting (naming its voices later, a
part carried on, or a transcript regenerated) stops and says which key it is, and the recording
waits until it's put right.
Which recordings the meeting was saved from is still read from `recording` and `carriedOn` when
another key is the wrong type, so a part's audio still goes on the end of the meeting's; when one
of those two can't be read, the recording's audio stays where it is, and Oatcake says so.

## Line formats

Oatcake writes the forms below, and reads every form it has written before. A line in none of
them is left as it is, and passed over by whatever looks for that kind of line.

### Transcript

```markdown
**[00:04] John Doe:** Morning all. Shall we start with the launch date?

**[00:09] Jane Smith:** Acme want it moved to March.

**[12:34] Voice 2:** I can check that with their team.

**[1:04:50] Several people:** Agreed.

*Carried on at 15:10.*

**[1:05:02] Jane Smith:** Where were we? Pricing.
```

- A paragraph for each turn, with a blank line between: `**[12:34] Name:** what was said`. A long
  turn is broken at a pause about every half minute, each piece with its own time.
- The time is how far into the call: `mm:ss`, then `h:mm:ss` from an hour in.
- The name is a person's; `Voice 1`, `Voice 2` and so on for a voice nobody has named, each
  standing for one voice in this meeting; `Several people` for a voice marked as mixed; and you,
  under your name in Settings, or `Me` with none set.
- `*Carried on at 15:10.*` starts a part [carried on](#parts-carried-on): a paragraph of its own,
  in italics, with no time in square brackets, so nothing takes it for a line someone said. Its
  time is written as the Mac's region writes one (`3:10 PM` on a 12-hour clock), with the day after
  it (`on Wednesday, 11 November 2026`) when that isn't the day the meeting started.
- Granola's transcripts have no times or names: each paragraph is plain text. Quill's are written
  in this form. Two older forms are read as well: `[12:34] **Name:** text` and `[12:34] Name: text`.
- A line in none of these forms (one you add by hand, say) shows on the Transcript tab as plain
  text, where it is, with no name or time.

### To-dos

```markdown
- [ ] Send Acme the revised deck — Jane Smith — due Fri, 6 Nov — [12:34]
- [x] Book the room for the review — John Doe — [00:09]
- [ ] Check the March date with Acme — Voice 2 — due Friday
- [ ] Compare A — B pricing — Jane Smith
- [ ] Write up the launch plan
```

- A to-do to a line: `- [ ] ` when it's open, `- [x] ` (or `[X]`) when it's done, then the task.
- After the task, each after an em dash with a space either side, as many of these as are known:
  its owner, `due` and when, and the time in the transcript it was agreed at, in square brackets.
- The owner is the last piece that isn't the due date or the time, so a task can have a spaced
  dash of its own: `Compare A — B pricing` is Jane Smith's.
- The due date is what was said: a date (`Fri, 6 Nov`, or `Fri, Nov 6`) or a day (`Friday`, `tomorrow`, `end of the
  week`), counted from the day of the meeting. A date with no year is in the meeting's year, or the
  next year when that would put it more than 60 days before the meeting.
- A date in numbers is read year first (`2026-11-06`) or month first (`11/6/2026`, `11/6`).
  It's read day first only when its first number is past 12 (`18/11/2026`).
- A due date that isn't a day (`ASAP`, `Nov 31`), or whose year is a century or more from the
  meeting's, is kept as the words it is: the to-do has no day to be grouped by or reminded on.
- A to-do is found by its task, owner, due date and time, to tick it, wherever its line has moved
  to. If two say the same and neither is on its line any more, neither is ticked. An app
  [adding over MCP](settings.md#other-apps-local-mcp-server) finds one by its task and owner. Lines that aren't
  to-dos, such as headings, are left as they are.
- The Meetings folder's own `todo.md` is written the same way. It has no meeting, so its due dates
  count from today.

### Notes

```markdown
- Ask about the March date
- [00:12] Acme want March
- [12:40] Voice 2 to check with their team
- [added] Jane Smith booked the room
```

- A note to a line, as a list item: `- [12:34] ` for one typed during the call, at that time;
  `- ` on its own for prep, written before the call; `- [added] ` for one an app added after the
  call, over MCP.
- A line that isn't a list item isn't a note, and nor is one whose text starts like a transcript
  line (`**Name:**`). **My notes** shows such a line as it's written, where it is among the notes:
  a heading (`## Action items`, as a Granola import can have) as a heading, without its `#`s, and a
  line that's only a rule (`---`) not at all. The summary's model is given what My notes shows, a
  paragraph or a heading's words as a note with no time, as a prep note has none, but not a line
  that starts like a transcript line.
- `notes.md` is yours. Oatcake writes it at the save, and after that only adds lines to its end:
  for a part carried on (timed on the meeting's clock), and for an app over MCP.

### Chapters

```markdown
- [00:04] Launch date
- [12:34] Acme's review team
- [1:04:50] Next steps
```

- A chapter to a line, in the order of their times: `- [12:34] Title`. Oatcake writes only times
  that a line of the transcript starts at, and clicking one goes to that line.
- Written with the summary for a call of ten minutes or more: twelve at most, each title up to 80
  characters. A part carried on adds its own, and **Regenerate Summary** replaces them all when the
  model gives it any.
- With **Chapters** off in [Settings › Summaries](settings.md#summaries), none are written and
  Oatcake doesn't show them, but `chapters.md` is left as it is.
- A line in any other form is passed over, so the file can be edited by hand.

### Summary

```markdown
## Launch date

- Acme want the launch moved to March. [00:09]
- Voice 2 will check the date with Acme's team. [12:34]

## Carried on at 15:10

### Pricing

- Jane Smith picked up pricing where the call left off. [1:05:02]

## Your notes

- Ask about the March date
- [00:12] Acme want March
- [12:40] Voice 2 to check with their team
- [added] Jane Smith booked the room
```

- Markdown that the model writes, following your summary instructions or the meeting's template,
  so its shape is whatever they ask for. Oatcake's own ask for a `## ` heading for each topic and
  bullet points under it.
- Each point ends with the time of the transcript line it rests on, as `[12:34]`. A time is kept
  only when a line of the transcript starts at it.
- A part carried on gets a section of its own: `## Carried on at 15:10`, its headings one level
  down.
- `## Your notes` and a copy of `notes.md`, word for word, end the file. Oatcake writes that
  section, not the model, and writes it again with each new summary. Everything from that heading
  (at any level, in any case) to the end of the file counts as your notes. A meeting with no notes
  has no such section.
- A link with no scheme to a meeting's path in the Meetings folder, such as
  `[Weekly sync](Team/2026-11-05%201400%20Weekly%20sync)`, opens that meeting.

## People's notes

`People/` at the top of the Meetings folder holds a Markdown file for each person with a page in
Oatcake, for notes on them: `People/Jane Smith.md`. You read and edit them on the person's page, or
in any other editor.

```markdown
## Notes

Prefers mornings. Has a dog called Rex.
Ask about the offsite venue.
```

- **Who gets a file.** Everyone with a page: each person in a saved meeting and each voice Oatcake
  recognises. A label such as `Voice 2` has no page, so it has no file. Oatcake makes the files at
  launch and when someone new turns up after the Meetings folder is read or a call is saved, each
  holding only `## Notes`. A file deleted in Finder is made again, empty, the next time.
- **Its name** is the person's without a note in brackets after it, made safe as a meeting's folder
  name is: `/` and `:` become `-`, and no dots start it. It's matched to a person whatever its
  capitals and accents, so `jane smith.md` is Jane Smith's.
- **The file is yours.** After making it, Oatcake writes only what you type on the person's page,
  and only over the file as it was when it was read: if it changed meanwhile, what you typed goes
  beside it as `Jane Smith (your version).md`. Typing that couldn't be saved stays with the
  Meetings folder it was typed in: choose another and it's neither written nor shown there, but
  kept for when that one's chosen again, and quitting asks first. Oatcake never writes over a file
  that's there under any spelling, and makes none while a file that can't be read, iCloud's
  placeholder for one, or a folder stands in its place, or while the People folder can't be
  written. Saving takes the lock ([below](#changing-it)).
- **Two files for one person**, such as a sync's `Jane Smith (conflicted copy).md`, both show on
  their page, newest first, with a line saying there's a copy to tidy up. Nothing is merged or
  deleted. iCloud's `Jane Smith 2.md` is a person of its own.
- **Renaming a voice** on the People page renames its file, `John.md` to `John Smith.md`, in place
  of a file for the new name with nothing written in it (only headings and blank lines), which is
  removed. If the new name has notes already, in any of its files, or one can't be read, both stay,
  and the page says so. Nothing written under the old name: nothing moves. The old name keeps a
  page while saved meetings use it, so it gets a new, empty file.
- **Not people:** names starting with `.`, `(your version)` files, and anything that isn't `.md`.
- **It isn't a folder of meetings.** The sidebar, folder pages, the MCP server and the folder a call
  is recorded into leave it out, whatever its capitals. Oatcake won't make, rename or move a folder
  to that name at the top of the Meetings folder.
- **A `People` folder that holds meetings** (a folder with `meeting.json` in it at any depth, or
  one itself) isn't taken over: it stays a folder of meetings, notes are off, and the People page
  says to rename it.
- **Ask and call briefs** give notes to the language model chosen in Settings: Ask those of the
  people in the meetings it reads and of anyone the question names, and a brief those of the people
  invited and the people in the meetings it's written from. Not your own, unless a question names
  you. A file with only headings and blank lines gives nothing.

## Reading it

- **When a meeting is complete.** A folder becomes a meeting when its `meeting.json` is written,
  after `transcript.md` and `notes.md`. Kept audio, the summary, the to-dos and the chapters follow
  in the background. A call saved with **Save the transcript only** gets no summary, to-dos or
  chapters, and a summary that can't be written waits for **Write summary**. So a meeting with no
  `summary.md` may be finished, or not yet.
- **The script or Shortcut.** Settings › Storage ›
  [When a meeting is saved](settings.md#when-a-meeting-is-saved) runs one of yours, with the
  meeting's folder, once the meeting is ready: its summary and to-dos first written (or just saved,
  for one saved with the transcript only) and its kept audio in place. That's the time to read a
  meeting. It runs once for each meeting saved while it's set, and again for each part carried on
  later; not for meetings imported from Granola or Quill, nor when a transcript is regenerated.
- **MCP.** The [local MCP server](settings.md#other-apps-local-mcp-server) gives an app each
  meeting's path, title, `startedAt`, `tags` and `category`, and its `summary.md` without the Your notes section,
  `transcript.md`, `notes.md` and, with **Collect to-dos** on, `todo.md`. It doesn't give the
  chapters, the draft, the audio, `(your version)` files, people's notes or the rest of `meeting.json`.
- **Reading the files yourself.** Find meetings by `meeting.json`, skip names starting with `.`,
  read `meeting.json` as JSON with every key optional and unknown keys ignored, and read lines by
  the forms above. `People/` at the top holds people's notes, not meetings, unless it has a
  `meeting.json` in it.

## Changing it

- **Oatcake sees changes.** It watches the Meetings folder: the meeting list, the To-dos page and
  an open meeting show a change a moment after it's made, as they do one made in Finder.
- **Nobody's typing is lost.** Typing in the window that isn't saved yet stays on screen when its
  file changes. When it's saved, it goes beside the file rather than over it, as
  `summary (your version).md` (then `summary (your version 2).md`), and Oatcake says so.
- **Oatcake writes into a file as it is then.** A summary that arrives goes below what's in
  `summary.md`, and to-dos below those in `todo.md`. **Regenerate**, **Change Summary…** and
  **Draft for Sharing…** write nothing when their file changed while the model was writing.
- **A file that can't be read isn't written over.** One that's there but can't be read (its
  permissions, a disk error, an iCloud file that can't be downloaded) shows as blank, and nothing
  is written into it or made from it: adding a to-do or a note, an edit, a summary or a part of the
  meeting carried on fails, saying which file couldn't be read, and typing that couldn't be saved
  stays on screen. It shows again as soon as it can be read.
- **Take the lock.** Oatcake and its MCP server hold an exclusive `flock` on the Meetings folder
  itself (not a file in it) from reading a Markdown file to writing it back, and from reading a
  meeting's `meeting.json` to writing it back. To change a file the same way, open the Meetings
  folder (`O_RDONLY | O_DIRECTORY`), `flock` it with `LOCK_EX`, read, write, and close it. Be
  quick: after two seconds Oatcake goes ahead without the lock. Saving a call, or a transcript
  regenerated, writes `transcript.md`, and a new meeting's `notes.md`, without it.
- **Write a file whole.** Write it under a name starting with `.` in the same folder, which Oatcake
  passes over, then rename it over the old one: nobody reads half a file. Replace a link rather than
  writing through it.
- **Add a meeting** the same way: make its folder under a name starting with `.`, write its files
  there, `meeting.json` included, and rename the folder into place, as the importers do.
- **Add files of your own.** Oatcake never reads, changes or deletes a file in a meeting's folder
  that isn't one of its own, and it goes with the meeting when it's moved or put in the Trash.
- **Leave these as they are:**
  - every key in `meeting.json` but `title`, `participants`, `tags`, `suggestedTags` and `category`;
  - the transcript's times, and its `*Carried on at …*` lines: the summary's and chapters' times,
    the audio and the meeting's parts go by them;
  - the summary's `## Carried on at …` headings, which mark its parts, and its Your notes section,
    which Oatcake writes again;
  - anything whose name starts with `.`.

## What may change

There's no version number. Oatcake reads every format it has written, and a meeting keeps the
format it was saved in. From one version to the next:

- **Keys and files get added.** A new version may add a key to `meeting.json`, a file to a
  meeting's folder or a new form of line. Pass over what you don't know.
- **A key or a line format changes only with this page.** Any change to what a key means or how a
  line is written comes in the same pull request as the change to this page, so this page's
  history says what changed and when.
- **Files you add to a meeting's folder are left alone.** Keep your data there, not in
  `meeting.json`, which Oatcake may write again, whole.
