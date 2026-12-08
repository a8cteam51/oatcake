# Oatcake

A Mac app that records a call, transcribes it on this Mac, tells the other voices apart,
lets you check who said what, and writes a summary built around the notes you took
during the call.

No cloud AI. No training on your calls. Your recordings never leave your Mac.

The speech models and the language model run on your Mac, so a call's audio, transcript and
summary stay on it, unless you point Oatcake at a model server of your own on your network. What
does go out, and why: the models are downloaded once, Oatcake checks for a new release when it
opens and once a day, your calendar's feed is fetched from its address, and Gravatar is asked for
the photo and public profile of each person with an email address, sent only a scrambled form
(SHA-256) of the address ([on to start with](docs/settings.md#people)). If you choose to have
your to-dos added to the Reminders app ([off to start with](docs/settings.md#to-dos)), Reminders
usually syncs them through your iCloud account. A script or Shortcut of yours set to run when a
meeting is saved ([off to start with](docs/settings.md#when-a-meeting-is-saved)) is given the
meeting's folder, and what it does with it is up to it. So is what an app you let read your
meetings ([off to start with](docs/settings.md#other-apps-local-mcp-server)) does with them: one
that uses an online model may send them to that service.
[Security](docs/security.md) has the details.

## What it does

- **Records a call**: your microphone and everything the Mac plays, with notes you type during
  it, each stamped with its time, and a [live transcript](docs/how-it-works.md#live-transcript)
  beside them. It [notices calls](docs/how-it-works.md#calls-are-noticed) starting and ending,
  can record one unless you say no, and [carries on](docs/how-it-works.md#carry-on-recording) one
  that's saved already.
- **Works from your calendar**: the next calls on Home and in the sidebar and the
  [menu bar](docs/how-it-works.md#the-menu-bar), a reminder before each, **Join the call**, prep
  notes, and a folder for each recurring meeting. [Calendars](docs/settings.md#calendars)
- **Transcribes and tells the voices apart on this Mac**, and recognises people it has heard
  before. [Process](docs/how-it-works.md#2-process)
- **Who's who**: a [check of who said what](docs/how-it-works.md#3-review-whos-who) before a call
  is saved, or [saving straight away](docs/how-it-works.md#saving-without-whos-who) and naming
  the voices later. [Rename People](docs/how-it-works.md#rename-people) puts a name right in a
  saved meeting.
- **Summaries and to-dos** written by a language model on this Mac, steered by your notes, with
  your own instructions and [templates](docs/how-it-works.md#regenerate-and-summary-templates).
  [To-dos](docs/how-it-works.md#to-dos) from every meeting gather on one page, your own can go to
  [Reminders](docs/settings.md#to-dos), or they can be turned off.
- **Meetings as folders** of Markdown in a folder you choose, organised by dragging, searched, and
  copied or shared formatted. A [script or Shortcut](docs/settings.md#when-a-meeting-is-saved) of
  yours can be run on each once it's saved. [Save](docs/how-it-works.md#4-save)
- **[Ask](docs/how-it-works.md#5-ask)** questions about a meeting or across them, or
  [about a call](docs/how-it-works.md#ask-during-a-call) while it's going.
- **[Imports](docs/importing.md)** of audio and video files recorded elsewhere, and from Granola
  and Quill, and **[updates itself](docs/updates.md)** from signed releases.

[Features](docs/features.md) lists everything Oatcake does.

## Install

Needs an Apple Silicon Mac on macOS 15 or later. Paste this into Terminal:

```sh
curl -fsSL https://github.com/a8cteam51/oatcake/releases/latest/download/install.sh | sh
```

[Install](docs/install.md) covers installing by hand, what the installer checks, the first
recording's permissions and the model downloads, and what to tell the people on your calls.

## Documentation

- [Features](docs/features.md): everything Oatcake does, in one list.
- [Install](docs/install.md): the Terminal line, installing by hand, the
  [first recording](docs/install.md#first-recording) and
  [before you record](docs/install.md#before-you-record).
- [How it works](docs/how-it-works.md): the pipeline, [the window](docs/how-it-works.md#the-window),
  and each step: [record](docs/how-it-works.md#1-record),
  [process](docs/how-it-works.md#2-process), [review](docs/how-it-works.md#3-review-whos-who),
  [save](docs/how-it-works.md#4-save) and [ask](docs/how-it-works.md#5-ask).
- [Keyboard shortcuts](docs/keyboard-shortcuts.md), and the menus they're in.
- [Settings](docs/settings.md), pane by pane: [General](docs/settings.md#general),
  [Calendars](docs/settings.md#calendars), [People](docs/settings.md#people),
  [Models](docs/settings.md#models), [Summaries](docs/settings.md#summaries),
  [To-dos](docs/settings.md#to-dos), [Storage](docs/settings.md#storage) and
  [Updates](docs/settings.md#updates).
- [Importing](docs/importing.md) an audio or video file, and from Granola and Quill.
- [The Meetings folder](docs/meetings-folder.md): each meeting's files and their formats, for a
  script or an app that reads or changes them.
- [Speech and language models](docs/models.md): [speech models](docs/models.md#speech-models),
  [the language model](docs/models.md#language-model) and [accuracy](docs/models.md#accuracy).
- [Updates](docs/updates.md): how Oatcake checks for and installs a new release.
- [Security](docs/security.md): what stays on your Mac, what goes out, and what's checked.
- [Moving from the Electron version](docs/moving-from-electron.md) (0.3 and earlier).
- [What's next](https://github.com/a8cteam51/oatcake/issues?q=is%3Aissue%20state%3Aopen%20label%3Aenhancement): what we'd like to add, as issues.
- [Development](docs/development.md): [building from source](docs/development.md#build-from-source),
  [trying a build](docs/development.md#trying-a-build), the
  [code's layout](docs/development.md#layout) and the
  [language-model benchmark](Benchmark/README.md).
- [Releasing](docs/releasing.md): versioning, the Release workflow and its secrets.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md).

## License

GPL-3.0-or-later ([LICENSE](LICENSE)). The recorder's audio tap and the echo check are adapted from
OpenWhispr, under its MIT license; FluidAudio is Apache-2.0; llama.cpp, inside the app, is MIT
([THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)).
