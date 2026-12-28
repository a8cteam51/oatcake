# Security

- Every path the window acts on is checked to stay inside the Meetings folder or the recordings
  folder, with symbolic links followed: a folder in the Meetings folder that's a link to somewhere
  outside it isn't listed, read or written through, even if it holds a meeting, while a link to
  a meeting elsewhere inside it works as that meeting. A meeting's own file (its summary, notes,
  to-dos, transcript, draft, chapters or `meeting.json`) that's a link out of the folder counts as not there:
  it isn't read, shown, searched or listed, and saving replaces the link rather than writing through
  it. The MCP server follows no links when it reads, and adds to a meeting only at a path it can
  reach without one, saving as the window does. The Meetings folder itself is only changed through
  the folder picker. The app itself never records: the recorder app captures audio on its own.
- Summaries and answers are drawn as Markdown with any HTML shown as text. Links in Ask's answers
  and in a brief to anything but a meeting are shown as text, not made clickable. A web link in a
  summary or a draft for sharing stays a link, because you paste your own into them, but the model
  wrote the rest from what was said on the call, so a link's text needn't be where it goes:
  - Resting the pointer on a link shows its whole address.
  - A click opens the browser straight away only when the link's text is its address: the same
    site (whatever the capitals, with or without `www.`), port, page, query and fragment, with or
    without a slash at the end. The text may leave `https://` off; a scheme it does write has to
    be the link's.
  - Any other link asks first, naming the site it opens and showing the whole address (the first
    400 characters of a longer one), with **Open link** and **Cancel**: text that is words, or a
    site's name alone when the link goes to a page on it.
  - Text that is itself another site's address is the dangerous case: the question says both
    ("Its text says bank.example, but it opens elsewhere.example"), and Return doesn't open it.
    Only text that is nothing but an address is read this way, not a sentence with one in it,
    which gets the ordinary question.
  - An address written to hide where it goes always asks, even when its text matches, and Return
    doesn't open it: a sign-in name before an `@` (`https://bank.example@elsewhere.example`), a
    site's name in `%` codes, or a name in another alphabet, whose letters can look like another
    site's. Each is shown as the site it really opens (`xn--…` for the last). A look-alike in
    plain letters (`rn` for `m`) can't be told from a real name: the address in the question is
    there to be read.
  - Only `http` and `https` addresses are ever opened. Mail, file and other apps' links in a
    summary, a draft or a person's notes and profile do nothing when clicked.

  The rule is `linkClick` in `Sources/OatcakeCore/Links.swift`. It covers a click in Oatcake: a
  summary copied into another app carries its links with it, as before.
- Speech models are fetched from pinned commits (see [Speech models](models.md#speech-models)).
- The language model and the program that runs it are fixed builds. Each of the model's files is
  checked against its SHA-256 when it's downloaded, and again before the model is started whenever
  that file's size or modification date has changed since it last passed; a file changed without
  changing either isn't noticed. Until Oatcake has its own copy, it may run the model's file from
  Ollama's folder instead (`~/.ollama/models`, or `OLLAMA_MODELS`), where it is: only reading it,
  never changing or removing it, and only once its SHA-256 matches the pinned value. It's read
  through again whenever the file's size, dates or place on the disk change, and the note of what
  was found is kept in Oatcake's own folder, not Ollama's.
  llama.cpp's server comes from a release archive checked against
  its SHA-256 when Oatcake is built (`Scripts/bundle.sh`), and is checked again before each start
  as part of the app (below). It listens only on this Mac's own address, at a port picked each
  time, behind a key made up each time, and is told nothing but text: it can't open files, run
  commands or reach the network through Oatcake. The port is given up for a moment before
  llama.cpp takes it, so an answer there counts only once llama.cpp has said in its log that it's
  listening on that port (one that couldn't take the port says so and stops instead). A model
  server of your own has to be at a local address, and a redirect from it isn't followed (see
  [Language model](models.md#language-model)).
- Search by meaning's model (EmbeddingGemma 2) is downloaded and checked the same way, and run by
  a second llama.cpp server from the same build, started and checked the same way, on its own port
  with its own key. It's given the text of each meeting's summary and transcript, and of a question
  or search, and gives back only numbers. What it works out goes in `meaning-index.bin` in
  Oatcake's data folder, which only your user account can read: it's worked out from what was
  said on your calls, so treat it as you would them (numbers like these can give away some of what
  the text was about).
  Nothing about it is written in the Meetings folder (see [Search by meaning](models.md#search-by-meaning)).
- What's said on a call ends up in front of the model, so its replies are treated as text from a
  stranger: a suggested name is only offered if it was said in the call, to-dos, chapters,
  suggested tags and Ask's first step are held to a fixed shape, a chapter's time is kept only as
  the time of a line in the transcript, a time on a point in a summary is kept only if a line of
  the transcript starts at it (and dropped otherwise, never moved), a suggested tag is checked as
  a typed one is (and dropped if it's over 40 characters or has a control or format character in
  it) and only tags a meeting when you click it, and links are handled as above.
- Letting other apps add to your meetings over MCP is a switch of its own, off to start with,
  and only on while they may read them too. What's said on a call reaches the app's model when it
  reads a meeting, so a sentence in a transcript could steer that model into writing to your notes
  or to-dos, and Settings says so beside the switch. What it can do is kept small: tick, untick or
  add a to-do, add a line at the end of a meeting's notes, and add points to the prep notes of a
  call that hasn't started or been recorded yet. It can't change a transcript, delete or replace
  anything, or write anywhere but a saved meeting in the approved Meetings folder, the folder's own to-do list and the
  prep notes in Oatcake's data folder. The settings are read before every change, and the tools
  aren't even listed to an app while the switch is off. For upcoming calls it reads the events
  Oatcake last fetched, never the calendar's addresses, and gives an app each call's title and
  times, not who's invited.
- Your notes are copied into a summary by Oatcake itself, under **Your notes**, never by the
  model, which isn't shown that section when it changes a summary and can't write one under that
  heading. The section is left out of whatever takes a summary to other people (Copy Summary,
  Share, a meeting's summary dragged into another app as text, a draft for sharing) and of a
  brief. Ask, for the meeting that's open, and the MCP server are given your notes anyway, so they
  get them once, as `notes.md`; the other meetings Ask finds come without their notes, as before.
  The section is recognised by its heading and runs to the end of the summary, so text you add
  below it is treated as your notes too, and a section whose heading you rename is part of the
  summary again. A meeting's folder dragged out, or opened in another app, has all its files.
- Your notes on people are kept in the Meetings folder, one Markdown file a person in its `People`
  folder (see [The Meetings folder](meetings-folder.md#peoples-notes)), so they go wherever the
  meetings go: a Meetings folder that's synced (iCloud Drive, Dropbox) or shared takes them with it,
  and anyone who can read the folder can read them. Ask and a call's brief send them to the language
  model chosen in Settings › Models, as they send the meetings: Oatcake's own on your Mac, or a
  model server of your own on your network if you've set one. Nothing else is given them: not the
  summaries, Search or the MCP server, which leaves the `People` folder out. Oatcake writes a file
  only over what it read, never through a link out of the Meetings folder, and never over one it
  can't read.
- Updates are installed only from a `latest.json` signed with Oatcake's release key, only if the
  zip matches its checksum, and only if the new app carries the running app's code-signing
  identity (see [Updates](updates.md)).
- Private calendar addresses are kept in `private.json` in Oatcake's data folder, which only
  your user account can read (mode 0600), and never in `config.json`. Badge colours are chosen in
  Oatcake, with no extra network requests. Call reminders show the title and time in Notification
  Center but don’t attach the invitation, attendee list or call link.
- Calendars added from this Mac are read through macOS's own calendar store (EventKit). Oatcake
  asks for access only when you choose **Add from this Mac…** in Settings › Calendars (or **Allow
  access…** there, when the permission for calendars you'd added has been reset), reads only
  the calendars you add (from a day ago to two weeks ahead), never changes them, and doesn't cache
  their events on disk as it does a feed's: `private.json` holds only each one's name, colour and
  identifier on this Mac. Nothing is fetched for them over the network; what's sent because of
  them is Gravatar's lookups for the people on their invites (below). Oatcake is signed
  as using calendars (`Resources/Oatcake.entitlements`), which the hardened runtime needs before
  macOS will ask.
- **Add my to-dos to Reminders** (Settings › To-dos, off to start with) writes into another
  app's data: unlike the rest of what Oatcake keeps, these don't stay in the Meetings folder or
  Oatcake's data folder. They're the to-dos that are yours from each call saved while it's on,
  added to the Reminders list you choose through macOS's own store (EventKit). Oatcake asks for
  access only when the switch is turned on (or **Allow access…** beside it, when the permission
  has been reset), and reads nothing there but the lists' names (and the account each is in), for
  you to choose one: not your reminders, and it never changes or deletes one. Each reminder carries
  the to-do's text, its due date (or the words for it, when they aren't a day), the meeting's title
  and day, and when in the call it was agreed. Reminders usually syncs through your iCloud
  account, so those leave this Mac that way, to Apple and your other devices; Settings says so
  under the switch. Nothing else from the call goes: not the transcript, the summary, your notes or
  anyone else's to-dos. macOS has no hardened-runtime entitlement for Reminders of its own
  (Oatcake's for calendars is already in `Resources/Oatcake.entitlements`); what it needs before
  it will ask is the usage description in `Resources/Oatcake-Info.plist`. Which saved meetings'
  to-dos are still to go is kept in `todo-reminders.json` in Oatcake's data folder, not the
  Meetings folder, so a synced copy of the Meetings folder on another Mac can't send them again.
- **When a meeting is saved** (Settings › Storage, **Nothing** to start with) is the one place
  Oatcake runs a program named in its settings: a script of yours, or one of your Shortcuts through
  macOS's `shortcuts` command, given the meeting's folder once the meeting is ready, and again
  once a part [carried on](how-it-works.md#carry-on-recording) into it is (see
  [Settings](settings.md#when-a-meeting-is-saved)). macOS holds Oatcake responsible for a script
  it runs, so the script can use every permission you've given Oatcake: the microphone and system
  audio; every calendar on this Mac, to read and change, once you've added calendars from it; every
  reminder, to read, change or delete, once **Add my to-dos to Reminders** is on; and folders
  you've let Oatcake open, such as Documents. Its path is kept in `config.json`, which any program
  running as you can change: something that rewrote that path could have its own script run at
  the next save with all of those, the microphone and system audio among them, which the rest of
  this page goes to some length to keep from anything but the recorder. That's accepted as the
  cost of running a script of your own, and Settings says so under the choice. `config.json` can
  only name a Shortcut you've already made, for the `shortcuts` command to run. What either does
  with the meeting, such as sending it somewhere, is your choice: Oatcake itself doesn't send the
  meeting anywhere, and there's no webhook. A script runs in the meeting's folder, with the folder
  as its one argument, Oatcake's environment without the calendar's private address (as its helpers
  get it), nothing on its input and five minutes before it's stopped, with what it started. What it
  prints goes into `after-save.log` in Oatcake's data folder, which only your user account can read
  (mode 0600), and which meetings are still to run into `after-save.json` beside it, so a synced copy
  of the Meetings folder on another Mac can't run it again.
- No cloud AI. No training on your calls. Your recordings never leave your Mac. A call's audio,
  transcript, notes and summary stay on it, and so do its to-dos unless you've turned on **Add my
  to-dos to Reminders** (above). A model server of your own on your network, if you've set one,
  is sent what Oatcake's own model would be: transcripts, summaries, to-dos and your notes (your
  notes on people too, for Ask and briefs), unencrypted if its address starts `http://`, and a
  script or Shortcut you've set to run when a meeting
  is saved (above) is given the meeting's folder, to do with as it's written to. An app you've let
  read your meetings over MCP (Settings › Storage › Other apps, off to start with) can do as it
  likes with what it reads, including sending it to an online model. Oatcake's MCP server is
  started by that app and talks to it alone, over its standard input and output: nothing listens
  on the network. What does go out, and why:
  - **Models:** the speech models, the language model and, with Oatcake's own language model,
    search by meaning's model are downloaded once each, from Hugging Face at fixed revisions (see
    [Speech and language models](models.md)). Nothing is sent back.
  - **Update checks:** when it opens and once a day, unless Settings › Updates turns them off,
    and when you press **Check now**, Oatcake fetches the newest release's `latest.json` from
    GitHub. When you choose to install a release, its zip is downloaded from the address that file
    names (see [Updates](updates.md)).
  - **Calendar feeds:** a calendar added by its private address is fetched from that address when
    you add it or paste a new address, then once an hour while Oatcake is open, and whenever you
    press ↻ next to Upcoming (⌘R), unless a fetch is already under way. A fetch that fails is tried
    again a minute later, then after waits that double, up to the hour. A fetch is given up after
    30 seconds with nothing from the server, or two minutes in all. A calendar added from this Mac
    isn't fetched over the network at all.
  - **Reminders:** with **Add my to-dos to Reminders** on, your own to-dos, as above. Oatcake
    doesn't send them anywhere itself: Reminders syncs them, usually through iCloud.
  - **Your script or Shortcut:** whatever one you've set to run when a meeting is saved sends,
    as you've written it to. Oatcake doesn't send the meeting anywhere itself.
  - **Gravatar:** **Show photos and profiles from Gravatar** (Settings › People) is on to start
    with. A copy updated from a version that had it off to start with has it switched on once,
    since those versions saved the switch as off whether or not anyone had touched it; turned off
    after that, it stays off. With it on, for each person with an email address, Oatcake asks
    `https://gravatar.com/avatar/…` for their photo and `https://api.gravatar.com/v3/profiles/…`
    for their public profile, with no API key. Each request carries the SHA-256 of that address
    (trimmed, in lower case) and nothing else about them: not the address itself, their name, or
    anything from a call. The hash isn't anonymous: anyone who knows or guesses the address can
    work out the same hash and match it, so the hashes asked about add up to a list of the people
    you have calls with. Gravatar (which Automattic runs) also sees this Mac's internet address and
    when it asked, as any server does, and that the request comes from Oatcake; it's asked whether
    or not the person has a photo or a profile there. No cookies are sent or kept, the connection
    keeps nothing on disk, the address has to be `https`, and a redirect is followed only to
    gravatar.com or a host of its own, never anywhere else.
    - **Who:** the people Oatcake recognises by voice who have an email address, then everyone
      invited to the calls under Upcoming (today's and tomorrow's) and to those of the last day,
      you among them under your name when an invite lists you by it. Not rooms, and not anyone who
      declined. Someone Oatcake recognises by voice is asked about by their own address alone; a
      name only invites have is asked about once for each address listed under it. An address an
      invite lists with no name counts under the name made from it ("jane.doe@…" is Jane Doe): the
      name on its Gravatar profile changes what it's called, not whether it's asked about. An
      invitee's address isn't kept for this: it's read from the calendar each time.
    - **When:** a photo is asked about again 30 days after it last was, and a profile after 7. An
      address with no photo or no profile isn't asked about again for 30 days, even if its person
      leaves the calendar and comes back sooner. A request that fails (offline, no answer) is tried
      again after an hour, and so is a profile Gravatar wouldn't give because it had been asked
      for too many (100 an hour without a key): once it says so, no more profiles are asked for
      until a later pass. One whose answer isn't kept (not an image or a profile, too large, a
      redirect elsewhere, an error from the server) is tried again after a day. Oatcake looks for
      addresses that are due when it opens, when the switch is turned on, when the people it
      recognises or the calendar change, and once an hour while it's open.
    - **What's kept:** a photo only if it says it's an image, is under 1 MB and can be drawn; of a
      profile, only the name on it, job title, company, location, bio and the verified accounts it
      shows (four at most without a key) whose addresses are web pages, each as plain text and cut
      short if it's long. They go in `avatars` in Oatcake's data folder, in files named by the hash
      (the profile's ends in `.json`), beside `checked.json` (each hash, when it was asked about,
      and what came back). Only your user account can read them (mode 0600, the folder 0700).
      Turning the switch off stops anything still being asked and deletes the folder. An address
      nobody has any more (someone forgotten, their address removed or replaced, a call gone from
      the calendar) has its photo and profile deleted; that it had none is kept until its 30 days
      are up.
    - **Where it shows:** a photo in place of the letter avatar, and the profile on the person's
      page, as text: none of it is read as Markdown or HTML, and each verified account's link has
      its address as its text and is opened as a summary's links are (above). The name on a
      profile also names someone an invite only has the address of. Copied and shared text never
      includes a photo or a profile.
- An email address reaches a person Oatcake recognises in two ways. A call started from a calendar
  event carries the invited people's names and addresses in its working folder in Oatcake's data
  folder (`call.json`, which goes with that folder once the call is saved and its voices have been
  checked), and when you confirm a voice in Who's who under the name the invite has for someone,
  that person's entry in `voiceprints.json` gets the invite's address for them. So does a voice you
  named during the call, or one Oatcake is sure it recognises, in a call saved without stopping at
  Who's who because [every voice in it was known](how-it-works.md#when-everyone-is-known). Never
  from a name the model guessed or a meeting saved without checking who's who (After a call), never
  for you, and only for someone Oatcake has a fingerprint for. Or you type it on the People page
  (**Add Email…** or **Change Email…**). It's kept there and nowhere else: not in a meeting's
  files, not in anything given to the language model, and not where the MCP server reads. The
  People page shows it, and **Remove Email** takes it away.
- A fingerprint of your own voice is kept only once you've picked out your voice in Who's who for a
  meeting with [several people on the microphone](how-it-works.md#several-people-on-the-microphone)
  or a file you imported (**Merge With** and your name): that voice's fingerprint goes into
  `voiceprints.json` under your name from Settings, one a meeting and the 10 newest, as for anyone
  else. Nothing of you is kept from an ordinary call, where your microphone is taken to be you, and
  nothing when Settings has no name for you. From then on the voice that matches it starts merged
  into you in Who's who. It's matched against the microphone's voices and a file's, never against
  a call's own audio or in the live transcript. It's on the People page under your name, where
  **Forget Voice…** deletes it.
- Files Oatcake rewrites (meeting Markdown, config, voiceprints, calendar, the calendar address,
  photos and profiles from Gravatar)
  are written to a new temporary file and renamed into place, never through an existing file or
  link. The new file is handed to the disk before it's renamed, so a crash just after can't leave
  it empty. (A power cut can still lose what the drive itself hasn't written yet.)
- When something fails, Oatcake says so in the Mac's own log as well (see
  [When something fails](development.md#when-something-fails)): what it was doing, in words fixed in
  its code, and the kind of error, such as `NSPOSIXErrorDomain 28`. Never a meeting's title, a
  person's name, a file's or folder's name or path, an address, or anything said, written or
  answered: an error's own message can hold those, so it's left out. The log stays on the Mac, macOS
  clears it out in time, and Oatcake sends it nowhere.
- Oatcake notices a call from what Core Audio says about which apps have a microphone open
  (`Sources/OatcakeCore/CallDetector.swift`), without listening to it. With **Record unless I say
  no** (Settings › General › When a call starts; **Offer to record** to start with), it records a
  call that nobody clicked to record: a notification says so 10 seconds before, with **Don't
  record**, and another once it's recording, with **Stop**. The menu bar item counts those 10
  seconds down too, with **Don't Record** at the top of its menu: Oatcake draws the item itself,
  so a Focus, or a screen being shared, which can hold the notification back, doesn't hide it.
  The item isn't always on screen either (macOS hides the menu bar over a full-screen app until
  the pointer goes to the top of the screen, and leaves out an item that doesn't fit in it), so
  Oatcake does this only while its notifications are allowed and shown as banners or alerts, and
  never during a calendar event you've ignored or left out, or one recorded already: those calls
  are offered instead (see [Calls are noticed](how-it-works.md#calls-are-noticed)).
  One case is left where a call is recorded with nothing on screen to say so: a Focus, or a
  screen being shared, holding the notification back while the menu bar is out of sight as well
  (over a full-screen app, or with the item not fitting in it). Oatcake doesn't look for either,
  so it records when the 10 seconds are up as it would otherwise, and the **Oatcake is
  recording** notification is held back the same way. The recording is in Oatcake's window and
  in the menu bar item the next time either is on screen, and can be stopped from either. To get
  rid of it, choose **Discard…** when Oatcake asks you to check who's who, or move the meeting
  to the Trash if it was saved without asking.
  **Offer to record** never records a call nobody clicked to record: it's the setting to use if
  you take calls in full screen with a Focus on.
- `OatcakeRecorder.app` is what uses the microphone and system-audio permissions (macOS gives
  them to Oatcake, which it is inside), so it records only for Oatcake. As it starts it connects to a socket Oatcake gave it, checks from the system's own
  record of the process at the other end that it is Oatcake, signed with the recorder's own
  certificate, and asks whether Oatcake wants this recording; Oatcake says yes once, for a
  recording it has just started. Anything else that launches the recorder gets an error and no
  audio (`RecorderGate` in `Sources/RecorderContract`, `RecorderDoor` in the core). A development
  build signed ad-hoc skips the check: it has no certificate to check against, and no saved
  permissions to guard.
- Pause and Resume reach the recorder the way a change of microphone does: Oatcake writes a file
  in the recording's working folder (`pause.json`, beside `mic.json`), which the recorder reads
  again and again. They add no other way in: no socket, no signal and no argument. While paused,
  the recorder keeps the microphone and the call audio open and throws away what arrives, in
  memory, without writing it anywhere; macOS still shows its microphone indicator. It says in
  `status.json` when it has paused, and Oatcake says **Paused** only then. When the Mac sleeps
  mid-call the recorder pauses by itself and writes `pause.json` as Oatcake would, so the
  recording stays paused until you resume. A file that's missing
  or can't be read changes nothing, so a paused recording isn't resumed by one. Another program
  running as you could write `pause.json` itself and resume a recording you had paused (Oatcake's
  window and menu bar item would then say it's recording, as they show what the recorder says
  it's doing); such a program can already read the audio in that folder. A paused recorder still
  stops as any other does: when it's told to, when its folder is deleted, before the disk is
  full, and ten minutes after Oatcake has gone.
- Recorders before 0.5.0 had no such check, and macOS gives the permissions to Oatcake itself
  (the recorder is inside it), remembered against Oatcake's code-signing requirement: until
  0.5.0, "this identifier, this certificate", which every earlier release meets. So from 0.5.0 the
  requirement also says "0.5.0 or later", and the first time that version opens it withdraws the
  two permissions (`tccutil reset Microphone` and `AudioCapture`, for Oatcake and for the
  recorder's own identifier), to be given again to itself.
  That's why the first recording after updating asks once more. An earlier copy of Oatcake
  started by something else then no longer records quietly: macOS asks first, in Oatcake's name.
  It can't tell you which copy is asking, so if that question appears when you haven't just
  started a recording, choose Don't Allow. Either answer replaces what macOS remembers for
  Oatcake, so afterwards run `tccutil reset Microphone local.oatcake` in Terminal and allow it
  again at your next recording.
- Oatcake itself is signed as using the microphone (`Resources/Oatcake.entitlements`) although
  only the recorder opens it: macOS counts the recorder's use as Oatcake's, and under the hardened
  runtime it won't ask for the permission at all without that.
- The app and the recorder are signed for the hardened runtime, so another program on your Mac
  can't load its own code into them to borrow the recorder's permissions. llama.cpp's server is
  signed for it too, but may load any library beside it (`Resources/Llama.entitlements`: its
  libraries come with it, and the release certificate has no Apple team for macOS to match them
  by), and it runs as Oatcake's child. So before every start of the server Oatcake checks its own
  signature over the whole app, as `codesign --verify --deep --strict` does, and that the app on
  the disk is the copy that's running: if a file in it has been changed, added or taken away (or
  the app signed again since it was opened), the server isn't started and Oatcake says so. That
  leaves a moment, between the check and the server loading its libraries, in which a file could
  still be swapped. A development copy running llama.cpp from `OATCAKE_LLAMA_DIR` isn't checked,
  and only a copy signed ad hoc reads that variable: one signed with a certificate, as every
  release is, starts the server inside itself or none, and is checked whatever its folder is
  called.
- Once a meeting is saved, the recording's working folder in Oatcake's own data folder is
  deleted: the audio, the analysis with its voice fingerprints, and the working copy of your
  notes. With **Keep call audio after saving** on, the audio goes into the meeting's own folder as
  `audio.m4a` first, so it's in one place and goes to the Trash with the meeting. A meeting saved
  without checking who's who (After a call) keeps its analysis and voice clips there, but not the
  call's full tracks, until its voices are named, you choose Keep these names, or the meeting itself
  goes (to the Trash, or deleted in Finder): then they're deleted the next time Oatcake opens, not
  before, so that **Undo** can put the meeting back with its voices still to be named.
- Recording one call at a time is enforced by the app. If Oatcake crashes mid-call, the recorder
  carries on for up to ten minutes; opening Oatcake again in that time picks the recording up,
  and after it the recorder finishes by itself. A recorder that has gone is noticed within a
  couple of seconds and what it captured is kept, so nothing is left recording unseen or stuck.
- Who can publish a release, and what the install line runs, are covered under [Releasing](releasing.md).
