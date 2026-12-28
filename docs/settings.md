# Settings

Open Settings with ⌘, or choose **Settings…** from Oatcake's menu bar icon. It opens in its own
window, with a pane for each part of Oatcake; changes apply as you make them. They're stored in
`~/Library/Application Support/Oatcake/config.json`, apart from connected calendars' names, colours
and private addresses (see [Calendars](#calendars)) and the voices on the [People](how-it-works.md#people) page, which
are in `voiceprints.json` beside it. If `config.json` can't be read, Oatcake starts
on its defaults, says so when it opens, and keeps the file beside it as `config.unreadable.json`.
The same goes for a setting in it that can't be read (a value of the wrong kind, or `null` where
there has to be one): that one is on its default, the others are as they were, and Oatcake says
which. A list keeps the items that can be read. A setting that isn't in the file is on its default
and says nothing. A `config.json` that can't be read at all (its permissions, say) can't be copied either.
Oatcake says so and leaves it as it is: a setting you change is used until you quit but isn't
saved, and a note says why each time. Put the file right, then quit Oatcake and open it again to
have your settings back; or move the file out of that folder, and the next change you make starts a new
one. If the file only becomes unreadable while Oatcake is open, changes are saved again as soon as
it can be read. A `voiceprints.json` that can't be
read at all is left as it is: saving a call whose voices are named stops and says so, and the call
waits under Who's who until it can be read. A
setting that works by notification says so when notifications are turned off for Oatcake in System
Settings, with **Open notification settings**.

## General

- **Your name** (to start with, the name of your account on this Mac): labels your microphone
  track in every transcript, and is who "Mine" means on the To-dos page.
- **Run in the background** (on to start with): closing the last window takes Oatcake out of the
  Dock and keeps it in the menu bar so it can still check for calls and send reminders. Turn it
  off to quit when the last window closes, once any recording or work has finished.
- **Microphone:** "Same as Mac" (to start with) follows System Settings › Sound; a chosen mic is
  used until it's unplugged, then the Mac's input until it's back. It can also be changed on the
  record screen and during the call (see [Record](how-it-works.md#1-record)).
- **Live transcript** (on to start with): shows what's being said beside your notes during the
  call (see [Live transcript](how-it-works.md#live-transcript)). Turned off,
  [Ask during a call](how-it-works.md#ask-during-a-call) reads only your notes.
- **Name voices during the call** (on to start with): names the people Oatcake knows by voice in
  the live transcript, and lets you click a line to say who said it. Turned off, the live
  transcript doesn't load the voice models: about 180 MB less memory during a call, and a little
  less CPU. It can only be changed while **Live transcript** is on.
- **Related meetings during the call** (on to start with): shows an earlier meeting at the top of
  your notes when what's being said matches it closely, at most one every two minutes (see
  [Related meetings during a call](how-it-works.md#related-meetings-during-a-call)). It matches
  the live transcript, so it can only be changed while **Live transcript** is on, and it needs
  [search by meaning](models.md#search-by-meaning)'s model: until that's on this Mac it can't be
  changed, and says how the model comes. The switch never downloads anything.
- **After a call:** wait for you to check who's who (the default; a call in which Oatcake already
  knows the other voices is saved straight away, see
  [When everyone is known](how-it-works.md#when-everyone-is-known)), or save each call once it's
  transcribed, with a summary or with the transcript only (see
  [Saving without Who's who](how-it-works.md#saving-without-whos-who)).
- **When a call starts:** **Do nothing**, **Offer to record** (to start with: a notification with
  **Start recording**), or **Record unless I say no** (a notification says recording starts in 10
  seconds, with **Don't record**, and the menu bar counts the seconds down, with **Don't Record**
  in its menu; during a calendar event you've ignored or left out, it only offers, and without
  notifications nothing is recorded, as the menu bar isn't always on screen to say no; a Focus
  or a shared screen can hold the notification back while a full-screen app hides the menu bar,
  and the call is still recorded: see [Security](security.md)). Settings saved
  while this was the **Offer to record when a call starts** switch keep what it said: on is the
  offer, off is nothing. See [Calls are noticed](how-it-works.md#calls-are-noticed).
- **Stop recording when the call ends** (on to start with): see
  [Calls are noticed](how-it-works.md#calls-are-noticed).
- **Recording notice:** the sentence that **Copy recording notice**, at the top of a call's screen
  (asked for there as the recording starts) and in the Recording menu, puts on the clipboard for the
  call's chat. Empty means Oatcake's own: "I'm recording this call so I can take notes. Tell me if
  you'd rather I didn't."

## Calendars

- **Add calendar…** connects a calendar. Give it a name and paste its private iCal address (Google
  Calendar › Settings › your calendar › Integrate calendar › “Secret address in iCal format”).
  Any other calendar that gives you an iCal (`.ics`) address starting `https://` or `webcal://`
  works the same way.
  In the Add or Edit dialog, click the colour dot to open the same swatch picker as on the People page.
  Repeat for each calendar. **Edit…** changes the name or colour, replaces the
  address if you paste a new one, or removes the calendar. Oatcake keeps any previously connected
  calendar. Private addresses are stored in `private.json`, readable only by your user account,
  and aren't shown again in Settings.

  Oatcake refreshes each calendar once an hour, or when you press ↻ next to Upcoming (⌘R). If one
  feed fails, it keeps that feed’s last fetched events and reports the problem beside that calendar
  in Settings (not connected to the internet, server not found, no secure connection, too slow to
  answer), and tries again a minute later, then after waits that double, up to the hour. A fetch is
  too slow if nothing comes for 30 seconds, or it hasn't finished after two minutes. A feed with
  more than 2,000 events from a day ago to two weeks ahead fails too, as having too many events to
  read: no calendar has that many, and a feed that does has gone wrong (a meeting set to repeat
  every minute, say). The other feeds continue to update.

  The sidebar shows one chronological list of timed events in progress or starting today or
  tomorrow, leaving out events you declined, and Home the first two of them ("No more calls today
  or tomorrow." when there are none). A private address only says which attendee is you while the
  calendar is still named after your email address, as a Google calendar is to start with: rename
  it there and the events you declined show again. The sidebar shows up to six. The coloured dots
  identify the source calendars; hover over the event to see their names. When the same invitation
  and start time appear on more than one feed, it gets one row with all its dots and one reminder.
  With no calendars connected, Home offers **Connect calendar** and the sidebar hides Upcoming.

  **Record a call** shows the matching calendars’ names and dots on the event's line, under its title. When you save
  the meeting, the dots appear in the meeting list. The meeting file keeps only
  local calendar IDs, not names or addresses. The dots reflect your current colours and disappear
  if you remove a calendar. Older meetings without calendar information don’t get a dot.

  On Home, **Join the call** opens the call link without recording. Clicking an event in the
  sidebar, or its **Record** on Home, opens Record a call for it, named after it, in the folder
  with the same name or path ("John & Jane 1:1" finds "John & Jane 1-1", "Product – Weekly sync" finds "Product ›
  Weekly sync"), or offering a new folder for a recurring event with none. **Join the call** opens
  its Meet, Zoom or Teams link (only links on those services' own domains count, so a look-alike
  address is never opened).
- **Add from this Mac…** adds calendars that are already in this Mac's Calendar app (from iCloud,
  Google, Exchange or any other account set up there) instead of by address. The first time,
  macOS asks whether Oatcake may have full access to your calendars; then tick the ones you want
  and choose **Add**. Each is named after the calendar and given a badge colour, which **Edit…**
  changes, and is removed there like any other. Their events are read from this Mac whenever its
  calendars change, as well as once an hour, and not kept in a file of their own. If access is
  turned off, Settings says so, with **Open Privacy & Security** to turn it back on (System
  Settings › Privacy & Security › Calendars). The same invitation on a private address and on
  this Mac's calendar shows once, with both dots. Oatcake never changes your calendars.
### Reminders

- **Remind me before calls** (on to start with): before each timed event, a notification with
  **Join and start recording**. The button opens the call link when the event has one,
  starts recording it (in the folder named like the event; a new folder for a recurring event
  without one, ":" and "/" becoming "-"), and brings Oatcake forward on the live notes. If the
  event has gone from your calendars since, the button says so and starts nothing. Clicking the
  notification itself opens Record a call for the event. macOS asks once whether Oatcake may send
  notifications; the packaged app asks for Alerts, so reminders stay up until dealt with.
- **Reminder** (while reminders are on): how long before each call it comes, from 1 minute to 1
  hour (5 minutes to start with). **Add reminder** adds another (5 minutes and 1 minute before,
  say), and − removes one.
  Each call is reminded once for each; if Oatcake opens when more than one of them has come, one
  reminder covers them. Which reminders have gone out is kept in `reminders.json` in Oatcake's
  data folder, so opening Oatcake again (an update does) doesn't remind again. A call you're
  already recording isn't reminded of: its sound would go into the recording. When Oatcake opens,
  a calendar that's due to be fetched again (one last fetched more than an hour ago, say) is
  fetched before any of its calls is reminded of, so a call moved or cancelled since isn't
  reminded at its old time; if that fetch fails (offline, say), its last fetched events are used.
- **Show my next call in the menu bar** (on to start with, with a calendar connected): Oatcake's
  oatcake with the time until it starts, and what's coming up in its menu (see
  [The menu bar](how-it-works.md#the-menu-bar)). Turning this off hides calendar details, not the
  icon while **Run in the background** is on. That setting controls whether reminders and call
  notices still work with the window closed.
### Events that aren’t calls

- **Leave out:** events whose titles start with one of these names, as whole words
  ("Focus time", "Out of office", "Working location" and "Task" to begin with; "Task" doesn't leave
  out "Taskforce sync"), or that have "Oatcake ignore" anywhere in the title, are left out of
  Upcoming, the menu bar and reminders. Separate them with commas; capitals don't matter. iCal
  doesn't say which events are Google's focus-time or out-of-office blocks, so a block renamed to
  something else still appears, and a call whose title starts with one of those names doesn't.
- **Ignored events:** a call you can't rename (someone else's recurring meeting) can be ignored on
  its own: right-click it in Upcoming, or its card under **Next calls** on Home, for **Ignore This Event**, or for a recurring one **Ignore
  This One** or **Ignore This and Following Events**. That's kept in `config.json`, nothing changes
  in your calendar, and **Stop ignoring** here brings one back (the list shows once there are
  some). An occurrence its organiser moves shows again (its ID includes its start), and so does the
  rest of a series changed with Google's "this and following events" (that gives it a new UID).
  If you open a recurring call with the same title as a series you ignored, but it isn't that
  series (the calendar may have replaced it), **Record a call** says so. Nothing is ignored unless
  you choose **Ignore this and following events** there, which ignores the new series and takes you
  back to where you were. **Dismiss** hides the message for the new series without ignoring it.
  Oatcake forgets that once you stop ignoring the old series, or ignore the new one, so the message
  can show again later.

## People

The people themselves are on the
[People](how-it-works.md#people) page in the main window, where a voice Oatcake recognises is
renamed, merged or forgotten, someone's colour is chosen and an email address is added, changed
or removed.

- **Show photos and profiles from Gravatar** (on to start with): shows a person's photo in place
  of the coloured circle and initial, everywhere their avatar is drawn, and their public profile
  (name, job title and company, location, bio and verified accounts) on their page, when they have
  an email address and a [Gravatar](https://gravatar.com). Everyone with an address is looked up:
  the people Oatcake recognises by voice who have one, and the people invited to the calls under
  Upcoming and to those of the last day, you among them when an invite lists you by your name. An
  invite that only has someone's address calls them by the name on their profile. Someone Oatcake
  recognises by voice is shown from the address saved with their voice, whatever an invite lists
  under their name. When invites list two different addresses under the name of someone else,
  nobody of that name is shown a photo or a profile, as Oatcake can't tell whose each is. For each,
  Oatcake asks Gravatar for the photo and the profile, sending a scrambled form (SHA-256) of the
  address; Gravatar also sees this Mac's internet address and when it asked. Nothing from your
  calls is sent. Photos are kept on this Mac and asked about again every 30 days, profiles every
  7, and "none" for 30, so the same address isn't asked about each time. Turned off, nothing is
  sent and what was fetched is deleted. A copy updated from a version that had this off to start
  with has it switched on once; turned off after that, it stays off. [Security](security.md) says
  exactly what's sent and kept. Copied and shared text never includes a photo or a profile.
- **People:** **Show People** opens that page.

## Models

- **Speech to text:** Parakeet English (to start with); Bark English, which leaves out "um", false
  starts and repeated words; Parakeet for 25 European languages; SenseVoice for Chinese, Cantonese,
  Japanese, Korean and English; or Nemotron for Arabic or Hindi (`SpeechModels.asr`). With
  Nemotron chosen, **Language** under the list says which of the two your calls are in
  (`asrLanguage`, Arabic to start with): it writes every call in that language until you change
  it, and doesn't work out the language by itself. A model you haven't used yet downloads
  before the next call is transcribed. [Regenerate Transcript…](how-it-works.md#regenerate-the-transcript)
  transcribes one saved meeting again with a model picked there, and leaves this setting alone. Under the choices, whether the chosen one is on this Mac
  and the room it takes: **Download now** fetches it straight away rather than during your first
  call (**Try again** after one failed, with the reason under it: a proxy that stopped it is named
  as one), and **Stop** stops it. A call that starts meanwhile waits for it, and while a call is
  fetching it the row says so. See [Speech models](models.md#speech-models).
- **Language model:** what writes summaries, to-dos and drafts for sharing, suggests names and answers questions.
  Qwen3.6 35B-A3B or Qwen3.5 4B, which Oatcake downloads and runs on this Mac (the one that suits
  its memory is chosen to start with, and marked "recommended for this Mac"; one this Mac has too
  little memory for says so), Qwen4 35B-A3B for high-end Macs or Google's Gemma 4 26B-A4B or 12B, to choose instead, Qwen3 8B or 4B
  (marked "older model": kept for those who chose them), or a model server of your own: Ollama, LM Studio or another with the same
  chat API: **Endpoint** is its address (`http://localhost:11434/v1` for Ollama) and **Model** the
  model's name there. Its address has to be this Mac, a machine on
  your network or a private IP address, and no key is sent to it. It's sent what the model reads
  from your calls: transcripts, summaries, to-dos and your notes. The line under the choices says
  so while it's chosen; with one of Oatcake's models it says nothing from your calls is sent
  anywhere (see [Security](security.md)). **Context**, for a server of your
  own, is how many tokens it's set to hold (Ollama's `num_ctx`, llama.cpp's `-c`): Oatcake sends no
  more than that at once, splitting a long call into parts if it has to. It doesn't change the
  server's setting, so match it to the server. Empty means 32,768, and Oatcake needs at least
  16,384. Under the list of models, whether the chosen one is on this Mac (or a server's details),
  and **Check it works**: **Download now** fetches the
  chosen model straight away rather than at your first call (**Try again** after one failed, with
  the reason under it), **Stop** stops a download, **Remove…**
  deletes it (or **Remove partial download…**), each asking first, and **Test** asks it for one word
  (waiting its turn, and saying so, while a summary or another job has the model: its two minutes,
  and the time it reports, start when its turn comes).
  When Oatcake has no copy of its own and Ollama has the identical file, the row says **Using
  Ollama's copy** of the model and shows the file's full path, rather than offering a download;
  **Checking the copy in Ollama…** shows while Oatcake reads the file to make sure it's identical
  (see [Reusing an Ollama model](models.md#language-model)). A model on a
  server of your own that reasons first can still be reasoning when the test's room for that word
  runs out: it answered, so that's a pass too. Choosing one of Oatcake's models sets the
  reasoning switches in Settings › Summaries and To-dos to what suits it, and a note under the
  chosen model says which changed; choosing a server of your own leaves them as they are. See
  [Language model](models.md#language-model).
- **Search by meaning:** whether its model (EmbeddingGemma 2, 0.3 GB) is on this Mac, with its
  download (**Stop**, **Download now** or **Try again**), and then how far it has got reading your
  meetings (**Reading your meetings**, with how many of how many), how many it has read, **Waiting
  for the call to end** during a call, or why it couldn't read them. There's nothing to choose:
  it downloads by itself once Oatcake's own language model is here. With a server of your own it
  says Ask and search find meetings by their words. See
  [Search by meaning](models.md#search-by-meaning).

(Earlier versions had speech to text in a pane of its own, Transcription.)

## Summaries

One section for each thing the model writes, each with its instructions and its reasoning switch
side by side (the to-dos' are in [To-dos](#to-dos), and work the same way). Instructions show as
Oatcake's own or yours; **Edit…** opens them below (saved as you type), and **Restore default…**
there brings Oatcake's own back. **Reasoning** is whether the model thinks a task through before
it replies: slower, and not always better. Choosing one of Oatcake's models in Settings › Models
sets the switches to what suited it in Oatcake's tests:
all off for Qwen3.5 and Qwen3.6, which Oatcake chooses from to start with, and for Gemma 4 (they
took minutes longer and wrote no better summaries with it on), on for Qwen4 for summaries, to-dos and
drafts for sharing, and on for Qwen3 except for to-dos (see
the notes on each task below, and [Language model](models.md#language-model)). Choosing a server
of your own keeps the switches as they were. With a server of yours they're shown but can't be
changed, as it decides for itself, until you choose the **Reasoning switch** it takes in Settings
› Models: **Ollama** (its `reasoning_effort`: `medium` to reason, `none` not to) or **llama.cpp**
(the `enable_thinking` that Qwen's and Gemma 4's chat templates read, as Oatcake's own server
uses). Then each switch is sent with its task's requests. A model that can't turn reasoning off
(GPT-OSS on Ollama) keeps its lowest level; one on Ollama that can't reason at all is asked again
without the switch.
**Leave it to the server**, the default, sends nothing about reasoning.

- **Jargon:** names, products and acronyms, separated by commas. The model is told to spell them
  as written, in summaries, to-dos, drafts, name suggestions, briefs and Ask's answers.
  Transcripts made from now on spell them that way too, the live one included, with any of the
  Parakeet models or Bark: where the speech model wrote something that looks like a term
  ("Gravitor", "a kismet"), a second, small model listens to that moment again and the term is
  written if it fits the sound better. That model is about 100 MB, downloaded the first time
  there's jargon to listen for. Three things to know:
  - A term that sounds like an everyday word takes that word's place: with "Automattic" listed,
    someone saying "automatic" is written "Automattic". Take a term off the list if it does more
    harm than good.
  - Terms shorter than three letters are left to the language model, and SenseVoice's and
    Nemotron's transcripts keep what they heard.
  - Meetings already saved aren't changed.

  [Jargon in the transcript](models.md#jargon-in-the-transcript) has how it was measured.
- **Summary:** what the model is told to write once it has read the transcript. Change the
  headings, the level of detail or the language to suit you. Oatcake's own are the same for every
  model but Qwen4, which is asked for the main topics, at most about eight, with one short sentence
  a bullet: asked to cover every topic, it wrote 24–26 headings for a 35-minute call (see
  [Language model](models.md#language-model)). Until you change them, the ones shown are those
  for the model chosen in Settings › Models. To-dos are collected separately and
  aren't affected. Whatever these say, each point is asked for with
  [the time it rests on](how-it-works.md#4-save), and your notes are added at the end under
  **Your notes**: the same goes for a template. With Qwen3, reasoning starts on: decisions went to the right person more
  reliably with it. [Change Summary…](how-it-works.md#change-a-summary-by-asking) follows this
  reasoning switch too, but not these instructions: it keeps the summary's own headings and style.
- **Chapters** (on to start with): with each summary, the model is asked for the call's
  [chapters](how-it-works.md#4-save), its main topics and the time each starts, shown above the
  transcript and along the player's slider. They go by the summary's reasoning switch. Turned off,
  none are asked for when a summary is written, regenerated or carried on, and a meeting's chapters
  aren't shown; each meeting's `chapters.md` is left as it is, so turning it back on brings them
  back. Collect to-dos has no say in chapters.
- **Tags** (on to start with): a meeting's [tags](how-it-works.md#tags), under its title, and with
  each summary written or regenerated, up to three tags the model suggests for the meeting, for you
  to add or dismiss. The suggestions go by the summary's reasoning switch. Turned off, no meeting
  shows its Tags row, the sidebar has no Tags section and none are suggested; the tags and suggestions in each meeting's
  `meeting.json` are left as they are, so turning it back on brings them back. `tag:` typed in
  search still finds the meetings tagged, and [other apps](#other-apps-local-mcp-server) are still
  given each meeting's tags. A meeting's [category](how-it-works.md#categories) doesn't go by this
  switch: its row is always under the title.
- **Include times when copying or sharing** (on to start with): what **Copy Summary** and
  **Share** give, a meeting dragged into another app as text, and text selected in a summary and
  copied or dragged out keep each point's time in the call, and each to-do's. Turned off, they're
  left out, with what only held them (brackets with nothing else in them, a dash before one, the
  space or separator after one that opens a line), so the summary is ready to paste into a post or
  a mail for people who weren't on the call. Words stay, even one that only pointed at a time
  ("at" in a line you wrote yourself). The summary in Oatcake still shows them, to click, and
  `summary.md` keeps them. A time in code stays, and Copy and Share on the other tabs are as they
  were: the transcript and your notes keep their times, and a
  [draft for sharing](how-it-works.md#draft-for-sharing) is written from the summary without them.
- **Summary templates:** other summary instructions, each with a name, for the meetings that need a
  different summary (a one-to-one you lead, one with your own lead, a team meeting). **Add
  template** starts one as a copy of the summary instructions; change its name and instructions in
  place, or **Delete…** it. Pick one on [Record a call](how-it-works.md#1-record) or change it from
  [Regenerate Summary](how-it-works.md#regenerate-and-summary-templates). The meeting
  keeps the choice without changing your standard summary instructions.
  A meeting keeps its template by name: once that template is renamed or deleted, the meeting is
  back on the summary instructions, until a template is given that name again. A new name is saved
  when you press Return, leave the field, switch pane or close Settings. A template with no
  instructions means the summary instructions. The summary starts at the model's
  first `## ` heading: anything written before it is left out.
- **Draft for sharing:** what the model is told when it writes a meeting's
  [draft for sharing](how-it-works.md#draft-for-sharing) from its summary and to-dos. Oatcake's
  own ask for an update for people who weren't there: decisions and next steps first, short
  bullet points, nothing the notes don't say. Reasoning starts as it does for summaries (not
  measured for drafts).
- **Saved questions:** questions you ask often, each with a name, for [Ask](how-it-works.md#5-ask):
  what you ask after every one-to-one, say. **Add question** starts an empty one called "New
  question"; change its name and wording in place, or **Delete…** it. Names follow the summary
  templates' rules: not blank, no two the same, and saved when you press Return, leave the field,
  switch pane or close Settings. Ask offers the ones that have both a name and a question: from
  the bookmark button on its field, from **Edit › Ask a Saved Question**, and in a new chat above
  Oatcake's own suggestions.
- **Reasoning for name suggestions and Ask:** with Qwen3 both start on: names were made up less
  often, and answers kept to the question. With Qwen3.5 4B and reasoning off, voices are left for
  you to name rather than given a suggested name. A brief on Record a call goes by Ask's switch.

## To-dos

- **Collect to-dos** (on to start with). Turned off, no to-dos are asked for when a summary is
  written, and the To-dos page (the sidebar's row and Home's column), each meeting's checklist,
  Regenerate to-dos and the to-do settings (**Add my to-dos to Reminders** among them, which
  keeps its setting but sends nothing) are hidden; Copy, Share, search, Ask, a brief on Record a
  call, related meetings during a call and [other apps](#other-apps-local-mcp-server) leave to-dos
  out. Each meeting's `todo.md` is left as it is, so turning it back on brings them back. The summary still doesn't
  list action items (Summary instructions say so), so with this off they aren't kept anywhere
  unless you change those instructions.
- **Add my to-dos to Reminders** (off to start with): the to-dos that are yours (owned by your
  name, or your first name, as **Mine** on the To-dos page) from each call saved while it's on go
  to a list in the Reminders app, through macOS's own store (EventKit). Each reminder is the task,
  with its due date when the to-do has one (a day, with no time) and, in its notes, the meeting's
  name and day and when in the call it was agreed; a due date that isn't a day ("ASAP") goes in
  the notes. Turning it on asks macOS for access to Reminders the first time, and picks Reminders'
  default list; **List** chooses another. It's one way: ticking a reminder off in Reminders
  doesn't tick the to-do in Oatcake, or the other way round, and editing a to-do in Oatcake
  doesn't change its reminder.
  - **When:** the first time a meeting's to-dos are written, which is as its summary is written
    after the save (or, if they couldn't be written then, when they're
    regenerated: none are sent before that, even when a long call's to-dos were written in part). A part [carried on](how-it-works.md#carry-on-recording) later sends only its new
    to-dos, as its section of the summary is written. Writing them again never sends them again:
    not **Write summary**, not **Regenerate to-dos**, not after a relaunch. Meetings saved before
    it was turned on aren't sent, and nor are to-dos added by hand or by another app. Which
    meetings are still to send is kept in `todo-reminders.json` in Oatcake's data folder, not the
    Meetings folder, which may be synced to another Mac that could send them again. A meeting
    whose to-dos still haven't been written 30 days after it was saved is dropped from it, and its
    to-dos don't go. If `todo-reminders.json` can't be read, it's left as it is rather than
    started afresh: meetings saved meanwhile aren't noted in it, and to-dos written meanwhile
    don't go, which is said. Turning the switch off, or choosing another list, applies to to-dos written
    from then on, even for a call whose summary was already being written.
  - **When it can't:** if Oatcake isn't allowed to use Reminders (refused when asked, or taken
    away later in System Settings › Privacy & Security › Reminders), or the chosen list has been
    deleted, Settings says so beside the switch, and a meeting's to-dos that couldn't be added are
    named in a note in the window. They aren't tried again; the meeting itself is saved as usual.
  - **Where they go:** Reminders usually keeps its lists in your iCloud account, so to-dos added
    there leave this Mac that way and show on your other devices. Settings says so under the
    switch. A list **On My Mac** stays on this Mac.
- **To-do instructions** (while to-dos are collected): what the model is told counts as a to-do.
  Oatcake's own keep it to what somebody said they'd do after the call, and leave out what was only
  discussed, what was asked and not taken on, what was done during the call, and small talk. Make
  it stricter or looser, or keep it to your own action items. The shape of each to-do (task,
  owner, due date, time) isn't part of it. **Edit…**, **Restore default…** and **Reasoning** work
  as they do in [Summaries](#summaries). Reasoning starts off with every model but Qwen4: with Qwen3, to-dos
  lost detail with it.

(Earlier versions had Collect to-dos in General, and the to-do instructions in Summaries.)

## Storage

- **Meetings folder:** where meetings are saved; **Choose…** picks another. Choosing another folder
  doesn't move anything: meetings already in the old one stay where they are. If the folder isn't
  there (moved or renamed in Finder, or on a drive that isn't plugged in), it says so here; see
  [Where it is](meetings-folder.md#where-it-is).
- **Keep call audio after saving** (off to start with): audio is deleted once a meeting is saved.
  When on, the call's audio (both sides, mixed) is saved in the meeting's folder as `audio.m4a`,
  and a part [carried on](how-it-works.md#carry-on-recording) later goes on its end.
  A meeting's kept audio is what [Regenerate Transcript…](how-it-works.md#regenerate-the-transcript)
  transcribes again; a meeting saved with this off can't have its transcript regenerated.
  If it can't be written there, Oatcake says why and tries again after the next save or launch. A
  meeting deleted before its audio was written sends that audio to the Trash the next time Oatcake
  opens; put back with **Undo** before then, it has its audio written into it.

### When a meeting is saved

**Run** (**Nothing** to start with) runs a script or a Shortcut of yours for each meeting saved
from then on, for what Oatcake doesn't do itself: copying the meeting into your notes app, say, or
sending it on. Oatcake itself doesn't send the meeting anywhere; what you run can, as your choice.

- **A script:** **Choose…** picks the file: a program, or a script whose first line says what runs
  it (`#!/bin/zsh`, `#!/usr/bin/env python3`), that's executable (`chmod +x` makes it so). It runs
  in the meeting's folder and is given the folder's full path as its one argument (`$1`), so
  `cat summary.md` and `"$1/summary.md"` both read the summary. It gets the environment Oatcake was
  started with, as Oatcake's helpers do, whose `PATH` is usually macOS's short one for apps
  (`/usr/bin:/bin:/usr/sbin:/sbin`): name other programs by their full path, or set `PATH` in the
  script. Nothing is sent to its input. Settings says when the chosen file isn't there any more,
  is a folder or isn't executable.
- **A Shortcut:** chosen from the Shortcuts on this Mac, as `shortcuts list` gives them. Oatcake
  runs `/usr/bin/shortcuts run "<name>" --input-path "<the meeting's folder>"`, so the Shortcut's
  input is the meeting's folder: **Get Contents of Folder**, or **Get File from Folder** with
  `summary.md`, reaches its files. A Shortcut chosen that has since been renamed or deleted is
  said, and isn't swapped for another.

[The Meetings folder](meetings-folder.md#a-meetings-files) says which files the folder holds, and
when, and the format of each.

- **When:** once for each meeting, and for each part [carried on](how-it-works.md#carry-on-recording)
  later, when it's ready: as its summary and to-dos are first written
  after the save, so they're there to read, or straight after the save for a call saved with
  **Save the transcript only** (General › After a call), which has no summary to come. A
  recording imported from a file is saved like a call, so it runs for those too. If the summary
  couldn't be written, it waits until **Write summary** writes it; for a part's section below
  the meeting's summary, **Try again** or the next time Oatcake opens (a part of a meeting with
  no summary yet gets one of the whole meeting, and runs it once with the meeting). It doesn't
  run again when the summary or to-dos are written again (**Write summary** on an emptied
  summary, **Regenerate**, **Change Summary…**), when the voices of a meeting saved without
  checking who's who are named later, or after a relaunch; nor for meetings saved before it was
  set, meetings imported from Granola or Quill, or a meeting whose summary still hasn't been
  written 30 days after its save.
  Which meetings are still to run is kept in `after-save.json` in Oatcake's data folder, not the
  Meetings folder, which may be synced to another Mac that could run it again. What's set when the
  meeting's turn comes is what runs: turned to **Nothing** before then, nothing runs for that
  meeting, even once it's set again. Meetings take turns, in the order they're ready, and each is
  found where it is when its turn comes, so one renamed or moved meanwhile still runs. One still
  waiting its turn when Oatcake quits, crashes or is updated runs after it next opens (once, however
  many parts of the meeting were waiting); one that has been deleted or moved to the Trash by then
  doesn't. Quitting while one is running or waiting asks first.
- **How long, and what it printed:** it's stopped if it's still going after 5 minutes, with
  anything it started that's still running (asked to stop, then made to 5 seconds later), though
  not something that has gone off on its own, such as a daemon. What it prints, its errors too, goes in
  `~/Library/Application Support/Oatcake/after-save.log`, between a line saying what ran, when and
  for which meeting, and one saying how it ended. Only your user account can read the file, and it
  starts afresh once it's over 1 MB.
- **When it fails:** a script that isn't there any more or isn't executable, and a script or
  Shortcut that can't be started, exits with anything but 0 or is stopped, is named in a note in
  the window, with the last line it printed. The meeting itself is saved as usual, and it isn't
  tried again. If `after-save.json` can't be read, it's left as it is rather than started afresh:
  meetings saved meanwhile aren't noted in it, and one that's ready meanwhile says what's set
  didn't run, and why.
- **What a script can do:** a script Oatcake runs can use the permissions you've given Oatcake:
  the microphone and system audio, and your calendars, reminders and folders such as Documents
  once you've let Oatcake use them. Its path is kept in `config.json`, which any program running
  as you can change. Settings says so under the choice: choose only a script you trust. See
  [Security](security.md).

### Import

- **Import a recording:** **Import…** picks an audio or video file recorded somewhere else. It's
  transcribed like a call and its voices are named in Who's who; the file itself isn't changed or
  moved (see [Importing](importing.md#an-audio-or-video-file)). File › **Import Recording…** does
  the same.
- **Import from Granola** and **Import from Quill:** **Import…** picks an export (see
  [Importing](importing.md)). One import runs at a time.

### Other apps (local MCP server)

Turn on **Let other apps read my meetings** to let an app that supports the Model Context Protocol
(MCP), such as Claude Code or Claude Desktop, browse and search the current Meetings folder, read
saved meetings' summaries, transcripts, notes and to-dos, and list open and completed to-dos. It's
off to start with, and it only reads: drafts for sharing, recordings and settings aren't offered.
A summary is given without its **Your notes** section, since the notes are given as themselves.
The app sees four tools: `browse_meetings`, `search_meetings`, `read_meeting` and `list_todos`.
With [Collect to-dos](#to-dos) off, to-dos are left out of what it reads and finds, and
`list_todos` says they're turned off. [The Meetings folder](meetings-folder.md#reading-it) says
what's in each file it reads, and what it leaves out.

While it's on, Settings shows what to add to the app's MCP settings: a server named `oatcake`
whose command is Oatcake's own program (`/Applications/Oatcake.app/Contents/MacOS/Oatcake` for an
installed copy) with the argument `--mcp`. An app that asks for the command and its arguments
separately takes those two. The app starts that server itself and talks to it over its standard
input and output, so it works whether or not Oatcake is open, and nothing listens on the network:
there's no port or password. The server checks this switch before everything it reads, so turning
it off stops apps reading at once.

Anything an app reads this way is in that app's hands: one that uses an online model may send it
to that service.

If the Meetings folder is moved or replaced outside Oatcake, apps can't read it until it's
approved again: check the folder in Storage and turn the switch off and on again, or choose the
intended folder there.

While reading is on, **Let other apps add to my meetings** lets the same apps add to them too. It's
a switch of its own, off to start with, and turning reading off turns it off as well. An app can
then tick a to-do off or untick it, add a to-do to a meeting or to your own list, add a line at
the end of a meeting's notes, and add points to the prep notes of a call that hasn't started or been
recorded yet. It can't change a transcript, and it can't delete or replace anything. The app sees five more
tools while it's on, and none of them while it's off: `tick_todo`, `add_todo`, `add_note`,
`list_upcoming_calls` and `add_prep_notes`. The server checks both switches before every change,
so turning this off stops apps adding at once; an app that was already running when you turned it
on sees the new tools once it's restarted. If turning either switch off can't be saved, Settings
says what apps can still do, with **Retry saving**.

What's said on a call reaches the app's model when it reads a meeting, so a sentence in a
transcript could steer that model into writing to your notes or to-dos. Settings says so beside
the switch. Turn it on for an app you'd trust with that, and check what it adds.

Each change goes through the same saving as the window's: the file is read as it is at that
moment and written back in one step, so a change never lands on top of one made meanwhile (see
[Changes from other apps](how-it-works.md#changes-from-other-apps)). A to-do is found by its text,
as `list_todos` gives it. When several in that list have the same text, none is ticked or unticked:
the app is told which they are (owner, due date and whether each is ticked), so it can ask you, and
calls `tick_todo` again with the `owner`. Two of one person's with the same text can only be told
apart in Oatcake, unless they're the same in every way and only one is still to be ticked. One added to your own list is yours unless it names someone, as on the
To-dos page, and with [Collect to-dos](#to-dos) off none can be added or ticked. A line added to
a meeting's notes has no time in the call. Upcoming calls are the ones Upcoming lists that haven't
started yet (through the end of tomorrow, without those you ignore), read from what Oatcake last
fetched from calendars connected by their private iCal address; calls on this Mac's own calendars
aren't offered, and the calendar's addresses aren't read. An app is given each call's title,
start, end and prep notes, not who's invited.

## Updates

- **Check now**, and what's new in a release that's waiting, with **Install and relaunch…**, which asks first as the sidebar's **Update…** does (or, for a
  copy that can't update itself, why, with the install line to copy where that helps).
- **Check for updates automatically** (on to start with): once a day. Nothing is installed until
  you choose to. See [Updates](updates.md).
