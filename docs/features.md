# Features

Everything Oatcake does today, with a link to where each is described. Planned work is in the
[issues](https://github.com/a8cteam51/oatcake/issues?q=is%3Aissue%20state%3Aopen%20label%3Aenhancement).

## Recording

- Records your microphone as you and everything the Mac plays (Zoom, Meet, Slack, a browser) as
  the other people, through a small helper app that only records for Oatcake. What Oatcake itself
  plays is left out on macOS 26 and later.
  [Record](how-it-works.md#1-record)
- Notes during the call, typed one point at a time into a field at the bottom of the call's
  screen and stacking up above it, each stamped with the time you started typing it and editable
  afterwards. [Record](how-it-works.md#1-record)
- Prep notes typed or pasted before the call, carried into its notes.
  [Record](how-it-works.md#1-record)
- The open to-dos from the latest earlier meeting in the same folder on the record screen, to tick
  off.
  [Record](how-it-works.md#1-record)
- A brief before a call, written when you ask for it on Home or the record screen: what was agreed
  last time and what's still open, from the summaries and to-dos of the earlier meetings of the
  call's own series (the same recurring calendar event, or else the same title; for a call with no
  event, the folder it goes in), with links to them. It's on the call's screen during the call.
  [Record](how-it-works.md#1-record)
- Live transcript beside your notes, transcribed on the Mac as the call goes.
  [Live transcript](how-it-works.md#live-transcript)
- Voices named in the live transcript: people Oatcake knows by voice, and anyone you name by
  clicking a line, followed for the rest of the call and carried into Who's who.
  [Live transcript](how-it-works.md#live-transcript)
- Related meetings during the call: an earlier meeting that what's being said matches closely, by
  its words and its meaning, shown at the top of the notes with the part that matches, one click
  from opening there. [Related meetings during a call](how-it-works.md#related-meetings-during-a-call)
- A sentence saying the call is being recorded, in your own words if you like, to copy into the
  call's chat, asked for on the call's screen as each recording starts until you copy it or
  dismiss it. [The menu bar](how-it-works.md#the-menu-bar), [General](settings.md#general)
- Microphone choice, following the Mac's or a chosen mic, changeable mid-call without a gap in the
  recording, beside a level for your microphone and one for the call.
  [Record](how-it-works.md#1-record)
- Warnings for a silent microphone, no call audio, or a recorder that stopped or never started, on
  the call's screen (one at a time, in a band above the field) and as notifications; what was
  recorded is kept, and a recording stops by itself before the disk is full. Who's who says when a
  second or more of a track couldn't be recorded. [Record](how-it-works.md#1-record)
- Your microphone and the call audio stay lined up through a change of microphone, a pause, the
  Mac sleeping, or headphones connecting. [Record](how-it-works.md#1-record)
- **Carry On Recording** in a saved meeting's menu, for a call that stopped and started again:
  the new part goes on the end of the meeting, its times carrying on from where it ended, after a
  line saying when it carried on, with its own summary below the first and its to-dos below the
  meeting's. [Carry on recording](how-it-works.md#carry-on-recording)
- **Pause** and **Resume** during a call, on its screen, in the Recording menu and in the menu
  bar: nothing is recorded or transcribed in between, the pause takes no time in the transcript,
  and a paused recording isn't stopped for being quiet. The Mac going to sleep pauses a recording
  too, and a notification with **Resume** says so when it wakes. [Record](how-it-works.md#1-record)
- An offer to record when a calling app or a browser starts using the microphone, or, if you
  choose it instead, a 10-second countdown to recording with **Don't record**, in a notification
  and in the menu bar (never during a calendar event you've ignored), and an automatic stop when
  the call ends, with **Keep recording** and **Stop now**.
  [Calls are noticed](how-it-works.md#calls-are-noticed)
- An option to keep call notices working after you close the window. Reopen or quit Oatcake from
  its menu bar icon. [The menu bar](how-it-works.md#the-menu-bar)
- The running time, **Pause Recording** and **Stop Recording…** in the menu bar, including over
  full-screen apps.
  [The menu bar](how-it-works.md#the-menu-bar)
- A recording carries on if Oatcake crashes, and is picked up if it opens again within ten minutes.
  [Security](security.md)
- **Several people are on this microphone**, on Record a call, during the call or in Who's who,
  for a meeting in a room with or without a call: the microphone's voices are told apart after the
  call instead of all being you, the call's echo on it is dropped, and Oatcake learns your voice
  the first time you pick it out.
  [Several people on the microphone](how-it-works.md#several-people-on-the-microphone)
- An audio or video file recorded somewhere else (a voice memo, a call from another app) imported
  as a recording: transcribed, split into voices and named in Who's who like a call, with nobody
  in it taken to be you. [Importing](importing.md#an-audio-or-video-file)

## Calendar

- Upcoming calls from private iCal feeds and this Mac's own calendars, in one list in the sidebar
  and the next two on Home, with a coloured dot for each source calendar. The names and dots are
  shown in Record a call, and the dots carry over to saved meetings. [Calendar settings](settings.md#calendars)
- Clicking a call under Upcoming in the sidebar, or its **Record** on Home, opens Record a call for
  it, in the folder named like it or a new one for a recurring meeting. [Calendar settings](settings.md#calendars)
- **Join the call** on Home opens a Meet, Zoom or Teams call without recording it.
  [Calendar settings](settings.md#calendars)
- Reminders before each call (5 minutes before, or several, from a minute to an hour before),
  whose button opens the call and starts recording.
  [Calendar settings](settings.md#calendars)
- Your next call in the menu bar, with what's coming up in its menu.
  [The menu bar](how-it-works.md#the-menu-bar)
- Events that aren't calls left out by their title ("Focus time", "Out of office"…) or by "Oatcake
  ignore" in the title. [Calendar settings](settings.md#calendars)
- One event, one occurrence, or a series from then on ignored from Upcoming's right-click menu,
  on Home or in the sidebar, and brought back from Settings. **Record a call** flags a possible
  replacement for an ignored series; you can ignore the new series or dismiss the message.
  [Calendar settings](settings.md#calendars)
- Private calendar addresses kept in a file only your account can read.
  [Security](security.md)

## Transcription and voices

- Transcription on the Mac's Neural Engine, in English, 25 European languages, Chinese,
  Cantonese, Japanese and Korean, or Arabic or Hindi, and an English model that leaves out "um",
  false starts and repeated words. [Process](how-it-works.md#2-process), [Speech models](models.md#speech-models)
- The chosen speech model downloaded before the first call, from Settings › Models, and a proxy
  that stops a download named as the reason. [Models settings](settings.md#models),
  [Downloading them](models.md#downloading-them)
- The call side split into voices, with your microphone's echo of the call dropped, and the
  microphone too when several people are on it.
  [Process](how-it-works.md#2-process)
- Voices recognised from earlier calls by their fingerprints, and names suggested from the
  conversation for the rest. [Process](how-it-works.md#2-process)
- Recordings transcribed in the background, one at a time: a notification when one is ready for
  Who's who, or couldn't be saved by itself, and Oatcake isn't in front, the Dock icon's badge counting those ready and any that
  failed, and **Try again** or **Discard…** for one that failed. [Process](how-it-works.md#2-process)
- Who's who: play each voice's clips, name it (or pick someone from the invite), merge voices,
  mark one as several people, or leave out one that isn't part of the call.
  [Review](how-it-works.md#3-review-whos-who)
- A call in which Oatcake already knows the other voices (named during the call, or recognised for
  sure) saved without stopping at Who's who. [When everyone is known](how-it-works.md#when-everyone-is-known)
- Saving straight after processing instead, with a summary or the transcript only, and naming the
  voices later. [Saving without Who's who](how-it-works.md#saving-without-whos-who)
- **Rename People…** for a saved meeting: put a wrong name right, name a "Voice 2", swap two
  names or make two speakers one. [Rename People](how-it-works.md#rename-people)
- A People page: everyone in your saved meetings, every voice Oatcake recognises and anyone with a
  file of notes, each a click from their notes, meetings and to-dos, with a voice renamed, merged
  or forgotten, its email address added or changed, and a colour chosen from there.
  [People](how-it-works.md#people)
- Notes on each person, in a Markdown file of theirs in a `People` folder in the Meetings folder
  (`People/Jane Smith.md`): read with their profile or edited on their page, or in any other
  editor, and given to Ask and to a call's brief. [The window](how-it-works.md#the-window),
  [The Meetings folder](meetings-folder.md#peoples-notes)
- **Find Duplicates…** on the People page: someone other than you listed under a first name alone
  and under their full name ("John" and "John Smith"), checked against their voices when Oatcake
  knows both, to merge under either name or to say they aren't the same person.
  [People](how-it-works.md#people)
- The email address a calendar invite has for someone, kept with their voice once you've confirmed
  it's them. [People](settings.md#people)
- Photos and public profiles from Gravatar for everyone with an email address, voices and invited
  people alike: the photo in place of the letter avatar, the profile on the person's page, and the
  profile's name for someone an invite only has the address of. On to start with; it sends a
  scrambled form of each address to Gravatar. [People](settings.md#people)

## Summaries and to-dos

- A summary and to-dos written by a language model on this Mac, steered by your notes, in the
  background after the meeting is saved. [Save](how-it-works.md#4-save),
  [Language model](models.md#language-model)
- Each point in a summary with the time it rests on: click it to go to that line of the
  transcript. A time that isn't a transcript line's is dropped. [Save](how-it-works.md#4-save)
- Your own notes shown as yours: copied word for word to the end of the summary under **Your
  notes**, apart from what the model wrote, and left out of what's copied, shared or drafted for
  other people. [Save](how-it-works.md#4-save)
- Your own summary instructions, to-do instructions and jargon. [Summaries](settings.md#summaries),
  [To-dos](settings.md#to-dos)
- Jargon spelled as you listed it in the transcript too, not only in what the language model
  writes: a second, small speech model listens again where a word looks like one of your terms.
  Not with SenseVoice or Nemotron.
  [Jargon in the transcript](models.md#jargon-in-the-transcript)
- Reasoning on or off for each task, for Oatcake's own models and for a server of your own once
  you've said which switch it takes (Ollama or llama.cpp). [Summaries](settings.md#summaries)
- Summary templates for different kinds of meeting, picked before recording or when regenerating.
  For calendar calls, Oatcake suggests the choice from the latest saved meeting of the call's series
  (the same recurring calendar event, or else the same title).
  [Regenerate and summary templates](how-it-works.md#regenerate-and-summary-templates)
- Regenerate the summary or the to-dos alone. [Regenerate and summary
  templates](how-it-works.md#regenerate-and-summary-templates)
- Regenerate a saved meeting's transcript from its kept audio, with the speech-to-text model you
  pick for it: voices are named from the transcript it replaces, and the summary, to-dos and draft
  are written again. [Regenerate the transcript](how-it-works.md#regenerate-the-transcript)
- Ask for one change to a summary ("shorter", "add the numbers we agreed"): the model makes it
  from the transcript and your notes and leaves the rest as it is, and ⌘Z puts the old summary
  back. [Change a summary by asking](how-it-works.md#change-a-summary-by-asking)
- A draft for sharing: the summary and to-dos written again for other people, with its own
  instructions and an editable draft of its own. [Draft for sharing](how-it-works.md#draft-for-sharing)
- **Write summary** to try again when one couldn't be written. [Save](how-it-works.md#4-save)
- They/them for everyone in summaries, to-dos, drafts and answers, rather than a he or she the
  model guessed from a name. [Save](how-it-works.md#4-save)
- To-dos with owners and due dates, ticked off in the meeting; a to-do's time opens the transcript
  there. [To-dos](how-it-works.md#to-dos)
- A To-dos page gathering every meeting's, by due date, folder or owner, with your own list
  besides, whose to-dos can be edited or deleted there. ⌘Z undoes a tick.
  [To-dos](how-it-works.md#to-dos)
- Your own to-dos added to a list in the Reminders app as each call is saved, with their due
  dates and the meeting's name. Off to start with, and one way: a tick in Reminders stays there.
  [To-dos](settings.md#to-dos)
- To-dos can be turned off altogether. [To-dos](settings.md#to-dos)
- Qwen3.6 35B-A3B or Qwen3.5 4B, by this Mac's memory (or Qwen4 35B-A3B on a Mac with 36 GB of
  memory or more, or Google's Gemma 4 26B-A4B or 12B, instead; Qwen3 8B and 4B are still there for
  those who chose them), downloaded and run by Oatcake, or a model server of your own on your Mac
  or network, sent as much at once as its context holds. Choosing a model sets the reasoning
  switches that suited it, and says which changed. Oatcake's own summary instructions ask Qwen4
  for a call's main topics, at most about eight, rather than every topic. If Ollama already has
  the exact GGUF, Oatcake can use it without downloading a second copy.
  [Language model](models.md#language-model)

## Meetings

- Home: your next two calls, each with **Record**, its brief and, on now or next, **Join the
  call**; your three latest meetings; your own open to-dos due soonest, to tick off or add to; and
  Ask across every meeting from the toolbar. [The window](how-it-works.md#the-window)
- A window laid out as Mail's: the sidebar, a folder's meetings and the meeting (or the folder's
  page), or the sidebar
  and one screen for Home, To-dos, People, recording and Who's who, with Ask in a column down the
  right when it's open. It narrows to about half a laptop's screen, the meeting list folding away
  for Ask, the sidebar making way for the meeting, and a call's live transcript for Ask during the
  call. [The window](how-it-works.md#the-window)
- A page for each person: your notes on them, the meetings they were in and the to-dos they own, a
  click away from their name in a meeting, on a to-do or on the People page, made from the Meetings
  folder, with their public Gravatar profile above them when Oatcake has their address.
  [The window](how-it-works.md#the-window)
- A page for each folder, beside its meetings: how many and when the first and last were, the
  people in the most of them and the to-dos still open from them, the folders inside it counted
  in, with Ask about the folder. [The window](how-it-works.md#the-window)
- Each meeting a folder of Markdown (`summary.md`, `todo.md`, `transcript.md`, `notes.md`) and
  `meeting.json` in a Meetings folder you choose, kept in step with Finder.
  [Save](how-it-works.md#4-save), [The Meetings folder](meetings-folder.md)
- A Meetings folder that isn't there (moved or renamed in Finder, or on a drive that isn't plugged
  in) said so in the window, with **Choose folder…** and **Look again**; calls are still recorded,
  and wait under Who's who until it's back. [Where it is](meetings-folder.md#where-it-is)
- Summary, Transcript and My notes tabs (and Draft where there's a draft for sharing), each to read
  laid out or to edit as Markdown. An edit never saves over a file that changed meanwhile (a
  summary arriving, another app): yours is kept beside it. Quitting asks first when work is under
  way or something you typed couldn't be saved.
  [Reading and editing](how-it-works.md#reading-and-editing)
- Chapters for a call of ten minutes or more: its topics with the time each starts, listed above
  the transcript to jump to, marked along the player's slider, and kept as `chapters.md`. They
  can be turned off. [Save](how-it-works.md#4-save),
  [Reading and editing](how-it-works.md#reading-and-editing), [Summaries](settings.md#summaries)
- Play and pause a saved call recording, and jump to a time from the slider or the transcript.
  [Listening to the recording](how-it-works.md#listening-to-the-recording)
- **Copy** and **Share**, formatted for documents and mail and as Markdown, with the summary's
  times in the call or without them. [Reading and editing](how-it-works.md#reading-and-editing),
  [Summaries](settings.md#summaries)
- Web links in a summary or draft show their whole address under the pointer, and ask before
  opening when their text isn't their address. [Reading and editing](how-it-works.md#reading-and-editing),
  [Security](security.md)
- Folders within folders, meetings dragged or moved between them, several at a time; rename, Show
  in Finder, Move to Trash and Undo to put back. A meeting dragged out of Oatcake is its folder, or
  its summary as text. [Organising meetings](how-it-works.md#organising-meetings)
- Tags on a meeting, for a kind of call that's in several folders: added under its title, completed
  from the tags you use, and each one a click from its other meetings. Up to three are suggested
  with each summary, for you to add or dismiss. They can be turned off.
  [Tags](how-it-works.md#tags), [Summaries](settings.md#summaries)
- A category on a meeting, for calls about the same subject: a call's brief reads the latest other
  call in its category as well as its own series, and Ask can look through one category. Only you
  set it, never the model. A series' next call starts in the category its last one had, and a
  folder's meetings can all be given one at once. [Categories](how-it-works.md#categories)
- **Categories** and **Tags** in the sidebar, under the folders: each one your meetings have, with
  how many, and a click away from its meetings in the list, newest first, whatever folders they're
  in. Either section folds away. [The window](how-it-works.md#the-window)
- Search across every meeting, for words or a phrase in quotes, narrowed to a folder (`folder:`), a
  person (`with:`), a tag (`tag:`) or a category (`category:`) if you like, with its words and results kept for the next look,
  and find on the tab you're reading. Under the meetings with the words, a few close to them in
  meaning that use other words. [The window](how-it-works.md#the-window)
- Bigger and smaller text, and dates and times written the way your Mac's region writes them.
  [The window](how-it-works.md#the-window)
- The window's commands in the menu bar, with keys for what's done on every call, and Back and
  Forward after following a link. [Keyboard shortcuts](keyboard-shortcuts.md)
- Oatcake opens on the folder (or the category or tag), meeting and tab it was on when it was last closed.
  [The window](how-it-works.md#the-window)
- The call's audio kept with the meeting, if you choose. [Storage](settings.md#storage)
- A script or a Shortcut of yours run with each meeting's folder once it's saved and its summary
  written, and again for each part carried on, to copy it into your notes or send it on. Off to
  start with; Oatcake doesn't send the meeting anywhere itself.
  [When a meeting is saved](settings.md#when-a-meeting-is-saved)

## Ask

- Ask in a column beside Home, a folder's page or the meeting you have open (the **Ask** button or ⌘L), with the
  meeting still in view. Answers link to the meetings and times they draw on, and the transcript
  line a time goes to is marked. [Ask](how-it-works.md#5-ask)
- Follow-ups in the same conversation as you move between Home and meetings, and **Try again** under
  a question that couldn't be answered. [Ask](how-it-works.md#5-ask)
- Ask finds the meetings a question is about, not only those with its words: a second, small model
  on your Mac, downloaded with Oatcake's own language model, reads each meeting's summary and
  transcript for what they mean. [Search by meaning](models.md#search-by-meaning)
- Ask during a call, from its screen: answers come from the live transcript so far and your notes,
  and a time in an answer marks that line in the live transcript. The model is only loaded at the
  first question, so a call nobody asks about takes no more memory.
  [Ask during a call](how-it-works.md#ask-during-a-call)
- Choose what Ask looks through: this meeting alone (where a conversation beside a meeting
  starts), all meetings, one folder and the folders inside it (where one on its page starts), one
  category's meetings, or one person's meetings.
  [Ask](how-it-works.md#5-ask)
- Saved questions: keep the ones you ask often under a name, and ask one from the Ask field or
  Edit › Ask a Saved Question. [Summaries](settings.md#summaries)

## Accessibility

- VoiceOver: headings, a name for every button and note line, the notes at the bottom of the
  window read out, a word when an answer in Ask or a brief is ready or a related meeting is shown
  during a call, and the menu bar item's countdown. [The window](how-it-works.md#the-window)
- Reduce motion and Increase contrast followed, errors told from warnings by their symbol as well
  as their colour, and Bigger Text for lists, to-dos and transcripts as well as what you read.
  [The window](how-it-works.md#the-window)
- Fields and cards edged at 3:1 or more against the window, light and dark, and buttons at least
  24 points to click.
- Times and links in summaries, drafts, briefs and answers at 4.5:1 or more against the page with
  any accent colour, and links underlined, so they stand out by more than colour.
  [The window](how-it-works.md#the-window)

## Local MCP server

[Turn it on in Settings](settings.md#other-apps-local-mcp-server) to let an MCP app on the same Mac browse
and search your Meetings folder (with each meeting's tags and category), read summaries, transcripts, notes and
to-dos, and list both open and completed to-dos. The app runs it itself, over its own input and
output: nothing listens on the network. It only reads unless you turn on adding as well, a switch
of its own: then the app can tick and add to-dos, add a line to a meeting's notes and add prep
notes to an upcoming call, but never change a transcript or delete anything.

## Getting started and staying up to date

- Install with one Terminal line, or by hand. [Install](install.md)
- Import from Granola's export and Quill's backup. [Importing](importing.md#granola)
- Updates from signed releases, checked daily and installed when you choose.
  [Updates](updates.md)
- Moving from the Electron version (0.3 and earlier) in place.
  [Moving from Electron](moving-from-electron.md)
