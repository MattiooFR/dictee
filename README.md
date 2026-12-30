# Dictée

[Download the Windows x64 beta](https://github.com/MattiooFR/dictee/releases/tag/windows-v0.2.0-beta.1)

**Windows user?** See the [Windows x64 beta guide (French)](windows/README.md).
Hold **F8** for French dictation. TinyASR is included; Cohere Transcribe 2 Nano, Whisper and Windows speech recognition are optional.
The beta still needs testing on a PC. The instructions below cover macOS.

Hold **Right ⌘**, speak and release. Pressing another key after the 250 ms
guard immediately transcribes the speech already captured. Earlier key
combinations remain ordinary shortcuts. Hands-free mode lets you type while recording.

Dictée runs locally on Apple Silicon Macs. Whisper, Cohere and TinyASR use French.
Parakeet detects the language. The installer downloads missing models.
Transcription runs offline.

*[Version française](README.fr.md)*

---

## What it does

- **Push-to-talk on Right ⌘** — a key macOS does nothing with when held alone,
  so there is no shortcut to sacrifice
- **Click-to-record** — click the edge pill to record hands-free; click again
  or press Right ⌘ to stop
- **History by default** — triple-tap Right ⌘ to open a searchable
  history window
- **A pill at the right edge** shows what's happening: a wave of bars rides up
  it while you speak

The model wakes after a 250 ms Right ⌘ hold, while audio is already recording.
Balanced mode clears the MLX cache after 60 seconds and stops the worker after
15 idle minutes. The menu bar microphone offers an always-ready mode and retry
for failed recordings. An orange pill means model preparation; black means
transcription. Startup and inference have separate timeouts (120 s / 30 s plus 0.5 s per
second of audio).

## Requirements

- **Apple Silicon Mac** — `mlx-whisper` is built on Apple's MLX framework and
  will not run on Intel
- **macOS 14** or later
- **Xcode** or the Command Line Tools (for `swift build`)
- [**uv**](https://github.com/astral-sh/uv) — `brew install uv`
- About 1.5 GiB of model allocations plus working buffers while active; memory
  depends on the recording. The default MLX cache budget is approximately 512 MiB.
- ~1.5 GB of disk for model weights, downloaded at installation only if missing.
  The runtime always uses the local Hugging Face cache in offline mode.

## Install

### 1. Create a self-signed code-signing certificate (once)

Keychain Access → menu **Certificate Assistant** → *Create a Certificate*:

- Name: `Dictee Dev`
- Identity Type: **Self Signed Root**
- Certificate Type: **Code Signing**

Verify with `security find-identity -p codesigning` — it should list
`Dictee Dev`.

> **Note the missing `-v`.** A self-signed root always reports
> `CSSMERR_TP_NOT_TRUSTED`, and `-v` filters it out. That is expected and
> harmless: trust is about *verifying* a signature, not producing one.
> `codesign` accepts the certificate fine.

**Why this matters.** macOS ties permissions (microphone, input monitoring,
accessibility) to the app's code identity, expressed as a designated
requirement:

```
identifier "com.dugmedia.dictee" and certificate leaf = H"<certificate hash>"
```

Bundle identifier plus certificate — never the binary hash. That is what lets
your permissions survive a rebuild. Signed ad-hoc, the app's only identity
would be its hash, and **all three permissions would reset on every build**.

### 2. Build and install

```bash
git clone https://github.com/MattiooFR/dictee.git
cd dictee
./install.sh
```

This builds the app, creates the Python virtualenv, installs a starter
vocabulary and registers a LaunchAgent so Dictée starts at login.

### 3. Grant three permissions

| Permission | Why | Where |
|---|---|---|
| Input Monitoring | Listen for Right ⌘ | Settings → Privacy & Security |
| Accessibility | Post the synthetic ⌘V | Settings → Privacy & Security |
| Microphone | Capture your voice | Dialog on first launch |

All three are requested **at startup**, never mid-dictation — a permission
dialog during push-to-talk would swallow your sentence.

While any is missing, the pill stays red and the app waits. **Nothing to
restart**: it re-checks every 2 seconds and starts on its own once you grant.
The log tells you which one is missing.

## Usage

Hold Right ⌘, speak, release. The pill at the right edge of the screen shows
the state:

| Pill | State |
|---|---|
| Thin grey bar, flush to the edge | Idle |
| Wider, lighter bar | Your mouse is hovering it |
| Dark band, wave of bars riding up | Listening |
| Dark band, slow ripple | Transcribing |
| Green checkmark | Paste shortcut sent or comparison completed |
| Grey pulse | Cancelled — tap too short, or nothing said |
| Red band | Error — details in the log |

The passive event tap preserves macOS shortcuts, including those that end a recording.

**Hands-free**: click the pill to start recording without holding anything.
Click again, or press Right ⌘, to stop. In this mode typing does not cancel.

**History**: triple-tap Right ⌘.

| Key | Action |
|---|---|
| Search field | Filters as you type, ignoring case and accents |
| Click a row | Copies the text |
| ▶ | Plays the dictation's audio |
| Waveform button | Copies the audio file: ⌘V in WhatsApp, Slack or Mail sends it |
| Drag a row | Drops the audio file into another app |
| ⏎ | Pastes it back into the app you came from |
| ⌫ | Deletes the entry |
| Esc | Closes the window |

Normal transcriptions are stored by default as JSON Lines in `~/.config/dictee/historique.jsonl`
(~200 bytes per dictation). Audio of successful dictations is kept for 7 days in
`~/.config/dictee/audios/`, named after the dictation, so you can replay it or
send it as is. Failed/pending WAVs
are stored privately in `~/.config/dictee/a-reessayer` for retry from the menu bar.
They expire after 24 hours; cleanup runs at startup and every minute while the
app runs, excluding the current job.

## Vocabulary

Whisper mangles words it has never seen: *netlinking* becomes *net linking*,
*Supabase* becomes *super base*. Seeding it with your own terms fixes this.

Edit `~/.config/dictee/vocabulaire.txt`, one term per line. Changes apply to the
next request without restarting. The worker keeps at most 60 complete terms
and 223 actual Whisper tokens, including the prompt prefix, and logs truncation.

## Using another language

Choose Parakeet for automatic language detection. The Whisper tokenizer and
decoder and the Cohere language option are in worker/backend.py. These
French settings are built into each deployed release.

## Privacy and recovery

Dictée replaces the clipboard and sends **⌘V** to the frontmost app without
checking the focused field. Keep the intended field in focus until paste completes.
If the shortcut cannot be sent, use **Copier la dernière dictée** in the
microphone menu within five minutes.
The operating system still receives shortcuts. Clipboard managers can retain pasted text.

**Session privée** disables new history, archives, comparison and retries.
Temporary WAVs are removed after processing or on the next launch after a crash.
Set retentionTexteJours in config.json to a number of days (1–36500) to expire
history. By default text is retained indefinitely. Audio exports expire after
ten minutes. Empty results preserve retry audio until its original expiry.

For encrypted, local backups without audio use the following commands.
Restoration requires a new directory and the original passphrase.

    swift run Dictee --sauvegarder ~/Dictee.bin
    swift run Dictee --restaurer ~/Dictee.bin ~/Dictee-restored

## How it works

```
 Right ⌘ ─▶ Dictee.app (Swift, LSUIElement agent)
              ├─ CGEventTap (passive)     listens for Right ⌘
              ├─ AVAudioEngine            audio + RMS level
              ├─ NSPanel (non-activating) the pill, clickable
              ├─ NSPasteboard + CGEvent   the paste
              ├─ JSONL history            ~/.config/dictee
              └─▶ Python worker (child process, stdin/stdout)
                    └─ mlx-whisper large-v3-turbo, model resident in RAM
```

The LaunchAgent starts the Swift app at login. The worker starts on demand and
can stop independently after inactivity. Commands and responses are JSON lines
with request IDs (`warmup`, `transcribe`, `purge`). Timed-out workers are stopped;
stale responses cannot fulfill a later request. WebRTC VAD skips silence and
trims long pauses with speech padding. Decoding uses at most two attempts.

Three design decisions worth knowing about:

- **The event tap is passive** (`listenOnly`), so Right ⌘ keeps working in
  every shortcut you already use.
- **The pill is a non-activating `NSPanel`** sized to its own shape. It
  receives clicks without stealing focus — which is what lets the synthetic
  ⌘V land in the app you were writing in — and it stays small enough not to
  swallow clicks meant for a scrollbar underneath.
- **Recording starts before the 250 ms guard**, so the first word is never
  clipped; the pill only opens once the guard passes, so a Right ⌘ shortcut
  does not make it flash.

## Development

    uv venv --python 3.11
    uv pip sync --python .venv/bin/python worker/requirements.lock
    swift build
    ./tester.sh rapide
    ./tester.sh modeles

The last command checks the three local models and creates the synthetic
fixture before running the strict tests. The quick suite needs no weights.

Each system-facing module has a standalone diagnostic subcommand, so you can
check one piece without the rest of the app:

```bash
swift run Dictee --test-micro          # VU meter, writes a 3 s WAV
swift run Dictee --test-clavier        # logs Right ⌘ presses
swift run Dictee --test-collage TEXT   # pastes TEXT after 3 s
swift run Dictee --test-pastille       # cycles through the pill states
```

The event tap, the pill rendering and the paste depend on the window server,
audio hardware and TCC state — they are verified by a manual checklist in
[README.fr.md](README.fr.md), not by automated tests. The code and comments
are in French.

## Known limitations

- Apple Silicon only
- French for Whisper, Cohere and TinyASR
- Advanced settings use a local JSON file
- Right ⌘ is not remappable without editing `Declencheur.swift`

## License

MIT — see [LICENSE](LICENSE).

## Configuration and measurements

`~/.config/dictee/config.json` supports `toujoursPret` (default false),
`inactiviteSecondes` (900), `purgeSecondes` (60), and `cacheMo` (512).
Always-ready mode changes live in the menu; restart to change numeric settings.
The cache budget is soft and does not include active model allocations.

Logs include startup, warmup, VAD, inference, attempt counts and MLX memory.
Release-to-paste timing ends when the synthetic paste is posted, not when the
other app has processed it. Dictated text is not written into these metrics.

```bash
.venv/bin/python -m pytest worker/tests -q -c worker/pytest.ini
./tester.sh modeles
```

`worker/requirements.lock` pins the Python environment. The installer builds a private release under ~/Library/Application Support/Dictee/versions,
checks installed package content and records locally trusted model hashes.
It reuses cached weights. Run ./install.sh --retour to switch back to the previous
LaunchAgent configuration if available. Logs rotate in ~/.config/dictee/dictee.log.

### Local model selection

The microphone menu → **Modèle local** switches between Whisper Large V3 Turbo
(the default), Parakeet TDT 0.6B v3, Cohere Transcribe 2 8-bit (2.6 GB), Cohere Transcribe 2
Nano 8-bit (565 MB) and Telegram's TinyASR (34 MB, runs on the CPU). The selection
persists and takes effect without restarting the app. Switching is allowed only
while idle; the previous worker exits before the next model loads.

Run `./install.sh tous` to install all five models and update the app, or
`./install.sh tinyasr cohere-nano` to add only the two latest ones.
Transcription remains offline after this explicit download. Custom vocabulary
is supported only with Whisper.

Measured on December 30, 2026 on an M5 Max with 232 real French dictations from
one speaker (67 minutes). Parakeet and Qwen3-ASR act as referees: only words they
agree on count, in the 192 dictations where they agree on 80% or more.

| Model | Wrong words | Median time per dictation |
|---|---|---|
| Cohere Transcribe 2 Nano | 2.4% | 73 ms |
| Whisper Large V3 Turbo | 3.9% | 253 ms |
| TinyASR | 4.1% | 124 ms |

The gap between Whisper and TinyASR is too small to call here. TinyASR's
[own benchmark](https://dkaraush.github.io/tinyasr/benchmark.html) puts Whisper
ahead in French (5.46% vs 8.82% on FLEURS).

**On an overloaded Mac**, a large model can take more than a minute to wake up. TinyASR
then takes over by itself, whichever model is selected: 1 second after you stop speaking
if the Mac is busy, 4 seconds otherwise, plus a tenth of the audio length, or at once if
the selected model fails. It runs inside the app, without Python or the GPU. The selected
model keeps loading and handles the next dictation. `./install.sh` installs TinyASR along
with Whisper.

TinyASR uses the bundled `worker/lib/libtinyasr.dylib`, built from a pinned commit
of the [official repository](https://github.com/dkaraush/tinyasr) (Apache 2.0) by
`worker/construire_tinyasr.sh`. Its hash is checked at every start.

Compare the same mono, 16-bit PCM, 16 kHz WAV locally:

```bash
.venv/bin/python worker/comparer.py /path/to/sample.wav \
  --modeles whisper cohere-nano tinyasr --repetitions 3
```

The JSON output separates startup, audio preparation, inference time, text and
MLX memory (MiB). Each model runs sequentially in its own process. See
[the French documentation](README.fr.md#choisir-et-comparer-les-modèles-locaux)
for configuration and installation details.

To compare directly in the app, enable **Mode comparaison (5 modèles)** in the
microphone menu and dictate normally. A window shows each transcript, startup
time, transcription time, and peak MLX memory. Models run sequentially and your
normal model is restored afterwards. Text is selectable for copying; comparison
results are not automatically pasted or added to history. Disable the mode to
resume normal dictation. **Voir la dernière comparaison** reopens the last
results during the current session.
