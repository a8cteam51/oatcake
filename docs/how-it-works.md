# How it works

```mermaid
flowchart TD
    subgraph record["1 · Record: Oatcake and its OatcakeRecorder helper app"]
        mic["Your microphone<br/>mic.pcm"]
        sys["Everything the Mac plays<br/>system.pcm"]
        notes["Your notes<br/>notes.json"]
    end

    subgraph process["2 · Process: speech models on this Mac's Neural Engine (FluidAudio)"]
        asr["Silero VAD finds speech,<br/>Parakeet (or Bark, SenseVoice<br/>or Nemotron) turns it into text"]
        voices["pyannote finds speaker turns,<br/>WeSpeaker fingerprints each voice<br/>→ speakers A, B, C…"]
        combine["Who said what<br/>call-audio text split by speaker turns;<br/>mic lines that echo the call dropped"]
        match["Voiceprint match against<br/>people you've confirmed before"]
        prints[("voiceprints.json")]
    end

    guess["Language model, on this Mac: suggests names for voices<br/>with no match, from the transcript"]
    review["3 · Review (you)<br/>listen to clips, confirm names,<br/>merge, mark mixed or leave out"]
    summary["Language model, on this Mac: writes the summary and to-dos<br/>from the transcript, focused by your notes"]
    folder["4 · Meeting folder<br/>summary.md · todo.md · transcript.md · notes.md · meeting.json"]

    mic --> asr
    sys --> asr
    sys --> voices
    mic -.->|"several people on it"| voices
    asr --> combine
    voices --> combine
    voices --> match
    prints --> match
    combine --> guess
    match --> guess
    guess --> review
    review -.->|"saves voices with 30 s+ of speech"| prints
    review --> summary
    notes --> summary
    summary --> folder
    notes --> folder

    classDef llm fill:#f6e7d8,stroke:#c26a2e,color:#000
    class guess,summary llm
```

No cloud AI. No training on your calls. Your recordings never leave your Mac. Everything above
runs on this Mac, and a call's audio, transcript, notes and summary aren't sent anywhere. What
does go out is the models' downloads, the update checks, your calendar's feed and, for each person
with an email address, a scrambled form of it, to Gravatar, for their photo and profile (see
[People](settings.md#people)). If you turn on [Add my to-dos to Reminders](settings.md#to-dos),
your own to-dos go to Reminders, which usually syncs them through your iCloud account. If you set
a script or a Shortcut to run [when a meeting is saved](settings.md#when-a-meeting-is-saved), it's
given the meeting's folder, and what it does with it is up to it.
[Security](security.md) lists it all. Silero,
Parakeet (or the
Bark, SenseVoice or Nemotron you choose instead), the smaller Parakeet that listens for your
jargon, pyannote and WeSpeaker are small speech models (Parakeet
is 0.6B parameters), run on the Neural Engine
through [FluidAudio](https://github.com/FluidInference/FluidAudio)'s Core ML builds: they turn
audio into text and voices into fingerprints, take no prompts, and can't write anything else. The
two orange steps are the only language model: one of Qwen's or Google's, which Oatcake downloads once and runs itself
with [llama.cpp](https://github.com/ggml-org/llama.cpp) (see [Language model](models.md#language-model)). It only ever sees
text (the transcript and your notes), never audio. You can point Oatcake at a model server of
your own, on your Mac or your network, instead.

## The window

With a folder, **All meetings**, a category or a tag chosen, or a meeting open, the window is laid
out as Mail's is, in three columns: the sidebar, the meetings in that folder (or with that category
or tag), and the meeting itself, or the folder's page until you open one. The other
screens (Home, To-dos, People, Record a call, a call being recorded, Who's who, a person's page) have the
rest of the window to themselves beside the sidebar, with their own name as the window's title.
One toolbar runs
across the top: over the meeting list, the folder's name, how many meetings it has, and the search
button; over the screen on the right, its own controls, what it is at the left and what can be
done at the right. What doesn't fit goes in the toolbar's » menu; over a meeting, Search goes first,
then Ask, and the tabs and **⋯** last (from macOS 26.1). The window can be as narrow as
720 points, about half a laptop's screen. **View › Hide Sidebar** (⌃⌘S), or the button beside the
window's buttons, hides the sidebar. With the meeting list showing in a window too narrow for the
sidebar as well, the sidebar makes way, as in Mail, and comes back when the window is wider; show
it to have it anyway. [Ask](#5-ask) opens as a column down the right of the window, the window's
full height, with its own part of the toolbar. Beside a meeting or a folder's page in a window too
narrow for the sidebar, the meeting list, the meeting and Ask (about 1,400 points with the columns
at their usual widths), the meeting list folds away while Ask is open, its search button moving to the
toolbar over the meeting or the folder's page, and comes back when it closes,
leaving the meeting where you were reading, with Find and a playing recording as they were (in
**Edit**, a long file's box starts again at the top: where you were inside it isn't kept); in
one too narrow even for the sidebar, Ask and the meeting (or Home, or a call's screen) beside it,
the sidebar makes way too.

The sidebar has a recording in progress, Home, To-dos, People, Upcoming, Who's who, folders, any
meetings at the top level, and then Categories and Tags. A one-off call with no folder of its own is saved at the top level;
drag it onto a folder to file it. **All meetings**, at the top of the Meetings section, lists every
meeting, whatever folder it's in, and choosing it opens the newest. A folder lists only its own
meetings, and says so when they're all in the folders inside it; an empty folder offers **Record
here** under the folder's name, beside the list. Drag the dividers to resize the sidebar and the meeting list; they keep those widths
when you switch screens. Settings (⌘, or the menu bar item) is its own window, in panes; changes
apply as you make them (see [Settings](settings.md)). Dates and times are written the way your
Mac's region writes them ("Thu 29 Oct" or "Thu, Oct 29"), on its 12- or 24-hour clock. A note
at the bottom of the window says what just happened; one that says something went wrong stays
until you click it.

Under the folders, **Categories** and then **Tags** list the same meetings another way: every
[category](#categories) and every [tag](#tags) your meetings have, A to Z, each with how many
meetings it has. Choose one and the meeting list shows its meetings, newest first, from every
folder, each with its folder as under **All meetings**. Over the list is its name, and under that
**Category** or **Tag** and how many meetings. They're the meetings `category:` and `tag:` find in
search: the whole name, whatever its capitals and accents, so a tag spelt two ways is one row, in
the spelling most of its meetings have. Like **All meetings**, a category or a tag has no page, so
choosing one opens its newest meeting; a link to a meeting followed from there, or a call you save,
shows the meeting in its own folder's list again. A recording or an imported file started from one
goes where it would from **All meetings**. Point at either heading and click the arrow at its end to
fold its rows away, and again to show them; each stays as you left it. A section is there only
while a meeting has a category, or a tag, and Tags is hidden while **Tags** is turned off in
[Settings › Summaries](settings.md#summaries). When the last meeting leaves the category or tag you
chose (or tags are turned off), the list goes back to **All meetings**, with the meeting you had
open still open. The rows are only for choosing: a meeting gets its category and tags under its
own title, not by dragging it onto one.

Each folder has a page, beside its meetings when you choose it in the sidebar. It counts the
meetings in the folders inside it too, as Ask's folder choice does, so a client's folder with
"Kick-off" and "Weekly" inside it is one client. A line at the top says how many meetings it has
(and how many of those are in the folders inside it, as the sidebar and the list count only the
folder's own), when the first was, and when the last was and how long ago. **People** has the
twelve people in the most of its meetings, not you, each with how many and a click away from their
page; a voice nobody named isn't one of them. **To-dos** has the open ones from its meetings, due
soonest first, each with its owner, to tick as on the To-dos page (⌘Z ticks it back). **Ask** at the
right of the toolbar asks about the folder. Pick a meeting in the list to open it, and ⌘[ goes back
to the page: choosing the folder again does nothing while it's still the one chosen. The page is
made from what the Meetings folder already says, so nothing is kept for it.

Each person has a page: their avatar and name, how many meetings they were in and how many of their
to-dos are open, then **Meetings**, newest first, each with its folder, its day and the first line
of its summary as on Home, and **To-dos**, the open ones before the done. Beside each heading is
how many: their meetings, and their open to-dos. Click a meeting to open it, and tick a to-do as on
the To-dos page (⌘Z ticks it back). Click someone's name or avatar under a meeting's title, a
to-do's owner on the To-dos page, or their row on the [People](#people) page to see their page; ⌘[
goes back to where you were. The page is made from what the Meetings folder already says (each
meeting's people in `meeting.json`, each to-do's owner). The one thing on it that's looked up is
what their public Gravatar profile says, under their avatar, when Oatcake has their email address
and **Show photos and profiles from Gravatar** is on in [Settings › People](settings.md#people):
the name on it, job title and company, location, bio and verified accounts, as one piece of text
to select and copy. An account's link has its address as its text, and opens as a summary's links
do.

Under the profile are your notes on them, from their file in the `People` folder at the top of the
Meetings folder (`People/Jane Smith.md`; [The Meetings folder](meetings-folder.md#peoples-notes)
has the details). **Read**, at the top right, shows the profile and the notes as one piece of text,
so one drag selects both. **Edit** shows the whole file as Markdown, saved 600 ms after you stop
typing and as you leave the page. It's written only over the file as it was when it was read: if it
changed meanwhile (in Finder, another editor, a sync), what you typed goes beside it as
`Jane Smith (your version).md`, and Oatcake says so. A change made elsewhere shows a moment later,
and typing that isn't saved yet stays on screen. A file that's there but can't be read (an iCloud
file not downloaded yet, say) is said to be unreadable, and isn't written over. When a sync has left
two files for one person, both show, newest first, with a line saying there's a copy to tidy up.
Oatcake makes a file holding only `## Notes` for everyone with a page, at launch and when someone
new turns up, and never writes over one that's there; delete one and it's made again, empty.

Names match whatever their capitals and accents ("Jane Doé" is Jane Doe, under the spelling
of the newest meeting they were in), and a note in brackets after one is set aside, as it is under
a meeting's title ("Jane Doe (Acme)" is Jane Doe). Otherwise "John" and "John Smith" are two people
until one is put right, with [Rename People](#rename-people) in a meeting. Your own page
also has the to-dos under your first name alone, as **Mine** has on the To-dos page. A label that
isn't one person ("Voice 2") has no page.

### People

**People**, in the sidebar under To-dos (and in the **Go** menu), lists everyone named in a saved
meeting, everyone whose voice Oatcake recognises and anyone with a file of notes in the `People`
folder, you among them. Each row has how many
meetings they were in, when the last one was, how many of their to-dos are open, and their email
address if Oatcake has one. A waveform at the end of a row marks a voice Oatcake recognises: point
at it for how many calls it knows that voice from. Whoever you met most recently comes first;
the **Most recent first** menu in the toolbar lists them **By name** instead. Someone Oatcake
recognises who is in no saved meeting is listed too, with "No saved meetings", and so is someone you
made a file of notes for in Finder before you met them.

A `People` folder at the top of the Meetings folder that already holds meetings isn't taken over:
it stays a folder of meetings, notes are off, and the page says to rename that folder.

Click a row for that person's page. The **⋯** menu at the end of a row (or a right-click) has
the rest:

- **Choose Colour…** picks their colour from the palette's twelve: it's theirs everywhere, in
  avatars and in names in transcripts. Oatcake otherwise gives each first name a colour the first
  time it sees it, so a colour you choose is kept for the full name, and two people called Jane
  can have different ones. **Use the colour Oatcake gave them** goes back to that. Renaming
  someone takes their chosen colour with them, and so does merging them into someone who hasn't
  one. Colours and photos go by names as people are told apart, whatever their capitals and
  accents, so "José Smith" and "Jose Smith" share theirs.
- **Rename…**, for a voice Oatcake recognises ("John" to "John Smith"), changes the name it
  suggests from now on. Their file of notes is renamed with it (`John.md` to `John Smith.md`), in
  place of an empty one for the new name. If the new name has notes already, both stay, and Oatcake
  says so. While saved meetings have the old name it keeps a page, and so a new, empty file.
- **Merge Into** (once Oatcake recognises two or more) makes two voices one person, under the name
  you pick from its menu: both sets of fingerprints are kept, up to the 10 newest, and it asks
  first. Renaming to a name that's already there does the same.
- **Forget Voice…** stops Oatcake recognising them, and removes their email address.
- **Add Email…** gives someone saved without an address one, so Gravatar can be asked for their
  photo and profile; **Change Email…** puts a wrong one right.
- **Remove Email** removes just the address (the next call whose invite lists them gives it back).

Renaming, merging and forgetting change what Oatcake recognises from now on. Meetings already
saved keep the names they were saved with, so someone renamed here is listed under the old name
too, for as long as a meeting has it: to change one meeting's, use
[Rename People](#rename-people). Someone who is only in saved meetings, with no voice kept, has
only **Show Meetings** and **Choose Colour…**.

**Find Duplicates…**, in the **⋯** menu in the toolbar, looks for one person listed under two
names: a name that's a single word ("John") and the one other person whose name starts with that
word ("John Smith"). Case, accents and a note in brackets don't count. A first name that starts several
people's names is left alone, as the names can't say which of them is meant. You're left out too,
under your name or your first name alone, so a "John" in some meeting isn't offered against you
when you're John Doe. When Oatcake has fingerprints of both voices, they decide: a pair whose
voices are as close as Oatcake needs to recognise someone is listed as the same voice too, and one
whose voices are further apart isn't listed. When it hasn't, the names alone decide. Close
spellings and email addresses aren't used, and nothing is looked for until you choose it. If it
finds nobody, it says so.

Each pair it lists has **Not the same person** and, when Oatcake keeps a voice for both,
**Merge…**, which does what **Merge Into** does: it asks first, then makes the two voices one under
the name you keep. Its question ("Merge John and John Smith?") offers **Keep John Smith** first,
then **Keep John**, and a colour chosen for the name that goes is carried to the one kept. Meetings
already saved keep their names, so both can still be listed here; to make a pair one person in their meetings, or one
that has no voice to merge, use [Rename People](#rename-people) in each meeting with the first name.
A pair merged here, or said not to be the same person, isn't listed again. Those pairs are kept in
`checked-duplicates.json` in Oatcake's data folder, beside `voiceprints.json`, by the two names
with their case and any note in brackets set aside, so writing either name another way doesn't
bring the pair back.

Someone's email address comes from a calendar invite, when you confirm their voice in
[Who's who](#3-review-whos-who) under the name the invite has for them (or a call is saved under it
because [every voice in it was known](#when-everyone-is-known)), or from **Add Email…**,
and a later invite with a different address replaces it. An invite that lists their name under two
different addresses, however each is spelt, gives neither. An address the invite has no name for,
which is theirs only by the name on its Gravatar profile, is given to someone who has none, and doesn't replace one they
have. It's kept with their fingerprints in `voiceprints.json`, and never in a meeting. Renaming
someone keeps it; merging keeps the address of the person merged into, or takes the other's if they
have none.

Oatcake opens where it was when it was last closed: Home, To-dos, People, a folder's page or the meeting
that was open (on the tab last chosen), with the folder that was listed, or the category or tag if
a meeting still has it; or on a recording that was still going.
Closed on a person's page, it opens on Home. Home
shows your next two calls (the rest are under Upcoming in the sidebar), each with **Record**,
which opens Record a call for it, and **Join the call** beside the one on now or next;
right-click one to ignore it. The sidebar's **Record a call** button is beside it, or **Return to
the call** during a call. When a call's series has earlier meetings with a summary, the call has
its [brief](#1-record) under it: **Write brief** asks the model on your Mac for it, as Record a
call does, and once it's written, what was agreed last time sits beside what's still open, each
point linked to the meeting it comes from, as one piece of text to select and copy. Opening Home
never loads the model by itself. Below the
calls are your three latest meetings, each with the first line of its summary (**All meetings**
lists every one), and, when to-dos are enabled, your own open to-dos, the three due soonest, with
how many you have. Add or tick off to-dos on Home, or choose **View all to-dos** to manage the
full list.

Until there's a meeting (none recorded, imported or waiting under Who's who), Home says there are
no meetings yet, with an arrow to the sidebar's **Record a call** (or, with the sidebar hidden,
the button itself). It goes once the first meeting is there. Your name, which labels your side of
every transcript, starts as the name on your Mac's account and is in Settings › General; connect
a calendar in Settings › Calendars; and bring in a recording made elsewhere with File › Import
Recording….

⌘N opens **Record a call**, and ⌥⌘F (or the search button over the meeting list) opens search over
the window. It finds meetings by their title, folder, summary, to-dos, notes and transcript as you
type, with the words marked; one found by its text shows the line with them. Meetings with every
word in their title or folder come first, then the rest, each newest first. Once
[search by meaning](models.md#search-by-meaning)'s model is on your Mac, up to five more follow
under **Close in meaning**: meetings without the words that are about what they mean, closest
first, each with the line its closest part starts with. None shows when nothing else is close
enough, and none during a call. When only those are found, the count says **No meetings with
these words**. It says **Searching…** until every meeting's text has been looked through, then how
many it found. ↑ and ↓ choose a meeting, Return or a click opens it on the tab where the words are,
with them in Find and marked (one close in meaning opens at its closest part, with nothing
marked), and Escape or a click outside closes search. Search keeps its words and results: open it
again and ↓ goes on to the next. ⌘F finds words on the tab you're reading, marked wherever they are;
on the transcript, ⌘G and ⇧⌘G step through the lines with every word. After following a link (a
to-do's, a citation in Ask or in a brief, a search result, a person's name), or opening a meeting
beside a folder's page, ⌘[ goes back to where you were and ⌘] forward again.

Words in quotes are found together and in that order: `"launch date"` finds "the launch date is
Friday" but not "the date of the launch". Straight or curly quotes both work, and a quote left
open runs to the end, so the results narrow as you type. Search and Find both take them. Four
filters narrow search to some of your meetings:

- `folder:clients` keeps the meetings in a folder whose path has "clients" in it, the folders
  inside it included. A meeting at the top level is in no folder.
- `with:jane` keeps the meetings that someone named Jane was in, going by the names each meeting
  was saved with, as a person's page does.
- `tag:renewal` keeps the meetings [tagged](#tags) renewal: the whole tag, so not those tagged
  "renewals". A `#` in front is left off, as it is when tagging.
- `category:acme` keeps the meetings in the [category](#categories) Acme: the whole of its name, as
  for a tag.

Put a value with a space in quotes: `with:"Jane Doe"`, `tag:"q3 review"`, `category:"acme renewal"`. Filters work whatever
the capitals, and with more than one, a meeting needs them all. On their own they list their
meetings at once, newest first. Any other word with a colon in it, such as 12:30, is looked for as
it is.

The window's commands are in the menus: File (New Folder, Refresh Calendars, Import Recording…,
Move to Trash), Edit (Find…, Find Next, Find Previous, Search Meetings, Ask About Your Meetings, Ask
a Saved Question), View (the meeting's tabs, the To-dos page's Open To-dos, Done To-dos and All
To-dos, and Bigger Text, Smaller Text and Actual Size for what you read and type), Go (Back, Forward,
Home, To-dos, People, All Meetings), Meeting (everything in the open meeting's **⋯** menu), Recording
(Record a Call…, Pause Recording or Resume Recording, Stop Recording…, Join Call, Show Live Notes, Copy Recording Notice) and Help, which opens these pages. [Keyboard shortcuts](keyboard-shortcuts.md)
lists the keys. Bigger Text (⌘+), Smaller Text (⌘-) and Actual Size (⌘0) change the size of
summaries, transcripts (the meeting's, the live one and Who's who's), notes, answers, the meeting
list, to-dos, times and section headings.

Oatcake follows the Mac's accessibility settings (System Settings › Accessibility › Display). With
**Reduce motion**, the refresh arrow doesn't turn, notes at the bottom of the window fade rather
than slide in, and a transcript or Ask jumps to a line rather than scrolling smoothly to it. With
**Increase contrast**, the edges of fields and cards are darker, and
notices and times get an edge of their own. An error's symbol is an octagon, not the warning's
triangle, so the two differ in more than colour. Whichever accent colour you choose (System
Settings › Appearance), times you can jump to and links are drawn in a shade of it that's at
least 4.5:1 against the page, and a link is underlined and a time is in a tinted box, so neither
is told from the words around it by colour alone. VoiceOver reads out each note at the bottom of
the window (an error's note goes when you press it) and says when an answer in Ask or a brief on
Record a call, Home or a call's screen is ready or a
[related meeting](#related-meetings-during-a-call) turns up during a call, and the menu bar item
says the time until the next call, how long a call has been recorded, that its recording is
paused, or how long until a call is recorded. In search it reads out the result ↑ or ↓ chooses.

By default, closing the window keeps Oatcake running in the background, checking for calls and
sending reminders. It stops appearing as a running app in the Dock and stays in the menu bar.
Choose **Open Oatcake** there to bring back the window and Dock icon. Turn off **Run in the
background** in Settings › General to quit when the last window closes, once any recording or work
has finished. **Quit Oatcake** (⌘Q) stops Oatcake and its call checks regardless of this setting.

## 1. Record

**Record a call**, or click an event under Upcoming. The screen has the call's title at the top,
then its time and calendars, its attendees and one box of settings: the folder, the
[summary template](settings.md#summaries) if you have any, for a calendar call its
[category](#categories), and **Several people are on this microphone**.
Pick the folder: a calendar event picks the folder named like it, or the one its earlier meetings
are in. An event with neither is offered **New folder, "…"** named after it (chosen to start with
for a recurring event; a one-off goes at the top level unless you choose it), and renaming the call
doesn't rename that folder. With no event, the new folder offered is named after the title you
type, or "Untitled meeting" while it's blank. Leave the title blank to use the folder's name, or
"Untitled meeting" at the top level. The attendees' names, and the email addresses the invite has
for them, stay with the recording until it's saved, for [Who's who](#3-review-whos-who), each with
their photo from Gravatar. **Start recording**, **Join the call** and **Cancel** follow the box.

Beside them is what you bring to the call: at the top, the open to-dos from the latest earlier
meeting in that folder that has any (ticking one updates its `todo.md`) and the Brief; at the
bottom, the prep notes, which open the call's notes. Type them one at a time into the field at the
bottom of the screen, the one points are typed into during the call, or paste a list, which becomes
a note per line. They're kept for that call until it's recorded (for about 30 days), so you can
write them ahead and come back. They're kept in `prep.json` in Oatcake's data folder; if that
can't be read, Oatcake says so and leaves it as it is, rather than starting it afresh without the
prep for every other call: none is added or taken away until it's fixed or moved aside, and a call
is recorded without it. The microphone menu at the end of that strip names the microphone
that will record, and a line above it says when the one chosen isn't connected or there's none.
In a narrow window, or with bigger text, the screen is one column, with the buttons kept in view
below it.
Someone the invite only has the address of is called by the name on their Gravatar profile, if
they have one, here and in Who's who.

When the call's series has earlier meetings with a summary, the screen has a **Brief** section
too. **Write a brief** asks the model on your Mac what was agreed last time and what's still open,
in a few points each, every point linked to the meeting it comes from. The model gets the
summaries and to-dos (not the transcripts or your notes, so a summary goes without its **Your
notes** section and its times) of the latest three meetings that have a summary, looked for among
the series' latest eight. They share the room [Ask](#5-ask) gives other meetings equally: where a
meeting doesn't fit its share, its open to-dos come first, then its done ones, and its summary is
cut to what's left. After them it gets your notes on the people invited to the call and on the
people in those meetings (not yours), from their files in the `People` folder (see
[People](#people)), within a share of the room: a fifth of what Ask gives other meetings, so 1,200
to 2,000 tokens, split equally between them and each cut after a whole line. A point taken from
them ends with "(your notes)" rather than a link. A file with only its heading adds nothing.

A calendar call in a [category](#categories) is briefed from one more meeting: the latest of the
category's other meetings (those not in the call's own series) that has a summary, looked for among
the latest eight of them. It's given after the series' own, with the same share of the room, so a
brief reads four meetings at most. A point taken from it says so after its link: **(another call
in “Acme”)**. When the series has no meeting with a summary yet and the category has, the Brief
section is there all the same, written from that one meeting. The model is told only that the
meeting is another call on the same subject, not that there are categories or what this one is
called. On Record a call the category is the one chosen there; on Home it's the one the series'
latest meeting has. Changing it on Record a call leaves a brief already written as it is, and
**Write it again** writes it for the new one.

Otherwise a calendar call's brief only comes from its own series, never from
other meetings that share its folder or its title (everyone's "1:1"):

- A call recorded from a recurring calendar event keeps that event's series with its meeting (in
  `meeting.json`; see [Save](#4-save)). The series' later calls are briefed from those meetings,
  whatever they've been renamed and wherever they've been moved, and never from one recorded from
  another series, whatever its title or folder.
- A meeting that doesn't say which series it was (saved before Oatcake kept series, imported, or
  not from a recurring event) counts when it has the call's title, capitals and punctuation aside,
  or is in the folder named like the call: "John & Jane 1-1" is the series "John & Jane 1:1".
- A one-off calendar event has no series to tell apart, so it goes by its title alone.
- A call with no calendar event is briefed from the folder chosen for it: that folder's meetings,
  and not those of the folders inside it. One going to the top level or a new folder has no brief.
- A series changed with Google's "this and following events" (a weekly call moved to another
  time, say) gets a new identifier from then on: the old one with `_R` and the date and time it
  starts from. Oatcake leaves that ending out, so it's still the same series.

A brief is only written when you ask for one, here or with **Write brief** under the call on
Home, and **Write it again** replaces it. It's laid out as on Home, with what was agreed last time
beside what's still open (one above the other in a narrow window), under a line saying what it's
written from. It's one text to select and copy, and web links in it are shown as text. A link to
a meeting opens it, and ⌘[ comes back to Record a call. Coming back to the call's screen, the
brief, the folder it was written for and your prep notes are there; a title you had typed isn't.
The brief is kept until the call is over, however it
was started, or you quit Oatcake, and the call's screen shows it during the call. It's never saved,
and isn't carried into the call's notes.
Choosing another folder clears it.

If you've set up [summary templates](settings.md#summaries), choose one on **Record a call**.
For a calendar event, Oatcake suggests the template from the latest saved meeting of its series
(failing one, the latest with the same title that isn't another series'), or **Default** if there
isn't a matching template. You can change the choice for this
recording. Oatcake keeps it with the saved meeting and uses it for the first summary, whether
that's written automatically or later. Selecting a template doesn't turn on automatic summaries.
A recording started from a reminder's button or a call notice, or when a call's countdown runs
out, doesn't pass through **Record a call**, so it takes the template Oatcake would have suggested there;
[Regenerate Summary](#regenerate-and-summary-templates) can write the summary again with another.
A calendar call's [category](#categories) is chosen in the same box, and starts as its series' last
meeting's.

Your microphone is recorded as you (unless [several people are on it](#several-people-on-the-microphone));
everything the Mac plays (Zoom, Meet, Slack, anything) is recorded as the other people. The call's screen has its title in the toolbar, with its folder
under it, and **Ask** at the toolbar's other end. The recording's state and clock, **Transcript**, **Pause** and **Stop** end where the
[live transcript](#live-transcript)'s column starts, or just before **Ask** when the transcript isn't beside the notes. In a window too
narrow for that, they follow the title. The call's [brief](#1-record), if one was written before it on
Home or Record a call, is at the top of the notes, under **Join the call** and **Copy recording notice**;
nothing writes one during the call. One still being written says so, and is shown when it's ready.
Its heading folds it away, and it stays folded for later calls until it's opened again. It takes no
more than a third of the notes' height, and scrolls within that. During the call, type each point into the field at the bottom and press Return: it's
stamped with the time you started typing it (shown at the start of the field), and goes up above
the field, so the points stack upwards with the newest at the bottom. Every point stays editable
where it is. Until the first point, a line just above the field says how it works. The field
starts a strip across the bottom (it's the same strip on Record a call, so nothing in it moves when
recording starts), with the levels of your microphone and the call audio after it and the
microphone menu at the strip's end. The brief, the points and anything else in the notes start in
line with the field and run the width of their column: as far as the
[live transcript](#live-transcript), or the window's edge when that isn't beside them. A point
too long for one line runs on to the next, and a line break typed or pasted into it is a space:
it's still one point. The strip is as tall as the one under
[Ask](#ask-during-a-call) when that's open beside it, so the two fields are level. Where the
call's screen is narrower than about 700 points (with
[Ask](#ask-during-a-call) open beside it in a small window, say), the field has a row of its own
under the levels and the menu, which are at either end of theirs; the menu shows only the
microphone's symbol (its name is in its tip). The recorder is a small helper app
(`Sources/OatcakeRecorder`) inside Oatcake; macOS asks for microphone and system-audio permission in Oatcake's name, once. Until the recorder has sent any audio the toolbar says **Not recording
yet**; if it hasn't started after a few seconds, the call's screen says to look for that prompt,
with **Open System Settings** for the Microphone settings in case it was turned down before. Until
then, **Cancel** throws the recording away (and **Close** does, if it never starts); either asks
first if you've typed notes. If audio arrives while that question is still up, **Stop
recording?** takes its place, saying that recording has started: the call is being recorded now,
and the question stays until it's answered. Neither throws away audio: if some has arrived after all (a recorder
that started late), the call ends as one whose recorder stopped by itself, and what was recorded is
transcribed, with your notes. A call whose recorder never started holds nothing up: a recording
started while its screen is still up (by a countdown, a reminder's button or a call notice) takes
its place, as if you'd closed it, and its notes go to the top of the new call's, after any prep
notes of its own, under a line that names it ("Notes from “Weekly sync”, which wasn’t recorded:",
or "Notes from a call that wasn’t recorded:" for one without a title). That line is a prep note
like the rest, and can be edited or deleted like one. If audio turns up in the call that was
replaced as it's put away, it's kept and transcribed as a meeting of its own, and its notes go
with it: they leave the new call's, unless you've changed them there already or that call has
ended. The recording
starts when the first audio arrives, and so do the call's clock and every time in it: time spent
on macOS's questions isn't in the transcript, the saved audio or the meeting's start time, and a
point typed before then is stamped 00:00.

Pick the microphone from the menu at the end of the strip, on Record a call and during the call,
or in Settings › General: "Same as Mac" follows System Settings › Sound; a chosen mic is used until it's unplugged,
then the Mac's input until it's back. Changing mic mid-call carries on recording, with the switch
filled with silence so your track stays lined up with the call. The call audio is watched the same
way: if it stops arriving or its format changes (headphones connected), it's started again, with
the gap filled with silence. A change of format on the same
device, for either track (a Bluetooth headset going over to its call mode, a new sample rate), is
acted on the moment macOS reports it, and audio that doesn't fit the format a track was started
with is left out as silence rather than recorded garbled. When the Mac is too busy for a
moment to take the audio (it skips a cycle of the sound hardware while the disk is hard at work,
say), what it missed is filled with silence too, exactly as long, so neither track falls behind the
other. The recorder takes the audio from the sound hardware without waiting on anything: it only
copies it into memory set aside for it, and converts and saves it a moment later, so a slow disk
holds up the saving, not the recording. That memory holds several seconds of audio; should the disk
stall for longer than that, what there was no room for is filled with silence as well, and the
recorder counts it in its status and in the recording's `meta.json` (`micDropped`,
`systemDropped`, in seconds, beside `micSkipped` and `systemSkipped` for cycles the Mac skipped).
When a track is missing a second or more this way, Who's who says how much, and that what was
said then isn't in the transcript; a recorder that went without finishing keeps the count too.
It's said in Who's who and nowhere else: a call saved without it (every voice known, or
**After a call** set to save) is saved without saying so, and only one saved without checking
shows it afterwards, under **Check who's who…**.

**Pause**, on the call's screen, stops recording until you choose **Resume** (both are in the
Recording menu and the menu bar item's menu too). Nothing is recorded or transcribed in between,
and the call's screen, the sidebar and the menu bar item say **Paused** (the call's screen with
**Resume** beside it too). A pause takes no time in the recording: the call's clock stops, and
what's said after Resume follows straight on from what was said before, in both tracks at the same place, so they stay lined up. Every time in the
transcript, the chapters, your notes and the player is a time in the recording, not on the clock,
and a meeting's length under its title is the time recorded. Nothing marks where a pause was, but
the saved transcript starts a new paragraph there, and still does when it's
[regenerated](#regenerate-the-transcript). (One stretch of speech that the speech model
heard as one line across a pause stays one line.)

A Mac that sleeps during a recording (its lid closed, say) pauses it, as if you'd chosen **Pause**
the moment it went to sleep. When it wakes the recording is still paused, and the call's screen,
the sidebar and the menu bar item say **Paused**, until you choose **Resume**, which carries on as
after any pause. A notification, **Recording paused**, says so too when the Mac wakes, with a
**Resume** button, since nothing is recorded until then (clicking the notification itself opens
the call's screen, and it's taken back once the recording carries on or ends); it isn't shown for
a recording you'd paused yourself before the Mac slept. Neither the time asleep nor the time from waking to **Resume** is in either track
or on the call's clock, and the transcript starts a new paragraph there. The recorder pauses
when macOS says the Mac is about to sleep, which is when the microphone and the call audio stop
arriving, some seconds before the Mac is actually asleep; a sleep that's woken straight away, or
called off, pauses the recording just the same. It also checks the Mac's own count of time
asleep when it wakes, for a sleep macOS gave no notice of, and looks for one before it saves
anything heard after waking, so none of that is kept. What was heard before the sleep is kept,
though the last twentieth of a second or so before it can be lost. A Mac that sleeps while the
recording is already paused leaves it paused, as one pause.

Pausing doesn't close the microphone or the call audio: the recorder keeps both open, so they're
there the moment you resume and the tracks can't fall out of step, and throws away what arrives
without writing or keeping any of it. So macOS still shows its microphone indicator while a
recording is paused. The recorder looks for Pause and Resume five times a second, so about a fifth
of a second after you choose Pause can still be recorded, and the screen says **Paused** once the
recorder says it has paused, not before. A paused recording stays paused until you resume or stop
it. It isn't stopped for being quiet, however long that lasts, there are no silent-microphone or
no-call-audio warnings, and you aren't reminded; those checks start afresh when you resume.
**Stop** while paused saves the call as usual. As with any recording, the recorder still finishes
by itself before the disk is full, or ten minutes after Oatcake has gone.

You're warned after 30 seconds of a silent mic or no call audio, on the call's screen (with a
warning sign beside that track's meter too) and with a notification, since you're probably looking
at the call (the no-call-audio notification only while a calling app has the microphone:
dictating on your own, there's no call audio to miss). The silent-mic notification comes once a recording, and once more if you change microphone (a headset
that cuts out room noise is silent whenever you aren't talking); the call's screen goes on saying
so for as long as the mic is silent. The recorder stops by itself before the disk is full (with
100 MB left), so there's room to finish and process the call. If the recorder stops or never starts
(no permission, a full disk), Oatcake notices (within a couple of seconds once it stops, or 15
seconds after it began launching it if it hasn't started, however long macOS takes to launch it;
time spent on macOS's permission questions isn't counted), says so the same two ways, in the
recorder's words when it gave a reason, and keeps and processes whatever was recorded, by a
recorder that started late and was gone again by the next look too. A
recorder that's stopped part-way still leaves where each track starts, so the two stay lined up;
when it couldn't, Who's who says your lines may be out of step with the call's. Stop asks
first (Return stops), and so does quitting Oatcake while a call is being recorded, analysed, summarised or saved, a draft
for sharing, a brief or an answer is being written, meetings or a recording are being imported, a saved call's
audio is being put into its meeting, or a script or Shortcut set to run when a meeting is saved is
running or waiting its turn. Quitting also asks when
it would lose something you've typed: notes for a call that couldn't be recorded, edits that
couldn't be saved, or names in Who's who. A question asked while another is on screen waits for
that one to be answered.

The call's screen says one thing at a time about the recording, in a band across it just above the
field, the most pressing first: something gone wrong (the recorder failed or stopped), with an
octagon and a red tint, then that recording hasn't started, that it's paused, that it's about to
stop because the call seems to have ended, no call audio, and a silent microphone. If your notes
couldn't be saved, a second band above it says so, whatever else is showing; if they still
can't be when the recording stops, the note at the bottom of the window says so, and stays until
you click it, since the call's screen goes. While the language model downloads during a first call, a quieter line above the
field says so.

### Live transcript

Beside your notes, **Transcript** shows the call as it's said, a moment after each pause (a second
helper, `Oatcake --live`, transcribes the audio as the recorder writes it). Like the points, it
fills from the bottom: the newest line is just above the strip, level with your newest point.
While a recording is paused nothing is transcribed; what was said just before the pause is
shown, and is never run together with what's said after it. Your lines are yours, unless
[several people are on the microphone](#several-people-on-the-microphone).
Each line from the call side gets a fingerprint, and the name of whoever it sounds like: someone
Oatcake knows by voice, or someone you've named on another line. A line nobody can be sure of gets
an obviously made-up name, a different one every time ("Mystery Guest", "Captain Placeholder"…).
The transcript follows each new line while you're at its end. Scroll up to read back and it stays
where you are, with **Jump to latest** to take you back down.
[Ask](#ask-during-a-call), at the right of the call's toolbar, answers questions about the call so
far.

Each line has its speaker's avatar beside it, as a meeting's transcript does: their photo from
Gravatar if [Settings › People](settings.md#people) has those turned on, or else their initial. A
voice with no name yet has a plain one.

Click a line's name to say who said it: the menu lists the people Oatcake knows by voice and the
people on the calendar invite. Oatcake follows that voice for the rest of the call, and fills in
the earlier lines that sound like it too. Naming a line someone else when Oatcake had put a known
person's name on it puts that person's saved voiceprint aside for this call. **Not Jane Doe** (or
whoever it was) in the same menu undoes a name you gave. The names you give are kept in the recording (`live-names.json`), and Who's who
starts from them after the call (see [Review](#3-review-whos-who)).

One line gives a rougher fingerprint than a whole call, and can hold two people, so the live names
are for following the call; the voices are told apart properly once it's over. When the live
transcript starts again partway through a call (Name voices turned on or off, or Oatcake reopened), it
catches up from the start two minutes at a time, showing lines as it goes. If its helper stops,
the pane says so; turning the live transcript off and on again starts another. Matching uses the same rule
as review (see [Accuracy](models.md#accuracy)). Settings › General turns the live transcript off,
or only the naming of voices, which saves about 180 MB of memory during a call.

### Related meetings during a call

When what's being said matches an earlier meeting closely, the meeting is shown at the top of the
call's notes, under the brief, with the part of it that matches: its title and date, then the
summary section ("Pricing · …") or the time in its transcript ("12:30 · Jane Doe: …"). Click it to
open the meeting there, with the words said that it shows marked in Find; **Return to the call** comes back to
the notes, where it still is. **×** dismisses it. Nothing else moves: the card takes its room from
the top of the notes, where there's room as the points stack up from the field, so the field keeps
the keyboard and your newest points stay beside it (in a long list the oldest go up out of sight,
as when you add a point; one you've scrolled up in stays put). VoiceOver hears "Related meeting:"
and its title.

It needs the live transcript, which is what it matches, and
[search by meaning](models.md#search-by-meaning)'s model, and it's on to start with
([Settings › General](settings.md#general)). Every ten seconds Oatcake reads what was said in the
last minute (its newest 1,500 characters) and finds the earlier meeting whose words match it best,
as Ask ranks meetings by their words (its to-dos' words too, unless **Collect to-dos** is off).
That meeting is shown only if it's close in meaning to what was said as well (a cosine of 0.803 or more, higher than search's): a meeting that only shares a
name with the call, or one only on the same sort of subject, isn't. One the index hasn't read yet
can't be shown. At most one comes every two minutes and two are shown at once, a third taking the
place of the oldest; each meeting comes once a call, so one dismissed doesn't come back. A card
follows its meeting when that's renamed or moved, and goes if it's deleted or moved to the Trash. The
meetings the call's brief was written from are left out, as they're on the screen already, and so
is the meeting a call carries on. Nothing is looked for while the recording is paused, while
nothing has been said in the last minute, or when nothing new has been said since the last look.
The words in each meeting are counted once a call, at its first look, and again only for a meeting
that has changed, so a look doesn't read through the library each time. How often it comes and
how often it's right were measured on a real library: see
[Search by meaning](models.md#search-by-meaning).

### Several people on the microphone

For a meeting round a table recorded on the Mac, switch on **Several people are on this
microphone** on **Record a call** (it's off for each new call). It's for a meeting with nobody
on a call, and for one with some people in the room and some on a call. During the call the same
switch is in the microphone menu at the end of the strip, for when someone walks in, and after it
on your card in [Who's who](#3-review-whos-who), for when nobody thought of it: there, changing it
transcribes the call again (asking first if you've named any voices), which can only be done until
the meeting is saved, as its tracks go then.

While it's on, the live transcript shows the microphone's lines under **Microphone**, with no name:
anyone in the room could have said them. After the call the microphone's track is split into
voices as the call audio is, and each gets a card in Who's who beside the call's, with its clips
and the name of anyone Oatcake knows by voice. With the speakers on, the microphone also hears the
people on the call: lines that repeat the call audio are dropped as usual, and so is a voice that
sounds like one of the call's voices and has no more talking than it, which catches the short lines
the line-by-line check can't judge. Someone in the room who is also heard faintly on the call side
talks for longer on the microphone, so they stay. With the switch off nothing on the microphone is
split, so someone talking alone is never made into two people.

You're one of the microphone's voices. The first time, choose **Merge With** and your name on your
voice's card, as for an [imported file](importing.md#an-audio-or-video-file). Saving keeps that
voice's fingerprint under your name from Settings, if it has at least half a minute of you, and
from then on, in a meeting like this or an
imported file, the voice that matches it starts merged into you: your card says Oatcake recognised
your voice, and "Includes Voice 2." with **Undo**. A meeting saved without checking who's who gives
it your name only when the match is as close as any name needs then. The fingerprint is on the
[People](#people) page under your name, where **Forget Voice…** removes it (see
[Security](security.md)).

A microphone across the room hears people less clearly than a headset, so expect more words missed
or misheard, the quietest people's most. Telling the voices apart holds up (see
[Accuracy](models.md#accuracy)).

### Calls are noticed

When a calling app or a browser has been using your microphone for a few seconds and nothing is
being recorded (a call whose recorder never started isn't), Oatcake does what **When a call
starts** in Settings › General says. To start with, a notification offers **Start recording**
(under the calendar event happening now, or starting in the next ten minutes, if there is one: of
two that overlap, the one that started last, so a call inside a day-long block is the call). Just
after Oatcake opens, a calendar that's due to be fetched again (one last fetched more than an hour
ago, say) may still have a moved or cancelled call at its old time, so the offer waits up to about
four seconds for that fetch, then goes by the last fetched events; starting a recording yourself
never waits. The
offer is taken back once a recording starts, or once the calling app has let go of the microphone
for 15 seconds; **Start recording** pressed after its call is over (from Notification Centre, or
after Oatcake was quit) opens Record a call instead of recording whatever is on then. With
**Record unless I say no**, the
notification says **Oatcake will start recording in 10 seconds**, with **Don't record**. Press
it, and nothing is recorded or written. The menu bar item counts the seconds down too, with
**Don't Record** at the top of its menu, which does the same ([The menu bar](#the-menu-bar)):
Oatcake draws it, so it's there when a Focus, or a screen being shared, holds the notification
back. The countdown doesn't wait for a calendar that's still being fetched, so nothing is recorded
later for it: until the fetch is in, or has been waited for, the countdown doesn't name the event;
the menu bar's menu and the recording do once it's known. Otherwise, once the 10 seconds are up, at Oatcake's next
look at the microphone (a couple of seconds at most), the call is recorded as **Start recording**
would record it, without Oatcake coming in front of it. The calling app letting go of the
microphone first, or a recording started another way (Record a call, a reminder), calls the
countdown off, and so does changing the setting. Clicking the notification calls it off too, and
opens Record a call, as the offer does. When recording starts, a second notification, **Oatcake is recording**, takes
the countdown's place, with **Stop**. That stops the recording without asking first, and what was
recorded is transcribed as after any Stop (before any audio has arrived it's **Cancel**, as on
the call's screen: there's nothing to keep). The one time it asks first is when that Cancel
would delete notes you've typed for the call: then Oatcake's window comes in front of the call
with the question, opening first if it was closed, so that it's seen, and nothing is thrown
away until you answer. Clicking the notification shows the call's screen. Nobody clicked
to start this recording, so tell the people on the call: the screen asks you to, as it does for
every recording (below). The countdown is only shown, and the call only recorded, when Oatcake's
notifications are allowed and shown as banners or alerts: the menu bar isn't always on screen
(macOS hides it over a full-screen app until the pointer goes to the top of the screen), so it
can't be the only way to say no. Otherwise the call is offered instead, which also needs
notifications. With both out of sight at once (a Focus, or a screen being shared, holding the
notification back while a full-screen app hides the menu bar), nothing on screen counts down,
and the call is still recorded when the 10 seconds are up: Oatcake doesn't look for a Focus or
for full screen. If that's how you take calls, **Offer to record** is the setting that never
records unasked ([Security](security.md)). A call during a calendar event you've
ignored, or left out as not a call ([Calendars](settings.md#calendars)), is never counted down
to: it's offered instead, and so is one during an event that has been recorded already, which may
be the call you've just stopped, joined again. (A countdown started before a calendar's fetch was in
isn't taken back if the fetch says so.) Each call is offered or counted down to once:
stopping a recording part-way through a call, or pressing **Don't record**, doesn't bring the
offer or the countdown back, and nor does the calling app letting go of the microphone for less
than 15 seconds (a change of microphone, say). After a countdown called off by the app letting
go, the call is counted down to again if the app takes the microphone back (a call's page that
takes it again as you join, say). **Do nothing** leaves starting a recording to you. The calling apps are Zoom, Microsoft
Teams, Slack, FaceTime, Discord, WhatsApp, Webex, Skype, Signal, Telegram and Tuple; the browsers
are Chrome, Chromium, Safari, Firefox, Arc, Dia, Edge, Brave, Vivaldi and Opera. When a recording has had a calling app on the microphone, and that app has let go and the
call audio has been quiet for 15 seconds, a notification says the call seems to have ended; 30
seconds later the recording stops and starts processing, unless you choose **Keep recording** (on
the notification or the call's screen, which also has **Stop now** to stop it straight away,
without asking) or the call comes back. Music still playing, or a call
you're only muted on, keeps it going. A paused recording is never stopped this way, and a warning
that was showing is withdrawn when you pause; the 15 seconds start again when you resume. Oatcake
tells which apps have a microphone open from Core
Audio (`Sources/OatcakeCore/CallDetector.swift`); it doesn't listen until a recording starts.
**When a call starts** and **Stop recording when the call ends** are in Settings › General.

### The menu bar

While a call is being recorded the menu bar shows its running time, with **Pause Recording** and
**Stop Recording…** (which asks first) in its menu. Before any audio has arrived, it says
**Starting…** with a dashed ring in place of the red dot, as nothing is being recorded yet, and
**Stop Recording…** does what **Cancel** does on the call's screen: it throws the recording away,
asking first if the call has notes. While it's paused, the red dot gives way to a
pause sign and the word **Paused**, beside the time recorded so far, and the menu has **Resume
Recording**. Until the recorder has done what you chose, the menu says **Pausing…** or
**Resuming…**, greyed out. While a call is counted down to (**Record unless I say no**), it shows
a red ring and the seconds left (**Recording in 8s**), with **Don't Record** at the top of its
menu and what's about to be recorded under it, whatever the settings below say, as during a
recording. When the countdown is called off it goes back to what it showed before; when it runs
out, to the recording. When not recording, the Oatcake icon is there if **Run in the
background** is on or calendar details are shown. **Show my next call in the menu bar** in Settings
› Calendars › Reminders adds the time until your next call and lists up to six calls today and
tomorrow (click one to open its Record a call screen). The menu offers **Record a Call…** when
nothing is being recorded or counted down to, then
**Settings…** in its own section, then **Open Oatcake** and **Quit Oatcake**. The menu bar item is
drawn by a third helper, `Oatcake
--menu-bar`, a menu-bar-only app: macOS doesn't show a Dock app's menu bar menu while another app
is in full screen.

A recording started from a calendar event keeps the event's **Join the call** button at the top of
its screen, for when you press record before joining. Every call's screen has **Copy recording
notice** there too, which puts a sentence saying the call is being recorded on the clipboard, to
paste into the call's chat ("I'm recording this call so I can take notes. Tell me if you'd rather I
didn't.", or [your own wording](settings.md#general)). As a recording starts, however it was
started, the screen asks for it: **Let everyone know you're recording.**, with **Copy recording
notice** in the accent colour and **Dismiss**, which go under the sentence when there isn't room
beside it rather than being cut short. That stays until you copy the notice (there or from
the Recording menu) or dismiss it, and then only the button is left. It doesn't come back for that
call, even if Oatcake reopens mid-call, and isn't shown while nothing is being recorded (the
recorder couldn't start). Oatcake has no part in the call, so it can't say it for you: telling
people is yours to do (see [Before you record](install.md#before-you-record)).

## 2. Process

On this Mac, in the background. The speech model (Parakeet unless you've chosen another)
transcribes both tracks, spelling your [jargon](settings.md#summaries) as you listed it where it
hears it (not with SenseVoice or Nemotron). The call audio is split into
voices by FluidAudio's batch diariser (pyannote segmentation, WeSpeaker fingerprints, VBx
clustering). It runs as a helper process (`Oatcake --analyse`), so a problem there can't take the
window or a recording in progress with it. Recordings are analysed one at a time (each loads the
speech models), the others waiting their turn; the helper stops when Oatcake
quits, and the analysis starts again from the beginning next time. Loading the models takes
seconds, or minutes the first time on an older Mac; if they still aren't loaded after an hour with
nothing more of them arriving, the analysis stops and says so, with **Try again**, and the call's
audio is kept. A track that can't be read
stops the analysis, rather than counting as silence. Mic lines that repeat the call audio (speaker echo) are
dropped. With [several people on the microphone](#several-people-on-the-microphone), its track is
split into voices too. Voices you named in the live transcript get those names (a voice takes the name given to
the lines it said most of); known voices are recognised from saved voiceprints; other names are
suggested from the conversation by the summary model, quoting the words that gave it away (not when
**After a call** is set to save the transcript only: see
[Saving without Who's who](#saving-without-whos-who)). The recording waits under
Who's who, transcribing, with its step (1–5), and the Dock icon's badge counts the recordings
ready to check and any that failed.
When one is ready for Who's who and Oatcake isn't in front, a notification says so, as one does when
a call that was to be [saved by itself](#saving-without-whos-who) couldn't be. A
failure shows the reason, with **Try again** and **Discard…** (and says when trying again won't help); **Discard…** is in the toolbar while
it's being transcribed and on Who's who as well, and in the menu you get by Control-clicking the
recording in the sidebar. A call that starts being saved as a meeting while **Discard…** is asking
(by itself, with **After a call** set to save it) is no longer one to discard: the question goes.
**Discard…** chosen or confirmed for one that's being saved, or has been, deletes nothing and says
so. Once it's transcribed, it's **Ready to check**, unless
[every voice in it is known](#when-everyone-is-known). A recording whose Who's who can't be opened says why, with **Try again**
(it's analysed again) and **Discard…**. A recording whose recorder went without being able to
finish it (the disk was full) still waits here, rather than being hidden until Oatcake reopens.

An audio or video file [imported as a recording](importing.md#an-audio-or-video-file) goes through
the same steps. All of its sound is the call audio and its microphone track is empty, so every
voice in it is told apart, yours included. So does a saved meeting's audio when its
[transcript is regenerated](#regenerate-the-transcript), with the speech model picked for it.

## 3. Review (Who's who)

Change the title (the field at the top) or the folder it's saved in if you want to. One card per voice: play its clips
(the first words said in each are under it, so voices can be told apart without sound),
confirm or type the name, or pick one of the people on the call's calendar invite (each is offered
until they've been given a voice) (with where the suggestion came from: named by you during the
call, recognised from before, or guessed from the conversation), merge it into another
voice or into you (**Merge With**), say **Several People Share This Voice** ("Several people"), or **Leave Out of This Meeting** when it isn't part of the
call (people talking in the background, say): its lines then stay out of the transcript, the
summary and the to-dos. **Put Back** undoes leaving one out, and **Undo** a merge. Unnamed voices
are saved as "Voice 1", "Voice 2"… The transcript beside it updates as you name voices. Confirmed
voices with 30+ seconds of speech are saved, so they're recognised next time. A name Oatcake
already knows a voice by is that person however you type it: in other capitals or with other
accents ("jane doe" or "Jané Doe" for Jane Doe), the fingerprint is kept with their others, and
the meeting has the name as you typed it. With a note in brackets after it ("Jane Doe (Acme)")
it's someone else of that name, whose voice is kept apart.

A voice you named as two people during the call, each on at least two lines it said, starts with no
name: its card says you named it as different people and offers each name to pick. It may be one of
them, or both run together, which is what **Several People Share This Voice** is for. Saved without
picking, it's "Voice 1" and so on, and no fingerprint is kept for either. Each line you put a
name to counts once; the lines Oatcake then named by itself because they sounded the same don't count. A single line
given another name is taken as a slip: the voice has the name most of its time was given.

A recording imported from a file has no microphone track, so the card with your name has nothing
in it and says so: your own voice is one of the other cards, to name like the rest or to merge
into you. So is a meeting with [several people on the microphone](#several-people-on-the-microphone).
Once Oatcake knows your voice it starts merged into you. **Undo** on your card puts a voice merged
into you back on a card of its own. Until a recorded call is saved, your card also has **Several
people are on this microphone**, which transcribes it again.

When the call came from a calendar event and you confirm a voice under the name the invite has for
someone (picked from the invite or typed; capitals, accents, the spaces around it and a note in
brackets after it don't matter), that person also gets the invite's email address for them, as long
as Oatcake has a fingerprint for them (from this call or an earlier one). It's kept with
their fingerprints and nowhere else: not in the meeting, and never given to the language model. A later call whose invite has a different
address for them replaces it.
The [People](#people) page shows it and can change or remove it, and it's what **Show photos and
profiles from Gravatar** in [Settings › People](settings.md#people) looks them up by (on to start
with).

### When everyone is known

With **After a call** left to wait for you (Settings › General, the default), a call doesn't stop
here when there's nobody in it to name: every voice in it besides your microphone is one you named
during the call, or one Oatcake is sure it recognises from before (the same closer match that
[saving without Who's who](#saving-without-whos-who) asks for), you included (a voice it's that sure
is you, which this screen would start merged into you). It's saved as soon as it's transcribed, as
if you'd opened Who's who and pressed **Save** without changing anything: in the folder and under
the title it was recorded with, its voices remembered and the invite's email addresses kept as a
save here keeps them, and its summary and to-dos written. A note says where it was saved, as for a
call saved by itself, and no notification says it's ready to check. A file you
[imported](importing.md#an-audio-or-video-file) goes by the same rule, with nobody in it taken to be
you but a voice recognised as you. A meeting's audio
[transcribed again](#regenerate-the-transcript) goes by it too, with a voice named from the
transcript it replaces counted as known. A name guessed from the conversation, a match that isn't sure
enough (to you as well), or a voice you [named as two people](#3-review-whos-who) during the call,
means the call waits here as usual. So does a call in which no voice was
heard but yours, so that this screen's note that no other voices were heard is seen, and one in
which no speech was found. So does one with **Several people are on this microphone** on and no
call audio, when the only voice told apart is you, however sure the match: the voices in the room
may not have been told apart. One that can't be saved (the
[Meetings folder](meetings-folder.md#where-it-is) isn't there, say) waits here too, with a note
saying why.

### Saving without Who's who

Settings › General › **After a call** can save each call as soon as it's transcribed, instead of
waiting here: **Save with a summary**, or **Save the transcript only** (no summary or to-dos).
Voices you named during the call, and voices Oatcake is sure it recognises from before, keep their
names (a closer match than this screen asks for, since nobody is looking), and every other voice, one
you named as two people included, is "Voice 1", "Voice 2"…, whatever the
model guessed from the conversation: a guess, or a match that wasn't sure enough, waits on the
voice's card as a suggestion. **Save the transcript only** doesn't ask the model for names at all, so
the call is saved as soon as it's transcribed and only a match that wasn't sure enough waits as a
suggestion. No voice is remembered from names nobody checked, and no email address is kept for one.

The meeting says it was saved without checking who's who: **Check who's who…** opens this screen for
it, and **Update meeting** writes its transcript and `meeting.json` again in place, puts the new
names where the old ones were in its summary, to-dos, chapters and draft for sharing (as whole words: each "Voice N" stands for
one voice, so it's an exact swap wherever the model wrote it that way), and leaves your notes
(`notes.md`, and the summary's copy of them) and its title as they are. Name them while the summary is still being written and it's written again
from the named transcript. **Keep these names…** keeps the names it has, once you've confirmed
that its voice clips are deleted. If a call can't be saved by
itself (the [Meetings folder](meetings-folder.md#where-it-is) isn't there, say), it waits here as
usual, with a note saying why, and so does one with audio in which no speech was found (so it
can be checked, and its audio isn't deleted). When Oatcake isn't in front, a notification says it's
waiting too. Quit while names are being suggested, and they're
suggested again (and the call saved) when Oatcake next opens.

## 4. Save

The meeting is a folder in the folder you picked, such as `2026-11-05 1400 Weekly sync/`, of files
any app can open: `transcript.md`, `notes.md` (your own notes, untouched), `summary.md`, `todo.md`
(its to-dos), `chapters.md` for a call of ten minutes or more, `draft.md` once you've asked for a
[draft for sharing](#draft-for-sharing), and `meeting.json`, with its title, times and people.
[The Meetings folder](meetings-folder.md) describes each file and its format, for a script or an
app that reads or changes them. A long turn in the transcript is broken at a pause about every
half minute, each part with its own time.

Saving doesn't involve the summary model: the meeting is written straight away with its transcript
and notes, and its summary and to-dos are written in the background and appear in the meeting when
they're ready. Your notes steer what the summary focuses on; a paragraph or heading among them is
given to the model as a note with no time, as a prep note is. The model on your Mac writes for one
thing at a time, so while it's busy with something else (another meeting's summary, a question in
Ask) the meeting says **Waiting for the language model…** until its turn; so do name suggestions,
briefs and drafts for sharing. If the
summary can't be written (the model's download was interrupted, a server of your own that's down),
the meeting says why in plain words (the raw message is behind Details) and shows **Write summary**
to try again later. **Write summary** on a summary that was written and has been emptied since asks
for the summary alone when the meeting has to-dos, and leaves those as they are. If the summary
is written but its to-dos can't be (the model's reply for them can't be read, or the request for
them fails), the summary is kept and the meeting says why above its to-dos: **Regenerate To-dos**
in the **⋯** menu asks for them again. A call too long for the model to read at once is
[summarised in parts](models.md#language-model), and the model then joins its notes on each part
into one summary. If it can't (the notes are too long between them for the model to read at once
with room left for a short reply, or that last request fails or is cut off), the summary is the
notes on each part, one after another in the order of the call, with every part's to-dos: longer,
and a topic the call came back to is written up more than once, but nothing the model wrote is
lost. **Regenerate Summary** asks again from the start.

With a script or a Shortcut set in Settings › Storage ›
[When a meeting is saved](settings.md#when-a-meeting-is-saved), it's run with the meeting's folder
once the summary and to-dos are first written (straight after the save for a call saved with the
transcript only), once for each meeting (and again for a part [carried on](#carry-on-recording)
later), in the background. One still waiting its turn when Oatcake quits runs after it next opens.
If it fails, a note says so; the meeting is saved all the same.

A summary says where its points come from:

- **Each point has the time it rests on.** Whatever the summary instructions or template, the
  model is asked to end each point with the time of the transcript line behind it, as `[12:34]`.
  Click one to go to that line of the transcript, as with a to-do's time. A time is kept only if
  a line of the transcript starts at it. One that isn't a line's is taken out and its point stays:
  it's never moved to a line nearby. A model that gives no times leaves a summary without them,
  and a transcript without times (some imports) isn't asked for any. A time you type into a
  summary yourself is left as you typed it. A to-do's time is taken out when it's past the last
  line of the transcript, and the to-do stays.
- **Your notes are shown as yours.** When the summary is written, Oatcake copies `notes.md` as it
  is then, word for word, to the end of `summary.md` under a **Your notes** heading. The model
  doesn't write that section, and one it writes under that heading itself is dropped. A meeting
  with no notes has no section. It's ordinary Markdown: everything from the `## Your notes` line
  to the end of the file, so write anything of your own above it. Edit or delete it and it stays
  as you left it until the summary is regenerated.

Your notes are for you, so a summary goes to other people without them. The **Your notes**
section is left out of what Copy Summary and Share take, of a meeting's summary dragged into
another app as text, and of what a [draft for sharing](#draft-for-sharing) and a
[brief](#1-record) are written from. Ask (for the meeting that's open) and the
[MCP server](settings.md#other-apps-local-mcp-server) are given your notes as the notes
themselves (`notes.md`), so they get the summary without a second copy; the other meetings Ask
finds are given without their notes, as before. To pass your notes on, use Copy My Notes or Share
on the My notes tab. A meeting dragged out as its folder is all its files, as it always was.

With the summary, the model is asked for the call's chapters: its main topics, twelve at most,
each with the time it starts. A time is kept only as the time of a line in the transcript, and a
topic without one is dropped. They're kept in `chapters.md`, so they're read without the model from
then on, and can be changed there as Markdown. A call under ten minutes has none, and neither has
a transcript without times (some imports). If the model's reply for them can't be read, the
meeting has no chapters; its summary and to-dos are written all the same. They're asked for with
the summary's reasoning switch. With **Chapters** turned off in
[Settings › Summaries](settings.md#summaries), none are asked for, and a meeting's chapters aren't
shown until it's on again; `chapters.md` is left as it is. The model is also asked for up to three
[tags to suggest](#tags) for the meeting, once, after the first part of a call done in parts,
unless **Tags** is off there.

Summaries, to-dos, drafts for sharing and Ask's answers call everyone they/them. The model only
has a name to go on, and guessed wrong: a man with a name it read as a woman's was "she", and
telling it his pronouns still left "she" in about 1 summary in 4. So every he/him/his and
she/her/hers it writes is changed to they/them/their afterwards, with the verb after it agreeing
("she needs" becomes "they need"). That's done for English only; in another language "he" or
"her" can be another word.

### Reading and editing

Tabs, in the toolbar over the meeting: Summary (with the meeting's to-dos at the top), Transcript
and My notes (⌘1–⌘3), and Draft (⌘4) in a meeting that has a [draft for sharing](#draft-for-sharing), each
laid out (**Read**) or as editable Markdown (**Edit**) from the switch at the top right of the tab (saved as you type;
Summary shows `todo.md` and `summary.md`). In **Edit**, the file's box fills the window below the title, and
a long file scrolls inside it; on Summary, the to-dos' box grows with its to-dos up to eight lines, then
scrolls. In a window too short for them, the page scrolls. Each tab opens at its top the first time, and
where you left it after that for as long as the meeting stays open. In **Read**, a summary or draft is one piece of text: a
selection can run across its paragraphs, headings, lists and tables, and copies with its
formatting. A line of the transcript that isn't something someone said at a time (one you added in
**Edit**, say) shows as plain text where it is, and so does a line of your notes that isn't a point (a heading there shows as one, without its `#`s).
Click a note's time to go to that moment in the transcript; in a meeting whose transcript is missing or
has no times, it's plain text. If the file changes while you type (its summary
arrives, or it's edited in another app), Oatcake doesn't save over it: it shows the file as it is
now and keeps what you typed beside it, as `summary (your version).md` and so on, and says so.
Everything else that can be done to the meeting is in
the **⋯** menu at the right of the toolbar, and the same commands are in the Meeting menu and the
meeting's right-click menu in the list. Those for one tab (**Regenerate Summary**, **Change
Summary…**, **Draft for Sharing…**) are greyed out on a tab they don't apply to, and in the
right-click menu of a meeting that isn't open. **Regenerate Transcript…** is there on every tab of
the open meeting. Copy is named for the tab you're on (**Copy Summary**, **Copy Transcript**,
**Copy My Notes**, **Copy Draft**) and puts that tab (the summary with its
to-dos and without its **Your notes** section, the transcript, your notes or the draft) on the clipboard under the meeting's title and date,
formatted for Google Docs, Pages or mail and as Markdown for anything that only takes plain text,
and **Share** sends the same text with Mail, Messages or another app. With **Include times when
copying or sharing** turned off in [Settings › Summaries](settings.md#summaries), the summary and
its to-dos go without their times in the call, and so do a meeting's summary dragged into another
app as text and text selected in a summary and copied.

A web link in a summary or a draft is a link, and resting the pointer on it shows its whole
address. The model wrote the text from what was said on the call, so a link's words needn't match
where it goes. A link whose text is its address (`example.com/page`, with or without `https://`,
`www.` or a slash at the end) opens in your browser when clicked. Any other asks first, showing
the site it opens and the whole address, with **Open link** and **Cancel**. When the text is
itself another site's address, the question says both, and Return doesn't open it. Only `http`
and `https` addresses are ever opened.

A meeting with chapters lists them above its transcript, under **Chapters**: each topic with the
time it starts. Click one to go to that line of the transcript; with saved audio, the player goes
to that moment too. A meeting without chapters shows no list. Search, Ask and the
[MCP server](settings.md#other-apps-local-mcp-server) don't read chapters, and Copy and Share leave them out.

### Listening to the recording

If a meeting has saved audio, a player sits below its title, with the recording's length. Use the
slider or click a time in the rendered transcript to jump to that point in the recording, before or
after pressing play. Space plays and pauses while no text field has the keyboard, and ⌥← and ⌥→ go
back and on 15 seconds. If playback is paused, it
stays paused at the new time. In a meeting with chapters, a small mark under the slider shows where
each one starts; rest the pointer on a mark for its title, and click the chapter in the list above
the transcript to go there. Playback stops when you leave the meeting. For calls recorded in
Oatcake, turn on [Keep call audio after saving](settings.md#storage) to make audio available for
future meetings.

### Regenerate and summary templates

To write a summary or its to-dos again (after changing the instructions in Settings › Summaries
or To-dos, say), choose **Regenerate Summary** or **Regenerate To-dos** from the **⋯** menu on
the Summary tab and confirm. With [summary templates](settings.md#summaries) set up, Regenerate Summary
lists them: the meeting's summary is written with the one you pick, and the meeting keeps it for
any summary written of it later. Only that part is asked for and replaced, edits and ticks
included; the rest of the meeting stays as it is. The old one stays until the new one is ready,
and stays if it fails or is changed somewhere else meanwhile. A regenerated summary ends with
your notes as they are now under **Your notes**, whatever was done to that section before.
Regenerate Summary asks for the
meeting's chapters again too: the new ones take the place of those in `chapters.md`, and if none
come back, the ones there stay. It asks for [tags to suggest](#tags) again as well: the new ones
take the place of the suggestions still there (none, if it suggests none), and the meeting's tags
stay as they are.

### Regenerate the transcript

**Regenerate Transcript…** in a meeting's **⋯** menu transcribes the meeting's audio again, on this
Mac, and puts the new transcript in place of the one it has. Use it to try another speech-to-text
model on a call that came out badly, or after adding [jargon](settings.md#summaries).

It needs the meeting's audio, its `audio.m4a`. A call's audio is kept only when
[Keep call audio after saving](settings.md#storage) was on as it was saved. For a meeting without
it (one imported from Granola, or from Quill without its recording, too) the command is still
there, and says why it can't be done. It says so as well for a meeting whose `meeting.json` can't
be read, and for one whose audio is still being put in its folder just after a save.

The sheet asks which **Speech to text** model to use, and the **Language** for a model that needs
telling. It starts on the one in Settings › Models, and the choice is for this transcript only:
the setting stays as it is. A model that isn't on this Mac yet is downloaded first. The sheet says
what's replaced and what's kept:

- **Replaced**: the transcript, then the summary, the to-dos, the chapters, the
  [tags suggested](#tags) and the [draft for sharing](#draft-for-sharing) when there is one, which
  are written again from the new transcript. Your edits to them are lost, and so are to-dos you've
  ticked or added. With to-dos turned off in Settings, the to-dos there are left alone.
- **Kept**: the audio, the meeting's details (title, date, folder, tags and the rest of
  `meeting.json`, but for who was in it, which is taken from the new transcript) and **My notes**.

Oatcake copies the audio into a recording of its own, which goes through
[Process](#2-process) under **Who's who** like a file that's imported, as **Transcribing again**.
The meeting isn't touched until the new transcript is saved: if transcribing fails, or you choose
**Discard…**, the meeting stays exactly as it was. A meeting's transcript is regenerated once at a
time: until the first is saved or discarded, the meeting says it's under Who's who, with **Show**,
and asking again says so too. While Oatcake is copying another meeting's audio, or importing a
file, asking says to try again when that's done.

The saved audio has everyone in one track, so your own voice is one of the voices this time.
Oatcake names the voices from the transcript the meeting has: the audio is the same, so a voice
that talks when the old transcript says Jane Smith did is Jane Smith. A voice gets a name this way
when at least 80% of what it said, and at least 20 seconds of it, falls in one person's
paragraphs. Only a person's name is carried, never "Voice 2" or "Several people". A voice that
talks where your lines are is merged into you. Two new voices can get the same name, and are one
person in the new transcript. A name from the old transcript is used in place of one a fingerprint
gave the voice: it was put to this very audio. A voice the times say nothing of keeps its
fingerprint match.

- **Every voice named** this way, or recognised for sure by its fingerprint: the new transcript is
  saved straight away, with no question, as [when everyone is known](#when-everyone-is-known).
- **Any voice without a name**: the recording waits in [Who's who](#3-review-whos-who), which says
  which meeting it's for, with the names it found filled in and where each came from. Its title
  and folder can't be changed there. **Save** puts the transcript in the meeting. It waits there
  whatever **After a call** is set to: a regenerated transcript is never saved with unnamed voices
  by itself.

Saving replaces `transcript.md` in the same meeting, wherever it has been moved to and whatever
it's called now. A meeting [recorded in parts](#carry-on-recording) stays in parts: each part's
lines are replaced, its `*Carried on at …*` line stays, and a part in which nothing was heard this
time keeps the lines it had. A new paragraph starts wherever the call was paused, as before; a
meeting saved before Oatcake kept its pauses in `meeting.json` doesn't say where, so one person's
words either side of a pause can be one paragraph. The summary, to-dos, chapters and
draft are emptied at that moment, so nothing written from the old transcript is shown as if it were current, and the summary and
to-dos are written again with the meeting's own template, as after any save. The draft is written
again once the summary is. If the summary can't be written, the Summary tab says **No summary
yet** and why, with **Write summary**; the draft is then asked for again with
**Draft for Sharing…**. To-dos already sent to Reminders stay there, and a script or Shortcut set
to run when a meeting is saved doesn't run again. A meeting
[saved without checking who's who](#saving-without-whos-who) has nothing left to check: its names
are the ones this transcript was saved with. Someone whose fingerprint was kept
from the call keeps that one: it's from the call's own track, and the meeting's audio has everyone
mixed. A voice with none from the call (yours, on a call you recorded) is remembered from this
transcript. A name put right in Who's who (Jane Smith, from the old transcript, made Joe Bloggs)
takes the fingerprint saved from the call with it, as [Rename People](#rename-people) does, when
every voice the old transcript gave that name has the one new name.

If no speech is found in the audio, the transcript is left as it is. If the meeting has gone to
the Trash by the time the new transcript is saved, it isn't saved as a meeting of its own: put the
meeting back and save again, or discard it. And it isn't saved while the meeting's summary or draft
for sharing is being written from the transcript it has: it waits under Who's who, saying why,
for you to press **Save** there once that's done.

### Change a summary by asking

For one change rather than a whole new summary, choose **Change Summary…** from the **⋯** menu on
the Summary tab, say what should change ("shorter", "add the numbers we agreed") and press
**Change**. It's there whenever Regenerate Summary is. The model is given the summary as it
stands, with your edits, and the transcript and your notes, so it can add something that was
said. It's told to make that change and leave the rest as it is, with the same headings and
style, and not to list to-dos, which stay as they are. It follows the summary's reasoning switch
and your jargon, but not your summary instructions or a template: the summary keeps the shape it
has. The **Your notes** section isn't the model's to change: it's taken off before the model is
given the summary and put back exactly as it was, so a request can't reword your notes. A point
the model adds is asked for with its time, which is checked like any other; times the summary had
already are kept. A call too long for the model to read whole beside its summary is given as
[Ask](#5-ask) gives one, the parts of the transcript nearest what you asked for, and Oatcake says
so when the change arrives.

The summary that's there stays until the changed one is ready, and stays if the request fails or
the summary is edited meanwhile; the meeting says why, with **Try again**. Edit › Undo (⌘Z) puts
the old summary back, and Redo the changed one, unless the summary has been edited since.

### Draft for sharing

**Draft for Sharing…** (⇧⌘D) in the **⋯** menu on the Summary or Draft tab has the model write
the meeting's summary and to-dos again for other people to read, following your
[draft for sharing instructions](settings.md#summaries), plus anything you ask for that draft alone
("shorter, and leave out the budget"). It's given the summary and to-dos as they are, with your
edits, the meeting's title, its people and your jargon, and nothing else: not the transcript and
not your notes (the summary's **Your notes** section is left out, and so are its times in the
call, which mean nothing to someone who wasn't on it), so it can't bring back anything you took out of the summary. The draft goes in the meeting's `draft.md` and opens in a **Draft** tab
(⌘4), which only meetings with a draft have; edit it there, then **Copy Draft** or
**Share** it. Asking again replaces the draft, edits included, and says so first; the old draft
stays until the new one is ready, and stays if it fails or is edited meanwhile. Renaming speakers
renames them in the draft too.

### To-dos

Tick to-dos off in place, and ⌘Z ticks one back; a due date can be a date ("30 October" or "Fri, Oct 30", or in
numbers "2026-10-30" or, month first, "10/30/2026") or a
day as it was said ("Friday", "tomorrow", "end of the week"), counted from the day of the meeting;
a to-do's time (on the line under it, after its owner and due date) jumps to that moment in the
transcript. **To-dos** at the top of the sidebar gathers every meeting's to-dos (open and overdue
counts beside it): Open / Done / All, grouped by due date, folder or owner, and everyone's, yours
("Mine" is your name from Settings) or one person's, however their to-dos spell the name. The line
over the list counts what's under the one of Open, Done and All you've chosen. It keeps those
choices while Oatcake is open.
Click a to-do's owner there for [that person's page](#the-window).
Ticking one there updates that meeting's `todo.md`, and under Open it leaves the list a moment
later, once its tick and line have been seen (⌘Z brings it back, and it's under Done too). Add a to-do under a meeting's Summary and it goes in that
meeting's `todo.md`; add one on the To-dos page and it goes in the Meetings folder's own
`todo.md`, owned by you unless you name someone (under Open or All: Done has no field to add one, as
it would be open; if one person's to-dos are listed and the new one isn't theirs, everyone's are
listed again, so it's in sight). Type owner and due date after dashes: `Send the deck - Jane - due Friday`.
In your own list, give a date for a day that matters, as the example under the field does: with no
meeting to count from, "Friday" there is always the next one. Only the last piece that isn't
a due date is the owner, so a task can have a dash of its own (`Compare A - B pricing - Jane`).
Right-click one of your own list's to-dos to **Edit** it in place (Return saves, Escape doesn't)
or **Delete** it. If you keep your tasks in the Reminders app,
[Add my to-dos to Reminders](settings.md#to-dos) in Settings › To-dos adds yours from each call
there; if you keep them somewhere else, turn off [Collect to-dos](settings.md#to-dos).

### Changes from other apps

An app you've let add to your meetings over MCP
([Settings › Storage](settings.md#other-apps-local-mcp-server)) changes the same files the window
does: it ticks, unticks and adds to-dos in a meeting's `todo.md` or the Meetings folder's own, adds
a line at the end of a meeting's `notes.md`, and adds points to an upcoming call's prep notes. The
line is marked `[added]` where a time would be (`- [added] Jane Doe booked the room`): a line with
neither is a prep note. My notes labels it **Added**, and a regenerated summary's model is told it
was added after the call rather than written before it. Each change is made to the file as it is at
that moment, as the window's are, and Oatcake and the app's server take turns: each holds a lock on
the Meetings folder (or, for prep, on Oatcake's data folder) from reading a file to writing it back.
An open meeting and the To-dos page show the change a moment later, as they show one made in Finder.
Anything you've typed in the same file that hasn't been saved yet stays as you typed it, and when
it's saved it goes beside the file (`notes (your version).md`, say) rather than over the app's
change. Prep an app adds while Record a call is open for that call shows there a moment later.
Adding or removing a point there changes the prep as it's saved then, so the app's points stay, and
**Start recording** takes the prep as it is at that moment.

### Organising meetings

Organise meetings by dragging them onto folders, or with **Move To** in a meeting's menus, which
lists every folder; ⌘-click or ⇧-click selects several, and they all move. Right-click a meeting for
the same commands as its **⋯** menu, among them **Rename…**, **Move To**, **Show in Finder** and
**Move to Trash**; right-click several for **Move 3 Meetings To**, **Show in Finder** or **Move 3
Meetings to Trash…** (with however many are selected), which asks first.
⌘⌫ (File › Move to Trash) moves the meetings selected in the list to the Trash (asking first for
several) and opens the next one, as in Mail, and ⌘Z puts back what was just moved, with **Check
who's who…** still there for one saved without checking. Renaming a meeting changes its title (in
`meeting.json`) and its folder's name, which keeps its date. A title too long for a folder's name
is cut short there and kept whole in `meeting.json`. If another folder there has the new name
already, only the title changes. Dragged out of Oatcake, a meeting is
its folder (into Finder or a mail, say), or its summary where only text goes.
Folders can hold folders. Click the arrow next to a folder's name, or press → and ←, to show or hide
its subfolders. Right-click a folder for **Record Here** (Record a call, with that folder chosen), **New Folder Inside…**, **Rename…** (or press Return),
**Show in Finder**, **Apply Category to All Meetings** ([Categories](#categories)) or **Move to
Trash** (or ⌘⌫, which asks first if it holds meetings). A folder
that can't be created or renamed (another already has the name, say), or a meeting that can't be
renamed, is asked about again with what you typed, and the note at the bottom of the window says
why. Finder and the app stay in step: a folder or meeting renamed or moved, in Oatcake or in
Finder, takes along what Oatcake is doing with it.
The folder listed and an open meeting stay open where they went, with
anything typed in it; a summary, draft or to-dos being written for a meeting are written where it
is now; a call being recorded, transcribed or checked for a folder, or about to be on **Record a
call**, is saved where the folder is now, rather than making the old one again; and Ask keeps the folder it was set to. In Finder,
that's as long as it stays in the Meetings folder. Moved out of it, or deleted, a folder or meeting
that's open gives way to the nearest folder that's still there, a summary or draft being written
for it isn't written, and a call for it is saved in a folder made again under the old name. The
meeting list's width drags, like the sidebar's.

### Tags

A meeting is in one folder, but can have any number of tags: for a kind of call that's in several
folders ("renewal" calls with each client, say), or a meeting that belongs in two places. They're
under the meeting's title, after who it was with. Type a tag into **Add a tag** and press Return;
the tags your other meetings have are offered as you type. Click one to put it in the field, or
choose one with ↓ and press Return to add it. Click a tag to search for every meeting with it
(`tag:renewal`). Its **×** takes it off. Every tag in use is also a row under **Tags** in the
sidebar, which lists its meetings ([The window](#the-window)).

A tag is kept as you first typed it, without a `#` in front (`#renewal` is the tag renewal), extra
spaces or double quotes. A meeting has each tag once, whatever its capitals and accents, and a tag
your other meetings have takes the spelling they have it in. Tags are kept in the meeting's `meeting.json`
([The Meetings folder](meetings-folder.md#meetingjson)), so they go wherever it's moved, and they're
listed from the meetings: a tag goes when its last meeting drops it. The
[MCP server](settings.md#other-apps-local-mcp-server) gives each meeting's tags with its path and
title.

When a meeting's summary is written, and again when it's regenerated, the model suggests up to three
tags for it: one your other meetings have where it fits (it's given the 30 they have most), spelt
as they spell it, or a new one where none does. They're shown after **Add a tag**, each in a dashed
outline with a **+**. Click one to tag the meeting with it, as typing it in would; its **×**
dismisses it. The meeting's tags don't change until you choose one. A suggestion stays, across
restarts, until it's added or dismissed (it's kept in `meeting.json` as `suggestedTags`), or a
summary written again (Regenerate Summary, say) suggests others in its place, so they don't pile up.
Dismissing isn't remembered, so a summary written again may suggest the same tag again. What the
model suggests is checked as a tag you type is, and one longer than 40 characters, one with a
character that could hide or reverse its text, or a tag the meeting has already (when it was asked,
or by the time the summary is written), isn't suggested. A part [carried on](#carry-on-recording)
has the meeting's tags, and isn't asked about: its summary leaves the suggestions as they are, and
so does **Change Summary…**. If the model's reply can't be read, there are no new suggestions and
those there stay; the summary and to-dos are written all the same.

With **Tags** turned off in [Settings › Summaries](settings.md#summaries), a meeting has no Tags row
under its title, the sidebar has no Tags section and no tags are suggested. The tags and suggestions in each `meeting.json` are left
as they are, so turning it on again brings them back; `tag:` typed in search still finds the
meetings tagged, and the MCP server still gives each meeting's tags.

### Categories

A category says that calls are about the same subject, whatever series or folder they're in: the
weekly call with a client, the pricing call and the contract review, say. It does two things. A call's
[brief](#1-record) reads the latest other call in its category as well as its own series, and
[Ask](#5-ask) can look through one category's meetings. A meeting has one category or none, and
only you give it one: the model never sets or suggests a category, and isn't told its name.

It's under the meeting's title, after its tags. Type a name into **Add a category** and press
Return; the categories your other meetings have are offered as you type. With one set, the field
is **Change category**, and what you type takes its place. Click the category to search for every
meeting in it (`category:acme`). Its **×** takes the meeting out of it. Every category in use is
also a row under **Categories** in the sidebar, which lists its meetings
([The window](#the-window)). A meeting with none says
what a category is for beside the field. The row is always there: it doesn't go by the **Tags**
switch in Settings, which is for tags and the ones the model suggests.

A category carries from one call to the next. On **Record a call**, a call from a recurring
calendar event starts in the category its series' latest saved meeting has (none, if that has
none), found as its summary template is. Choose another there, **None**, or **New Category…**
before recording; the choice is saved with the meeting. Like the template, it isn't kept if you
leave the screen before starting. A recording started from a reminder's button, a call notice or a
countdown takes the series' category without asking. A one-off event starts with none, which you
can change on **Record a call**. A call with no event has no Category row there, and it and an imported
file start with none: give the meeting one afterwards. A part
[carried on](#carry-on-recording) keeps the meeting's.

To put a whole folder's meetings in a category, right-click the folder and choose **Apply Category
to All Meetings**, then a category your meetings have, **New Category…** or **No Category**. It
takes in the meetings in the folders inside it. Oatcake asks first, saying how many meetings would
change and how many of those have another category now, which is replaced; **No Category** takes
it from every meeting that has one. Meetings already in the category aren't counted; when none
would change, the note at the bottom of the window says so instead. It's done
once, for the meetings there now: a meeting saved or moved into the folder later isn't changed. A
meeting whose `meeting.json` can't be read or changed is skipped and left exactly as it was, and
the note at the bottom of the window says how many were changed and names those skipped (up to
three, then how many more); it stays until you click it.

A category is kept as a tag is: without a `#` in front, extra spaces or double quotes, and one
your other meetings have takes the spelling they have it in, whatever its capitals and accents.
Typed again in other capitals or accents, one only this meeting has takes the new spelling. It's
kept in the meeting's `meeting.json`
([The Meetings folder](meetings-folder.md#meetingjson)), so it goes wherever the meeting is moved
and stays when its summary is written again or its voices are named later. Categories are listed
from the meetings: one goes when its last meeting leaves it. The
[MCP server](settings.md#other-apps-local-mcp-server) gives each meeting's category with its tags.

### Rename People

**Rename People…** in a meeting's **⋯** menu puts a wrong name right after the meeting is saved,
or
names a "Voice 2": it lists the transcript's speakers, each with their first words, and a field for
another name. Only that meeting changes: the transcript's labels (never what was said), the names
in its summary, to-dos, chapters and draft for sharing, and its people in `meeting.json`. Your notes keep your words, in
`notes.md` and in the summary's **Your notes** section. Two names can swap, and giving two
speakers one name makes them one, which the sheet says before you choose Rename, since it can't be
undone; "Several people" stays as it is. The fingerprint saved from that
call goes with the name, so the next call isn't recognised as the wrong person too. It stays only
when the new name is the old one spelt out ("John" → "John Smith") and the voice clearly matches
their other calls (the People page renames a person for the calls that follow; meetings already
saved keep the name they have). A name changed only in its capitals or accents ("José Doe" →
"Jose Doe") is the same person: all their fingerprints go under the new spelling, which is the one
Oatcake suggests from then on. It's greyed out while the meeting's summary, to-dos or draft for
sharing is being written, which would come back with the old names. A meeting saved without checking
who's who has **Check who's who…** instead.

### Carry on recording

A call that stopped and started again (a break, a dropped connection, a second session the next
day) can go on in the meeting it began in. **Carry On Recording** in a meeting's **⋯** menu, its
right-click menu and the menu bar's **Meeting** menu opens the call's screen under the meeting's
title and folder, with its summary template, and its people offered in Who's who as an invite's
are. The call's screen counts from 0:00, as for any call. It's there for any
meeting Oatcake recorded, however long ago; a meeting imported from a file or from Granola or
Quill hasn't a call to carry on, and doesn't offer it (an audio or video file imported before
this came along doesn't say so in its `meeting.json`, so it still offers it). It can't be chosen
while another call is being recorded, or while a part carried on before hasn't been saved yet:
the parts go into the meeting in the order they were recorded.

This part is recorded, transcribed and checked in [Who's who](#3-review-whos-who) like any call
(or [saved without it](#saving-without-whos-who)), and on its own: the people named before are
recognised by their fingerprints, and Who's who is only for this part's voices. Its unnamed
voices carry on from the meeting's, so a meeting with a "Voice 2" has a "Voice 3" next. Then it's
added to the end of the meeting, wherever it is by then and under whatever it's called:

- **Transcript**: a line saying when it carried on, `*Carried on at 15:10.*` (with the day, as in
  `*Carried on at 09:00 on Wednesday, 11 November 2026.*`, when it isn't the day the meeting
  started), then this part's lines. Their times carry on from where the meeting ended: after a
  35-minute meeting, the first thing said is at `[35:00]` or just after. The line is nobody's:
  search, Ask, the MCP server, chapters and the summary's times pass over it.
- **Notes**: those typed during this part are added to `notes.md` on the same clock.
- **`meeting.json`**: its new people are added, it ends when this part did, and the part is listed
  in `carriedOn` (see [Parts carried on](meetings-folder.md#parts-carried-on)).
- **Summary**: the summary that's there stays as it is. This part's is written from its own lines,
  with the summary before it to say what moved on rather than repeat it, and goes below it under
  `## Carried on at 15:10`, its own headings one level down, above **Your notes** (which gains the
  notes from this part). The summary before it is the first part's and the sections of the parts
  carried on before this one, found by their headings, as a part that added nothing has none; a
  section under a heading this part shares with another (they carried on in the same minute) isn't
  given, as nothing says whose it is. A point of it that says nothing a point of the summary before
  it didn't (every word of it but the common ones is in that point) is left out, with a heading left
  with nothing under it: given a part with next to nothing in it, a model copies the summary it was
  given. A part that adds nothing gets no section, as one nobody spoke in doesn't, and the model is
  asked to say "Nothing new" for one; its to-dos still go in. If it can't be written (a reply with
  nothing in it included), the meeting says so with **Try again**, which writes only this part's
  section, and a section it had stays as it was. **Dismiss** puts it aside, and a part carried on
  after it that was waiting has its summary written. A part whose summary hasn't been written when
  Oatcake quits, crashes or is updated (it was waiting, being written, or couldn't be written) has it
  written, with its to-dos, the next time Oatcake opens, unless its meeting has been deleted or moved
  to the Trash; which parts are still to have theirs is kept in `carried-on.json` in Oatcake's data
  folder. A part that has its section already isn't written again. A meeting with no summary yet (one saved with **Save the
  transcript only**, say) gets one of the whole meeting instead, once this part is saved from
  Who's who; saved by itself with **Save the transcript only**, it gets none, as any call does.
- **To-dos**: the model is given the meeting's to-dos so as not to list them again, and this
  part's go below them; those there stay exactly as they are, ticks and edits included. With
  [Add my to-dos to Reminders](settings.md#to-dos) on, only the new ones go.
- **Chapters**: this part's are added to the meeting's, when the part runs ten minutes or more.
- **Script or Shortcut**: one set to run [when a meeting is saved](settings.md#when-a-meeting-is-saved)
  runs again with the meeting's folder once this part is in, its summary too if one is written.
- **Audio**: with [Keep call audio](settings.md#storage) on, this part's audio goes on the end of
  `audio.m4a`, where the transcript's times say it is. A meeting whose audio wasn't kept gets
  silence up to there, so the player and the times still agree. What's in `audio.m4a` already is
  copied as it is rather than made again, so it loses nothing however many parts follow, and adding
  a part takes as long as the part does, not the whole meeting. That needs an eighth to a fifth of
  a second between the end of the audio so far and the part, so a part starts no earlier than that
  (now and then the whole second after the one it would have started at), also when it's saved
  before the audio of the parts before it is in the folder: it starts after where that will end.
  The whole file is made again only when there isn't that room after all (a part an earlier
  version started too close), or `audio.m4a` isn't as Oatcake wrote it.

**Check who's who…** and **Update meeting** for a part saved without checking rename only that
part's lines, and a name that's in another part too is left as it is in the summary and to-dos.
**Rename People** renames across every part, and moves the fingerprints of each. **Regenerate
Summary** writes one summary of the whole meeting, in place of the parts' sections, and so does
[Regenerate Transcript…](#regenerate-the-transcript), which keeps the transcript in its parts. Throw the part
away instead of saving it and the meeting doesn't change. If the meeting has gone (to the Trash,
say) by the time the part is saved, it's saved as a meeting of its own in that folder.

## 5. Ask

Choose **Ask** at the right of the toolbar, on Home, a meeting or a folder's page, or press ⌘L: Ask opens in a column
down the right of the window, with the keyboard in its field at the bottom, and the page stays in
view beside it. From Home, ask across saved meetings without opening one first ("when did Jane Doe
first raise the launch date?"). Beside a meeting, Ask starts with that call alone, so you can ask
"what did we decide about hiring?" without naming the meeting. The model
gets the open call’s summary, to-dos, notes and transcript (or the closest parts of a long transcript).
If Ask looks through more than **This meeting** (see below) and the question reaches beyond the open
call, the model chooses up to four phrases to search other meetings for, and Oatcake gives it up
to five that match them best. A word few meetings have counts
for more than one most of them have, a meeting that says it more often counts for more, and a long
meeting needs to say it more often than a short one. Meetings in the same folder as the open call
count for more. From Home it searches the whole library without favouring a folder. Once
[search by meaning](models.md#search-by-meaning)'s model is on your Mac, every meeting the question
may draw on is placed by how close it is in meaning to the question as well as by those phrases'
words, so a meeting that talks about the same thing in other words can be read too, and one that
has the words still comes first when it's about the question as well. One found by its meaning
alone is given the part of its transcript nearest the question. A conversation's first question
from Home is then looked for by its own words, without the model choosing phrases first, so the
answer starts a few seconds sooner; a follow-up still has the model choose them, as its own words
often leave out what it's about. Each meeting read for that first question is given the part of
its transcript nearest the question, and with it the lines where one of the question's words is
said. The name a line starts with, saying who spoke, doesn't count, so naming someone who was on
the call doesn't bring in whatever they said first. Until the model is here, and during a call,
it's by the words alone. Search results
include summaries, to-dos and matching transcript lines, with an equal share of the room each
([Language model](models.md#language-model) says how much). Where a meeting doesn't fit its
share, its matching lines and open to-dos come first, then its done to-dos, and its summary is
cut to what's left, after a whole line. (For a first question from Home, the part nearest the
question comes first, and the lines that say one of its words share what's left with the
summary.) After the meetings come your notes on the people in the
meetings it reads (not your own) and on anyone the question names in full, from their files in the
`People` folder (see [People](#people)): within a fifth of the room other meetings have (1,200 to
2,000 tokens), split equally between them and each cut after a whole line. A file with only its
heading adds nothing, and an answer that draws on one says it's from your notes. Ask during a call
isn't given them. The model never opens a file or runs
anything itself. Answers link to the meetings they
draw on, and a time in an answer opens the transcript at that moment, on another meeting if that's
where it is. The line it goes to is marked with a tint, and the time's chip in the answer is filled
in, until you click another or start a new chat. The links in the conversation follow a meeting
that's renamed or moved, or whose folder is; one to a meeting that isn't in your Meetings folder any
more (it went to the Trash, say) says so. An answer is one piece of
text: select any stretch of it, or all of it, and copy. Web links in an answer are shown as text,
not made clickable. Follow-ups continue the same conversation as you move between Home and meetings.
A question that couldn't be answered says why, with **Try again**, which asks it again where it is,
about the same meetings or call and with your settings as they are now, and **Open Settings**.
Choose **New chat** to start over. **Stop** ends an answer early. The toggle at the top right of
the column, ⌘L or Escape closes it; the conversation is still there when you open it again. It
shows on Home, beside a meeting or a folder's page and on [a call's screen](#ask-during-a-call); drag its edge to
make it wider or narrower, and it keeps that width. The first question about a call takes
longest, while the model reads it; follow-ups about the same call are quicker. The model on your
Mac writes for one thing at a time: a question asked while it's writing something else (a
summary, say) waits for that to finish, ahead of anything else waiting, and says so (**Waiting for
the language model, which is writing the summary of “Weekly sync”**).

**What Ask looks through.** The menu under Ask's title says which meetings a question may draw
on: **This meeting** (only the meeting you have open), one folder (**Folder: Clients**), one
[category](#categories) (**Category: Acme**), **All
meetings** or one person (**Person: Jane Doe**). A conversation starts on **This meeting** beside
a meeting, on the folder on a folder's page and on **All meetings** from Home, and **New chat**
starts again the same way. A folder
takes in the folders inside it. A person's meetings are the ones that list them as a participant,
whatever the capitals. The meeting you have open is read first whichever you choose; from Home,
only the folder's, the category's or the person's meetings are searched. The folder offered is the open meeting's,
or from Home the one the meeting list last showed. The category offered is the open meeting's, if
it has one, or from Home the first twelve your meetings have, A to Z. The people offered are the others in the open
meeting, or from Home the twelve people in the most meetings; a voice nobody named isn't one of
them. The choice lasts for the conversation, as you move between meetings; going to Home with
**This meeting** chosen changes it
to **All meetings**, as there's no meeting open to read. If nothing is saved in the folder, in the
category or with the person, a question from Home is told so without the model being asked; one about an open
meeting is answered from that meeting alone.

**Saved questions.** A question you ask often can be kept under a name in
[Settings › Summaries](settings.md#summaries). Pick one from the bookmark button on the Ask field
at any time, from **Edit › Ask a Saved Question** (which opens Ask's column to show the answer), or
from a new chat, where yours are listed by name above Oatcake's own suggestions. Picking one asks
it straight away, about the meeting that's open, the call being recorded, or from Home or a folder's page.
**Edit Saved Questions…** in the bookmark's menu opens Settings on them.

### Ask during a call

On the call's screen, **Ask** at the right of the toolbar (or ⌘L, **Edit › Ask About This Call**)
opens the same column, headed **This call**. A question there is answered from what the live
transcript has heard so far and your notes for the call, prep notes included, and nothing else:
not the other meetings, and the model still never opens a file or runs anything. The call is read
as it is when you ask; a line said while the answer is being written is in the next one. Your lines
are put down to you (or to "someone in the room" when
[several people are on the microphone](#several-people-on-the-microphone)), and the call's to the
names they have, or to "someone on the call", never the made-up names the pane shows. A call too
long to give whole is cut to the latest of the parts nearest the question, or else to its latest
lines.

Answers cite the time into the call, as the call's screen shows it. Clicking one marks that line in
the live transcript and scrolls to it, showing the transcript if it was hidden. A note's time is
cited the same way, and a prep note is said to be from the notes. Several times in one pair of
brackets are each a link, and words with them stay: "[02:05, notes]" still says it's a note.

Where the call's screen is narrower than about 700 points with Ask open, as in a small window, the
live transcript makes way, as the meeting list does beside a meeting: **Transcript** in the
toolbar is greyed out and says why, and the transcript comes back when Ask closes or the window
is wider. Until then, a time clicked in an answer has no transcript to show it in.

The model isn't loaded when a call starts, only at the first question, so a call nobody asks about
takes no more memory. That first answer waits while it loads, and says so (**Loading the language
model**, with a line saying later ones are quicker). It's loaded with room for about an hour of
talk, so it isn't loaded again as the call goes on, and the summary of a call that long uses it as
it is. If the model isn't there yet, the question waits for its download (a call starts it when the
model is missing) and shows how far it has got. With nothing heard yet and no notes, Ask says so without
loading the model. With the live transcript turned off, Ask reads only your notes, and says so.

Ending the call doesn't stop an answer: it's finished from what was asked, while the call is
transcribed. The conversation stays in Ask's column, like any other, until you start a new chat or
quit; once the call is saved, its times open the meeting's transcript instead. A conversation
started during a call carries on as **All meetings**.
