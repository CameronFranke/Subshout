# subshout

Native macOS dictation: hotkey → local Parakeet ASR → paste at cursor.
Apple Silicon only. Everything runs on-device: no accounts, no cloud, no
telemetry.

## Install

```bash
git clone git@github.com:CameronFranke/Subshout.git
cd Subshout
./install.sh
```

`install.sh` builds a relocatable Python daemon bundle, builds
`subshout.app`, copies it to `/Applications`, strips quarantine metadata,
ad-hoc signs when possible, and launches the app. First install can take
several minutes because it builds the bundled Python environment. The first
recording may also download Parakeet weights (~1.2 GB).

Grant **Microphone**, **Input Monitoring**, and **Accessibility** when macOS
asks. `install.sh` opens the Input Monitoring pane because macOS often requires
adding local unsigned apps there by hand. Default hotkey: **double-tap left ⌥
(Option)**. Rebind it from the menu bar icon → Settings → Hotkey.

For a non-launching install smoke test, use `./install.sh --no-launch`.

Uninstall:

```bash
./uninstall.sh
```

Use `./uninstall.sh --purge` only if you also want to remove cached Parakeet
model weights from `~/.cache/huggingface`.

## Requirements

- macOS 13 Ventura or newer
- Apple Silicon Mac (M1 or newer)
- Xcode command-line tools (`xcode-select --install`)
- [`uv`](https://github.com/astral-sh/uv)
- Disk space: roughly 1.5–2 GB for the bundled app plus model weights
  downloaded on first model load (the low-memory default is much smaller than
  the optional 0.6B/1.1B models)

## What it does

Press the hotkey to start recording, speak, press again to stop. subshout
captures microphone audio, transcribes it locally with NVIDIA Parakeet via
[`parakeet-mlx`](https://github.com/senstella/parakeet-mlx), writes the text to
the clipboard, and posts ⌘V into the frontmost app.

Default trigger mode is **toggle**. The default transcription model is the
low-memory 110M option; the 0.6B and 1.1B models trade substantially more
unified memory for accuracy. Settings also support **hold-to-talk**, custom
hotkeys, model selection, start/stop sounds, login-item control, and resetting
the floating level pill position.

Choose an input in **Settings → Microphone**. **System Default** follows your
Mac's current input; choosing a specific microphone affects only subshout and is
remembered across launches. Changes apply to the next recording. If the saved
microphone is disconnected, subshout uses the system default and shows a notice
in Settings and the menu. Reconnecting it restores the selection on the next take.

## Custom vocabulary

In **Settings → Vocabulary**, click **Add entry**. Enter a word or phrase in
**Heard as**, optionally fill **Replace with**, then click **Save**. Use the
minus button to remove a row. Saved terms are favored starting with the next
transcription; no model change or daemon restart is needed. Everything stays
on-device.

Use this for names, project names, and specialist terms. Up to 128 unique
entries are supported, each at most 256 UTF-8 bytes in the exported format.
Whitespace is normalized and duplicate entries are combined. A blank replacement
favors the term without forcing spelling or capitalization. For an alias,
enter `sub shout` on the left and `Subshout` on the right. The left
side is boosted, then matching whole phrases are replaced after recognition,
ignoring case. The longest match wins at a given position and replacements are
not applied recursively. Use phrases the model actually transcribes: these
aren't phonetic instructions, and ambiguous phrases will also be replaced.

**Import** adds entries from a UTF-8 plain text file (up to 64 KB) to the draft;
review it before saving. **Export** writes the normalized draft in the same
format: one term per line, or `sub shout => Subshout` for an alias. Only
import trusted dictionaries: aliases control what gets pasted.

Vocabulary uses beam decoding and can increase transcription time or favor an
incorrect term. Keep the list focused. To return to the original fast decoding,
clear the list and click **Save**.

### Learn from corrections

After dictating, open **Settings → Vocabulary → Corrections** (save any pending
vocabulary edits first). Enter a phrase from the last recognition, before
aliases, and its preferred spelling. Click **Remember**. After the same pair
is submitted for two different dictations, **Add to vocabulary** becomes
available. Only that button enables the alias for future dictation. This does
not edit text already pasted or monitor typing in other apps.

The latest recognition stays in memory until the next result or app exit.
Subshout saves up to 32 explicitly submitted pairs and their repeat metadata
locally, newest first. Use **Forget** to remove a pending pair. Pending pairs
are not exported. Manage approved aliases in the vocabulary editor. No audio
or full transcript history is saved by this feature.

## Permissions

macOS asks for three permissions:

- **Microphone** — used only while a recording is active. The CoreAudio engine
  is torn down after each take so Control Center should show the mic released
  within about a second.
- **Input Monitoring** — required for the global hotkey listener. subshout uses a
  listen-only event tap and does not modify normal key events.
- **Accessibility** — required for posting ⌘V after transcription.

If you grant Accessibility or Input Monitoring after the app is already running,
click the menu bar icon → **Re-install hotkey listener**, or quit/reopen
subshout. The menu tells you which permission is still missing.

## Troubleshooting

**Hotkey does nothing.**  Confirm both Accessibility and Input Monitoring are
enabled for `/Applications/subshout.app`, then use menu bar icon → Re-install
hotkey listener. If you just reinstalled a local build, remove/re-add subshout in
those privacy panes once so macOS refreshes the code identity.

**First recording is slow.**  The selected Parakeet model downloads on first
use, then the daemon warms it with a short silence transcription. Subsequent
recordings should be fast.

**It pasted into the wrong app.**  subshout pastes into whatever app is
frontmost when transcription finishes, the same as pressing ⌘V yourself. The
transcript remains on the clipboard so you can paste again manually.

**The pill is in a weird place.**  Drag it where you want it, or use menu bar
icon → Reset pill position.

**Daemon will not start.**  Check `~/Library/Logs/subshout/daemon.log`, then try
Restart daemon from the menu. Re-run `./install.sh` if the bundled daemon is
missing or corrupt.

## Paths

| Item | Path |
|---|---|
| Installed app | `/Applications/subshout.app` |
| Python daemon log | `~/Library/Logs/subshout/daemon.log` |
| Swift app log | Console.app subsystem `com.cameronfranke.SubShout` |
| Daemon socket | `~/Library/Application Support/subshout/daemon.sock` |
| User defaults | `defaults read com.cameronfranke.SubShout` |
| Bundled daemon | `/Applications/subshout.app/Contents/Resources/shout-daemon/` |

## Development

Useful commands:

```bash
uv sync
uv run pytest -m 'not integration'
cd mac && swift build --product SubShout
cd .. && scripts/run-dev.sh
```

Swift unit tests require full Xcode because they import XCTest:

```bash
cd mac && swift test --parallel
```

The production install path is:

```bash
./install.sh
```

Project status, remaining release work, and maintenance notes live in
[`TODO.md`](TODO.md). CI runs Python tests, Swift build/tests, and shellcheck on
push/PR.

## Architecture

```
┌────────────────────┐   spawn     ┌──────────────────────┐
│   subshout.app     │ ───────────▶│ shout-daemon (Python)│
│   Swift / SwiftUI  │             │ parakeet-mlx + MLX   │
│                    │ ◀── UDS ───▶│ asyncio server       │
└────────────────────┘ framed JSON └──────────────────────┘
       │                                          ▲
       │ AVAudioEngine                            │
       │ → 16 kHz mono float32 PCM ───────────────┘
```

Wire protocol: 4-byte big-endian header length → UTF-8 JSON header containing
`payload_len` → optional binary payload. See
[`shout_daemon/protocol.py`](shout_daemon/protocol.py) and
[`mac/Sources/SubShout/WireProtocol.swift`](mac/Sources/SubShout/WireProtocol.swift).

## Naming

User-facing name: **subshout**. Internal identifiers keep camel/snake case:
bundle ID `com.cameronfranke.SubShout`, Swift target `SubShout`, Python package
`shout_daemon`, Python CLI `shout-daemon`.

## License

MIT — see [LICENSE](LICENSE).

## Credits

- [`parakeet-mlx`](https://github.com/senstella/parakeet-mlx) by Senstella
- NVIDIA Parakeet TDT model weights
- [`mlx-community`](https://huggingface.co/mlx-community) MLX ports
- [`python-build-standalone`](https://github.com/indygreg/python-build-standalone)
