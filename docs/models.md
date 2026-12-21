# Speech and language models

## Speech models

FluidAudio is pinned to an exact version in `Package.swift`, with only its diarisation trait
(no text-to-speech, no prebuilt text-normalisation library). The models come from
FluidInference's Hugging Face repositories at fixed commits (`SpeechModels.pinnedRevisions`;
FluidAudio pins the diarisation models itself), so a change to a repository can't change what
Oatcake runs. Updating either is a deliberate change: bump it, then check transcripts and
speaker separation on a known meeting.

FluidAudio is at 0.18.6 and not the 0.18.7 after it (December 2026, #188). 0.18.7 groups a call's
voices differently. On made-up calls of synthetic voices it gave what 0.18.6 gives, but on four
of six made of recorded voices (public read-speech clips joined into calls of 1 to 5 minutes) it
found fewer voices: 2 for 3, 1 for 3, 1 for 2 and 2 for 4, once putting a low voice and a high
one (about 130 and 220 Hz) together. Nobody labelled who speaks in those clips, so that's a difference, not a score;
it wants a check on real calls before it's taken. The speaker model itself is the same in both.

| Model | Used for | Licence |
| --- | --- | --- |
| Silero VAD | finding speech | MIT |
| Parakeet TDT 0.6B v2 | English transcription (default) | CC-BY-4.0 |
| Underdog Bark 3.0 Clean (Conway Research; a retraining of Parakeet v3) | English, leaving out "um", false starts and repeats | CC-BY-4.0 |
| Parakeet Ultra (post-trained v3) | 25 European languages | CC-BY-4.0 |
| SenseVoiceSmall (Alibaba's FunAudioLLM) | Chinese, Cantonese, Japanese, Korean and English | [FunASR Model License 1.1](https://github.com/modelscope/FunASR/blob/main/MODEL_LICENSE): use, change and share with credit; "for reference and learning purposes only", and later versions apply automatically |
| Nemotron 3.5 ASR Streaming Multilingual 0.6B (NVIDIA) | Arabic or Hindi, whichever is chosen | [OpenMDW-1.1](https://openmdw.ai/license/1-1/): use, change and share without restriction, keeping the licence and the notices with any copy; rights end for whoever sues over the model |
| pyannote community-1 (segmentation and its WeSpeaker-based embedding) | speaker turns and voice fingerprints | CC-BY-4.0 |
| Parakeet TDT-CTC 110M (NVIDIA; its CTC half) | listening for your jargon, with the Parakeet models and Bark; about 100 MB, fetched only once there's jargon listed | CC-BY-4.0 |

### Downloading them

A call fetches the chosen model the first time it needs it, or Settings › Models' **Download
now** fetches it beforehand (`Oatcake --speech-models <model>`, a helper of its own). Downloads go
through the proxy that System Settings › Network › Proxies gives. FluidAudio also reads
`https_proxy` and `http_proxy` itself, but takes any address there for an HTTP proxy, so a SOCKS
one (`socks5://localhost:8080`, set in a shell profile and passed on to Oatcake when a Terminal
opens it, as the install line does) made every download fail. The helpers that fetch speech
models start without a SOCKS address in either (`ShellEnvironment.speechModelEnvironment`);
an `http://` or `https://` one stays, and the after-save command keeps them all. When a proxy
stops a download anyway, the call's screen says so, with a button to Settings › Models.

### Jargon in the transcript

The terms in Settings › Summaries › Jargon are put right in the transcript by FluidAudio's
vocabulary boosting: where a word the speech model wrote is close in spelling to a term, the
110M model scores the term and the written words against that moment of audio, and the term is
written when it scores better. A stretch of speech with no word near a term isn't given to the
second model at all. Nothing like it exists for SenseVoice, which doesn't say when each word was
said, and it isn't run with Nemotron: the 110M model is an English one, and nothing here has
tried it on Arabic or Hindi.

- **Measured** in November 2026 before it was built (#203): 18 terms (products and invented
  surnames), each in four made-up sentences read by three of six macOS voices, 216 in all, with
  Parakeet English. Terms written as listed: 118 without help, 207 with it; with the audio
  degraded (telephone band, noise 15 dB down), 93 and 176. In 120 ordinary meeting sentences it
  changed nothing in clean audio and two in degraded. Correcting the text afterwards by spelling
  alone, the other way considered, got 167 and 140 at its cautious setting.
- **What it gets wrong.** A term that sounds like an everyday word replaces it: in sentences
  written to contain such words, about a third of 105 were changed ("automatic" to "Automattic",
  "hallway" to an invented surname, "oat cake" the food to "Oatcake"). No setting separates
  them: the one that leaves "automatic" alone also leaves "Automattic" misheard.
- **Capitals.** A term the speech model spelled right but without its capital ("oatcake") stays
  as it was written: only words that differ from a term are listened to again.
- **Its limits.** Synthetic speech, cleaner than a call, and English only: jargon in a call in
  another language with the multilingual model is untested, and the 110M model is English.
- **One of FluidAudio's defaults is turned off.** With ten terms or fewer it adds a "spotter
  rescue" pass that puts a term where nothing like it was written; that changed 56 of the 120
  ordinary sentences ("The server was slow yesterday afternoon" became "The Gravatar Halloway
  afternoon", Halloway being one of the invented surnames).
  `SpeechModels.loadJargon` never runs it, at no cost in terms found.
- **Cost.** About 0.1 seconds for each minute of audio on an M5 Max where every other sentence
  holds a term (0.25 if every stretch were given to the second model, which gives the same
  text), less on a call where few do, and 11–15 MB of memory. Slower Macs weren't measured.

## Language model

Summaries, chapters, to-dos, suggested tags, drafts for sharing, briefs, name suggestions and Ask's
answers come from one model, run on this Mac:
Alibaba's Qwen or Google's Gemma. Each one's description in Settings › Models says, in a few
words, how it did in the tests below.

| Model | By | For | Download | Licence |
| --- | --- | --- | --- | --- |
| Qwen3.6 35B-A3B (Q4_K_M) | Alibaba | Macs with 32 GB of memory or more; the default there | 20.5 GB | Apache-2.0 |
| Qwen4 35B-A3B (Q4_K_M) | Alibaba | High-end Macs with 36 GB of memory or more, to choose instead | 34.9 GB | Apache-2.0 |
| Qwen3.5 4B (Q4_K_M) | Alibaba | Macs with less than 32 GB; the default there | 3.0 GB | Apache-2.0 |
| Gemma 4 26B-A4B (QAT Q4_0) | Google | Macs with 24 GB of memory or more, to choose instead | 14.4 GB | Apache-2.0 |
| Gemma 4 12B (QAT Q4_0) | Google | Macs with 16 GB of memory or more, to choose instead | 7.0 GB | Apache-2.0 |
| Qwen3 8B (Q4_K_M) | Alibaba | Older model, kept for those who chose it; the earlier default on Macs with 16 GB or more | 5.0 GB | Apache-2.0 |
| Qwen3 4B (Q4_K_M) | Alibaba | Older model, kept for those who chose it; the earlier default on Macs with 8 GB | 2.5 GB | Apache-2.0 |

- **Why these.** Measured in November 2026 on a made-up 35-minute call with an answer key (the
  benchmark in [Benchmark/](../Benchmark/README.md), which anyone can run again), three
  runs each, every summary graded blind for factual mistakes. Serious mistakes over three
  summaries: Qwen3.6 35B-A3B 1, Qwen3.5 4B 7, Qwen3 4B 10, Qwen3 8B 17. The aim was a summary
  within two minutes on a 2023 MacBook Pro (M3 Pro), estimated from llama.cpp's own speed table
  for Apple silicon: about 100–130 seconds for the 35B-A3B and 95 for the 3.5 4B (the 8B, with
  reasoning, about 150). The 35B-A3B is quick for its size because only about 3 billion of its
  parameters work on each token. Qwen3.8 27B and Qwen3 14B were tried too: the 27B took 6–9
  minutes a summary, and the 14B was no better than the 8B and slower.
- **Gemma 4.** Measured the same way a day later, beside Qwen3.6 35B-A3B, Qwen3.5 4B and Qwen3 8B
  again. Serious mistakes over three summaries: Gemma 4 26B-A4B 1, Gemma 4 12B 5, Qwen3.6 35B-A3B
  5, Qwen3 8B 6, Qwen3.5 4B 13. The same models scored very differently from one day to the next
  (the 8B 17, then 6), so one call doesn't rank models a few mistakes apart, and the defaults
  stayed as they were. The 26B-A4B was the quickest, about 77 seconds on an M3 Pro, but its
  summaries were the shortest (415–600 words, to 670–750 for the 35B-A3B), and its to-do lists
  left out a commitment that every other model found. The 12B took about 180 seconds. With
  reasoning on, both took two to three times as long.
- **Qwen4.** Measured in December 2026 with the benchmark in [`Benchmark/`](../Benchmark/README.md),
  on llama.cpp b13045, beside Gemma 4 26B-A4B and Qwen3.6 35B-A3B, each with reasoning off and on
  (#271). With reasoning on, Qwen4 35B-A3B made the fewest serious mistakes, 1 over three
  summaries (Gemma 4 26B-A4B 2, Qwen3.6 35B-A3B 8 with it on, 3 with it off), and the graders found
  no important decision missing. With reasoning off it made 5, all dates ("Monday the thirtieth"
  written as 30 December). It named every voice right and answered every Ask question right,
  reasoning on or off. It's slow: with reasoning on, a summary took about 5 minutes on an M5 Max,
  an estimated 14 on an M3 Pro. So it comes after Qwen3.6, which a Mac starts with, to choose on
  a high-end Mac. Asked to cover every topic, as the others are, it wrote 24–26 headings and
  2,000–2,700 words for the 35-minute call, small talk included. So it has summary instructions of
  its own, the same but for two lines: the main topics, at most about eight, with one short
  sentence a bullet. With them it wrote 8 headings and 939–1,134 words, with no serious mistakes
  over three summaries, against 1 before. They shortened the other models' summaries too, so the
  others keep theirs.

- **Where it comes from.** Hugging Face, at a fixed revision (`LocalModels` in
  `Sources/OatcakeCore/LocalModel.swift`): Qwen's own GGUF files for Qwen3, Google's own for
  Gemma 4 (trained for Q4_0), and llama.cpp's own
  conversions (ggml-org) for Qwen3.5, Qwen3.6 and Qwen4, which Qwen publishes only as weights. Each
  ggml-org file for Qwen3.5 and Qwen3.6 was checked by converting Qwen's weights again with
  llama.cpp's published steps: most tensors came out identical and the rest differed only in
  rounding, no further from Qwen's weights than ours. Qwen4's hasn't been checked that way yet.
  Qwen4 comes in three files, and with its prediction layer (below) as a fourth; each is fetched
  and checked on its own, and it counts as downloaded once all four are. A file is checked against its
  SHA-256 when it has downloaded, and again before the model is started whenever its size or
  modification date has changed since it last passed; one that doesn't match is thrown away and
  downloaded again the next time it's needed (for Qwen4, only that file). A download that's interrupted carries on from where
  it stopped, and one whose connection drops part-way is tried again by itself, up to three times;
  one that came down whole but didn't match isn't, and Settings › Models says so. Nor is it fetched
  again for the summaries, questions and briefs that need the model after it, which say why instead,
  until you choose **Try again** in Settings › Models or Oatcake is next opened. Settings › Models shows download progress and lets you download or remove Oatcake's copy.
- **Reusing an Ollama model.** If Oatcake doesn't have its own copy, it checks Ollama's model folder
  (`~/.ollama/models`, or `OLLAMA_MODELS` if set for Oatcake). It uses the file in place only if its
  SHA-256 matches the exact GGUF Oatcake would download. A matching model name is not enough: a
  different quantization or an MLX build won't match. The whole file is read once to check it,
  however many parts of Oatcake ask meanwhile (it stops part-way only once none is waiting for it,
  such as when Settings is closed), and again only when it changes (its size, dates or place on the
  disk); what the check found is noted
  in Oatcake's own folder, so starting Oatcake again doesn't read it again. Settings › Models shows
  the full path of a reused file. Ollama doesn't need to be running, and Oatcake never changes or
  removes Ollama's files. A download of Oatcake's own that had already started still finishes and is
  kept, since Ollama's copy can be removed at any time. If you remove the model in Ollama while
  Oatcake is starting it, the start may fail; try again after restoring it or letting Oatcake
  download its own copy. Ollama keeps a model as one file, so Qwen4 is always Oatcake's own copy.
- **What runs it.** llama.cpp's server, inside Oatcake.app (MIT; the build is named in
  `Scripts/bundle.sh`, which checks it against its SHA-256; before each start Oatcake checks that
  its signature over the app still covers the server and its libraries: see
  [Security](security.md)). Oatcake starts it when there's something to write, on 127.0.0.1 at a port
  picked for the occasion, with a key made up each time so that a web page or another account on
  the Mac can't use it, and stops it after ten minutes with nothing to do, which gives its memory
  back. Started again with a bigger window, the new one waits until the old has gone (it's made to
  if it hasn't five seconds after it was asked), so two models are never in memory at once. It
  goes when Oatcake does, however Oatcake ends: it runs under macOS's own `sh`, which waits on a
  pipe whose other end only Oatcake holds, and the system closes that end when Oatcake ends, even
  by a crash or Force Quit; the server is then asked to stop, and made to five seconds later.
  Should one still be running when Oatcake next opens, Oatcake stops it then (by the process ID it
  noted in `model-server.pid`, and only if that's still llama.cpp's server). What it says goes in
  `model-server.log` in Oatcake's data folder; starting it again keeps the end of what the ones
  before said (256 KB at most), so why a request failed can still be read. Its prompt cache is
  off: llama.cpp would otherwise keep copies of earlier prompts in memory,
  up to 8 GB, which isn't in the room a model is given (on two hour-long calls in a row it took 2.7
  GB more with Qwen3.5 4B, 4.7 with Gemma 4 12B and 7.2 with Qwen3 8B). The prompt it's holding is
  still reused, so the to-dos after a summary don't read the transcript again.
- **One thing at a time.** The server has one slot (`-np 1`): it works on one request at a time,
  and holds the prompt of the last. So Oatcake lends it to one job at a time (a summary, name
  suggestions, a brief, a draft for sharing, a question in Ask) for all of that job's requests, and
  never sends two at once: a summary's to-dos, chapters and tags come straight after its summary,
  about the transcript the server has just read, with nothing in between. Jobs that ask meanwhile
  wait their turn in the order they asked, except a question in Ask, which goes next: it waits for
  the job that has the model, not for everything queued behind it. Whatever waits says so (a
  summary on its meeting's page and in the meeting list), and Ask and **Check it works** in Settings
  say what the model is doing meanwhile. A server of your own is sent requests as they come.
- **Multi-token prediction.** Qwen4 comes with a small extra layer, ggml-org's
  `mtp-Qwen4-35B-A3B-Q8_0.gguf` (2.0 GB, from the same revision), that drafts the next few tokens
  for the model to check in one step. Oatcake starts llama.cpp with it (`--spec-type draft-mtp`).
  On an M5 Max, Qwen4 wrote 1.24–1.28 times as fast with it, keeping about half the drafted
  tokens, for about 2 GB more memory. A drafted token is kept only when the model, sampling as
  it would without the layer, picks the same one. An M3 Pro has far less GPU compute, which the
  drafting spends, so the gain there may be smaller; it wasn't measured. llama.cpp reads Qwen4's
  largest table, 11.5 GB, from the disk as it needs it rather than keeping it in memory
  (`--lazy-mode`, on by default for it). It hasn't been tried on a Mac with 32 GB, where that table
  may be read from the disk again and again, so Qwen4 needs a Mac with 36 GB or more, though the
  memory it takes would fit one with 32.
- **How it's asked.** As each model's makers advise: its own sampling settings, never greedy
  decoding and room for a long reply. Whether it reasons before it replies is set for each task
  (Settings › Summaries and To-dos), and choosing a model in Settings › Models sets the switches
  to what suits it, saying which changed. Qwen4 starts with it on for summaries, to-dos, and drafts for
  sharing as summaries do. Without it, its summaries got dates wrong, and two of three to-do lists
  wrote a Monday as 30 December and two of three left out a task; with it, none did. The to-dos
  and the call's chapters then take about a minute and a half more a call on
  an M5 Max (#271). It named voices and answered Ask's questions right without it.
  Qwen3.5, Qwen3.6 and Gemma 4 start with all of them off: Qwen's
  reason for 6,000–10,000 tokens before a summary, minutes on a slower Mac, and their summaries
  were no better for it; Gemma 4 took two to three times as long. With it off, Qwen3.5 4B leaves voices for you to name rather than suggest names;
  with it on it suggests them, but takes several minutes. Qwen3 starts with it on for summaries,
  name suggestions and Ask, where it measured better (decisions given to the right person, fewer
  invented names, answers that keep to the question), and off for to-dos, which lost detail with
  it; drafts for sharing start on too, as summaries do (not measured). A server of your own is
  told only once you've chosen the
  switch it takes (Settings › Models › Reasoning switch: Ollama's `reasoning_effort` or llama.cpp's
  `enable_thinking`); until then it decides for itself. The summary and the to-dos are
  two requests about the same transcript, each with its task after the transcript; the to-dos,
  the name suggestions and Ask's first step come back as JSON the server holds to a schema, sent
  as it's written: the model fills in the fields in the schema's order, and a to-do's task has to
  come before its time (time first, it makes a to-do of every few minutes of the call). A call
  of ten minutes or more gets a third request after the same transcript, which the server is
  still holding: its chapters, as JSON with each title before its time, asked with the summary's
  reasoning switch (unless Settings › Summaries › Chapters is off). A summary of a whole meeting,
  short or long, then gets one more after the same transcript: up to three tags to suggest, as
  JSON, given the 30 tags your meetings have most to reuse, with the summary's reasoning switch
  (unless Settings › Summaries › Tags is off); a call done in parts asks it once, with its first
  part. The
  summary's instructions are yours to change (Settings › Summaries), and so is what counts as a
  to-do (Settings › To-dos).
- **How much it reads at once.** As little as the job needs (but at least 32,768 tokens for a
  question during a call, so the model isn't started again as the call grows), up to what this
  Mac's memory allows
  (the 35B-A3B takes about 21 GB plus 0.02 GB for every thousand tokens, Qwen4 about 23 GB plus
  0.02 with its prediction layer, the 3.5 4B about 3 GB plus
  0.03, Gemma 4 26B-A4B about 15.5 GB plus 0.03, Gemma 4 12B about 8.5 GB plus 0.02, the Qwen3 8B
  about 5 GB plus 0.14; an hour's call is around 12,000). Qwen3.5, Qwen3.6 and Gemma 4 read
  262,144 tokens natively and Qwen4 1,048,576, more than Oatcake ever sends. Qwen4 has room for
  32,768 tokens of reasoning and reply, twice what Qwen3.5, Qwen3.6 and Gemma 4 have (Qwen3 has
  8,192): a summary's reached 15,500 in the tests. Qwen3 reads 32,768; a longer call
  stretches that with YaRN, by no more than it needs. A server of your own is sent as much at once as you've told Oatcake it holds
  (Settings › Models › Context; 16,384 at least), or 32,768 tokens. A call too long for this Mac
  (or for that server) is summarised in parts, which are then joined. On a call of many hours
  with a small window, the notes on its parts can be too long between them to join: when they'd
  leave less than 1,024 tokens of the window for the reply (about 750 words), they aren't sent,
  and the summary is each part's notes, one after another in the order of the call. So it is when
  the request to join them fails, or its reply is cut off. The other meetings Ask finds,
  and the earlier meetings a brief is written from, get up to 6,000 tokens between them, or a tenth
  of the most the model can read at once on this Mac when that's more, but never more than 10,000:
  about what five meetings as long as a 35-minute call take whole, with their to-dos and matching
  lines, and no more, because the model reads all of it before it answers. With the model it
  starts with, a Mac with 16 GB or more has the 10,000, and one with 8 GB the 6,000.
- **A model of your own.** Any server with the same chat API on this Mac or your network (Ollama,
  LM Studio, your own llama.cpp). Oatcake only talks to a local address, and sends no key. It
  doesn't follow a redirect from that address to another (the redirect is reported as an error). It
  sends none of Oatcake's sampling settings either: the server's own apply, as they suit its model.
  Each request still says how long the reply may be and, where one is needed, the JSON shape.

Changing the model or llama.cpp's build is a deliberate change, like the speech models: change the
revision and checksum together, then check summaries, to-dos and names on a known call.

Parakeet and Bark give each word's time, so a line that two people share is split between them.
SenseVoice gives a stretch of speech (up to 14 seconds) as text alone, so the whole stretch goes to
the voice that said most of it. It's asked for punctuation (FluidAudio leaves it out unless asked),
and a stretch it returns nothing for, not even a language, is tried again in two halves: one
Japanese test sentence came back empty until it was.

Nemotron is told which language to expect (Settings › Models › Language, `asrLanguage` in
`config.json`: `ar` or `hi`), never left on its "auto": left to guess, it began some Hindi
sentences in another script, and it only names the language it heard once a sentence has ended.
A language the model's own list doesn't have stops the transcript with a message rather than
falling back to "auto", which is what FluidAudio would do. It's a streaming model used a stretch
at a time like the others (each stretch starts afresh), and gives each word's time, so shared
lines are split between voices. Its punctuation is left out of those times: it writes a full stop
or a danda late, sometimes once the next person has begun, and a word stretched to reach it went
to the wrong voice. Its repository holds eight builds; Oatcake fetches one, every language's
letters at 2.24 seconds a step (`multilingual/2240ms`, 665 MB), with the encoder FluidAudio
0.18.4 added for the M2 and M3 Neural Engines, into Oatcake's own models folder at a fixed commit.
The other languages the model lists aren't offered: Parakeet or SenseVoice already covers most
of them, and the rest (Turkish, Vietnamese, Norwegian, and Hebrew and Thai, which its makers say
need more training) haven't been checked.

Checked with synthesised speech (`say`), not real calls, except where it says:

- **Bark 3.0 Clean** wrote the English test passage exactly, with punctuation. On LibriSpeech its
  makers measure it a little behind Parakeet v3 (4.66% of words wrong on test-other, to 4.12%);
  it's meant for conversation, which LibriSpeech isn't. The verbatim Bark 3.0 isn't offered: it
  wrote the same passage without capitals or punctuation.
- **SenseVoice** got the Chinese and Japanese test sentences nearly right, with a word or two
  misheard (迁移 as 签移), the Korean with a repeated syllable, and English noticeably worse than
  Parakeet ("morning oil" for "morning all").
- **Nemotron** was measured before it was built (#188, 12 December 2026) on the whole FLEURS test
  sets, people reading Wikipedia sentences aloud: 11.4% of words wrong in Arabic (428 clips) and
  14.6% in Hindi (418), with the language given and numbers written as words counted as errors.
  Its makers measure 12.0% and 6.8%, with their own tidying of the text. On ten English clips it
  got 11.0% of words wrong to Parakeet's 2.3%, so it isn't offered for English. Only one Arabic
  sentence in five and two Hindi ones in five came back with any punctuation. With punctuation
  left out of the word times, every one of 184 Arabic and 315 Hindi words in pairs of clips
  joined end to end went to the right speaker; its words start about 0.3 seconds late.
  In Oatcake itself (18 December 2026, an M5 Max): 24 of those clips of each language as one
  made-up call got 7.1% of 482 Arabic words and 12.3% of 657 Hindi words wrong, counted the same
  way, all in the right script, and the five-minute Hindi one took 10 seconds to process, voices
  included. Made-up calls where the next person starts 0.2 seconds after the last (a macOS
  voice and a recorded one in Arabic, two macOS voices in Hindi) had every line change voice at
  the right word. FLEURS is clean, read, standard speech: a real call, and dialect, will be harder,
  and no real call in either language has been tried.

## Search by meaning

Ask and the search field find meetings by what they're about as well as by their words, once a
small second model is on this Mac: Google DeepMind's **EmbeddingGemma 2** (Apache-2.0), as
llama.cpp's own GGUF conversion (ggml-org/embeddinggemma-2-GGUF, Q8_0, 0.3 GB) at a fixed revision
(`LocalModels.embedding` in `Sources/OatcakeCore/Meaning.swift`). It writes nothing: it turns a
piece of text into 768 numbers, and two texts about the same thing get numbers close together,
whatever words they use.

- **When it comes.** With Oatcake's own language model, by the same download and checks (its
  SHA-256 when it arrives and before it's started, Ollama's identical file if Ollama has it): once
  the language model is here, after its download, or at the next launch on a Mac that already had
  it. It isn't one to choose, and there's no switch for it. With a server of your own, it isn't
  fetched, and Ask and search find meetings by their words, as before (Settings › Models › Search
  by meaning says so); one that's on this Mac already is still used, here on the Mac. Until it's
  here, they work by words alone.
- **What it reads.** Each meeting's summary, cut at its headings (small sections together, without
  your notes), and its transcript, in whole turns packed to about 1,000 characters, without times
  or bold; a turn longer than that is cut between sentences. Not notes or to-dos. Each piece is
  read with its meeting's title (`title: … | text: …`, as the model's makers ask), and a question
  or search as one looking for what answers it (`task: search result | query: …`). A meeting is as
  close to a question as its closest piece.
- **The index.** What it works out goes in `meaning-index.bin` in Oatcake's data folder (only your
  account can read it), worked out from the Markdown and never written into the Meetings folder.
  After every read of the Meetings folder (a meeting saved, edited, renamed, moved or trashed, in
  Oatcake or Finder), Oatcake looks at each meeting's summary, transcript and `meeting.json` on the
  disk, reads again only those that changed, and gives the model only the pieces whose text is new:
  a renamed or moved meeting costs nothing to work out again, a new title (part of each piece)
  costs that meeting's pieces. A meeting that has gone takes its numbers with it. Settings ›
  Models › Search by meaning shows how far it has got. Nothing is worked out while a call is
  recorded: the rest waits until the call ends.
- **What runs it.** A second llama.cpp server, from the same build as the language model's, for
  this model alone (`--embedding`, a 2,048-token window, each text read in one step), so a
  question never waits for a summary to get its numbers, nor the language model for it. It's
  started when there's something to work out, stopped after ten minutes with nothing to do, and
  not kept while a call is recorded (Ask and search find meetings by their words then), unless
  [related meetings](how-it-works.md#related-meetings-during-a-call) are being looked for: then
  it goes only after ten minutes with nothing to do, and the first look that needs it holds it
  until the live transcript stops. The index waits for the call to end either way. Its note
  of its process and its log are `embedding-server.pid` and `embedding-server.log` in Oatcake's
  data folder; it goes when Oatcake does, as the language model's does. It works on one request
  at a time, a few pieces in each, and a question or search goes before the index's next one.
- **How Ask ranks.** Every meeting in Ask's scope (Home, a folder, a person, or beyond the open
  meeting) is placed by its words (how well it matches the search the model chose, as before) and
  its meaning (how close it is to the question) together: 0.3 for the words, as a share of the
  best match's, and 0.7 for the meaning, as a share of the way from the least close to the closest.
  The five at the top are read, as before; one found by its meaning alone is given its transcript's
  piece nearest the question. Measured in December 2026 on a real library of 153 meetings, with 22
  questions each answered by one meeting, each asked three times (#181): the answering meeting was
  among the five read 44 times in 66, against 16 by the words alone. Given two or three of the
  answering meeting's own words instead of a question, all 22 still found it (20 of them first,
  as by the words alone). One question lost its answering meeting (3 times in 66): it matched the
  words, second, but was far from the question in meaning. The mix and its weights were chosen
  from the same measurement (0.3 and 0.5 for the words found the same number).
- **A first question from Home** skips the model's search: the question's own words (the first
  four of four letters or more that aren't common ones) stand in for its phrases. On the same 22
  questions that found the answering meeting 45 times in 66, against 44 with the model's phrases,
  and the five to read were ready 0.33 seconds after the question was asked, with the language
  model already loaded (the median; 0.43 at most), where the model's phrases had taken a median
  of 5.8 seconds before that (Gemma 4 26B, reasoning on, M5 Max). A follow-up, a question beside
  a meeting (where the model also says whether to look beyond it), and any question while meaning
  can't help still have the model choose. On 11 follow-ups that lean on the question before, the
  model's phrases found the answering meeting 31 times in 33, and the follow-up's own words 27.
  These count whether the answering meeting was among the five read, not which of its lines the
  model was given. Those are its transcript's piece nearest the question and, sharing the
  summary's room, up to eight lines where one of those words is said (the name a line starts
  with doesn't count). Answers haven't been measured with them.
- **How search shows it.** Under the meetings with the words, up to five others close in meaning
  to them, closest first, if any is close enough: a cosine of 0.68 or more (`meaningSearchFloor`).
  This model puts any search between about 0.6 and 0.8 from any meeting, so the floor is high: on
  the same library, 15 searches for things no meeting was about came no closer than 0.65, and the
  search phrases Ask's model chose for the 22 questions, typed as searches, found something at
  0.68 or closer 103 times in 117, about four meetings each.
- **Related meetings during a call.** What was said in the call's last minute is placed by its
  words against every earlier meeting, as Ask places them, and the best is shown only if it's also
  close in meaning: a cosine of 0.803 or more (`relatedMeetingsFloor`), higher than search's.
  Measured in December 2026 by replaying 37 recorded calls (31 hours) from the same library through
  it, as their live transcripts had them, each against the meetings before it (#381): 51 meetings
  were shown, 1.6 an hour, a median of one a call (four at most); 10 calls had none; the first came
  a median of 16 minutes in. Judged by hand against what was being said at the time, 44 of the 51
  were about the same matter and added something to it (five of those were close calls), and 7
  shared its subject but not the matter; none were about small talk. Favouring recent meetings was
  tried on the same calls and left out: every way of doing it lost meetings judged useful (showing
  none older than 60 days, for one, lost 4 of them to drop 3 of the others), and the older meetings
  shown were judged useful as often as recent ones. On an M5 Max a look took a median of 0.016
  seconds (0.019 for 95 in 100). The words in each meeting are counted at a call's first look
  (0.17 seconds for the 153 meetings) and kept until the call ends, about 3 MB, and counted again
  only for a meeting that changes: placing a look's words takes 5 milliseconds, where counting
  them through every meeting's text each time took 0.2 seconds. The model's part is a question's.
- **What it costs.** On an M5 Max: the server starts in under a second and takes about 0.5 GB
  (0.1 GB of its own; the rest is the model's file, which macOS can let go of and read again). The
  153 meetings took 116 seconds to read the first time, 8,159 pieces, and the index is 25.7
  MB. After that, finding that nothing has changed took 6 milliseconds, a question's numbers 25,
  and Ask's ranking took no longer than by the words alone (0.40 seconds over the 153, most of it
  counting the words). A slower Mac takes longer; it wasn't measured. No piece came near the
  window: the longest was 396 tokens.

## Accuracy


On two AMI meetings with four known speakers (ES2004a and IS1009a, 14–17 minutes each),
FluidAudio found all four people both times and gave 76–78% of speech to the right voice; the
Electron version's sherpa-onnx pipeline found five at 59% on the same audio and scoring.
Voiceprints from one meeting scored 0.85–0.95 against the same person in another (ES2004c) and
at most 0.34 against anyone else; a match needs 0.6 and a lead of 0.1 over the next person.
Expect to merge a split voice now and then, and to mark a voice "mixed" when two people sound
alike.

From one microphone on the table rather than everyone's headsets (what
[several people on the microphone](how-it-works.md#several-people-on-the-microphone) is for), on
three AMI meetings of four people each (ES2004a, IS1009a and ES2004c), the right four voices were
found every time, and 94–97% of the speech went to the right voice against 96–98% from the
headsets (counted over the time when one person speaks and has a line, so not comparable with the
76–78% above). Transcription suffers: more words were missed or wrong in every meeting, and the
quietest people lost the most.

| Word error rate | Headsets | Table microphone |
|---|---|---|
| ES2004a | 22.4% | 37.3% |
| IS1009a | 25.4% | 30.9% |
| ES2004c | 20.1% | 23.5% |

Fingerprints kept from the table microphone matched the same person in another meeting's at
0.85–0.94 (anyone else 0.47 at most), and ones kept from headsets matched them at 0.74–0.84, so
people Oatcake knows from calls are recognised in a room, and so are you once it has your voice.
With two of ES2004a's people on a call (their own headsets as the call audio) and the table
microphone hearing all four, the two in the room were the microphone's only voices: the voices
that echoed the call scored 0.78–0.90 against the call voices they echoed, and the people in the
room 0.29 at most, except for one of them who was also faintly on the call side's headsets.

The live transcript names voices one line at a time, by the same rule. Replaying ES2004c (39
minutes) as a call, with voiceprints from ES2004a, 91% of the speaking time was named right and 1%
wrong (a line two people shared). With nobody known and one line of 4 s or more named by hand for
each person, 91% was right and none wrong; when the lines named were only 2 s, 75% was right.
Lines under 2 s mostly stay unnamed. Fingerprinting the lines took 15–22 ms each, about 6 s of CPU
over the 39 minutes, and the helper used about 180 MB more memory at its peak. It fingerprints one
window at a time: at FluidAudio's default of 32, its peaks reached 650 MB.
