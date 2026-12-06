# LocalSend for Omarchy (NobleDoodle fork)

![LocalSend panel with an incoming request, next to its Settings view](preview.png)

A native Omarchy Shell integration for [LocalSend](https://localsend.org/) that runs entirely in the background. Discover devices, choose files or clipboard text, review incoming requests, and track transfers without opening the LocalSend GUI.

## Features

- Bar icon from the bar's icon font, with an off state
- Receiver on/off switch (panel header, right-click, or `o`)
- Official colored LocalSend icon inside the panel
- Nearby-device discovery over LocalSend protocol v2.2
- File, folder, and clipboard-text sharing
- Explicit Accept and Decline controls for incoming requests
- Desktop notifications for new requests
- Live transfer progress, history, errors, and cancellation
- Incoming clipboard text copied with `wl-copy`
- Incoming files saved to the XDG Downloads directory
- TLS certificate pinning and a private Unix management socket
- No LocalSend GUI, TUI, or tray process

## Install

Quit any running LocalSend GUI first, and remove the original plugin if you have it (`omarchy plugin remove bredda.localsend --yes`), because each runs a receiver on port `53317`. Then run:

```bash
omarchy plugin add https://github.com/NobleDoodle/omarchy-localsend --enable --yes
```

The plugin appears in the right side of the bar by default. On first use, its reviewed launcher downloads the checksum-pinned x86-64 controller from this fork's attested GitHub release. Rust is not required for installation, and the verified controller is reused while offline.

Runtime requirements:

- Omarchy 4.0 or newer, which provides the shell, file picker, and notification helpers
- x86-64 Linux with glibc 2.39 or newer
- `curl` for the initial HTTPS artifact download
- `coreutils` for the bounded download and size/SHA-256 verification
- `util-linux` for `setpriv`
- `wl-clipboard` for `wl-copy` and `wl-paste`
- Local network access to TCP and UDP port `53317`

The LocalSend application is not required. This plugin does not modify user configuration.

To update later:

```bash
omarchy plugin update io.github.nobledoodle.localsend --yes
```

## Remove

```bash
omarchy plugin remove io.github.nobledoodle.localsend --yes
```

Removal stops the receiver and removes the plugin code. The persistent identity is intentionally retained so reinstalling does not change the device fingerprint. To reset that identity too, remove `$XDG_STATE_HOME/omarchy/localsend-controller`, or `~/.local/state/omarchy/localsend-controller` when `XDG_STATE_HOME` is unset.

## Use

1. Open the LocalSend bar panel.
2. Choose **Files**, **Folder**, or **Clipboard**.
3. Select a nearby device.
4. Accept or decline incoming requests directly in the panel.

Keyboard shortcuts while the panel is open:

| Key | Action |
| --- | --- |
| `o` | Turn the receiver on or off |
| `f` | Choose files |
| `d` | Choose a folder |
| `c` | Select clipboard text |
| `1`–`9` | Send to the nearby device on that row |
| `a` / `n` | Accept / decline an incoming request |
| `x` or `Delete` | Cancel the active transfer, or else clear the selection |
| `r` | Search for nearby devices |
| `s` | Settings: `e` device name, `f` save folder, `t` hide after inactivity, `w` hide while locked, `o` open on request, `n` notifications, `x` reset, `s` back |
| `?` | About: `g` source, `i` report an issue, `u` upstream, `?` back |
| `Esc` | Leave the name field or view, then close the panel |
| `Tab` | Move to the neighboring bar panel |

The device name is the one set in Settings. Without one, the receiver uses the alias from an existing LocalSend installation, or else the machine hostname.

## About this fork

This is a fork of [cryptobredda/omarchy-localsend](https://github.com/cryptobredda/omarchy-localsend) with the fixes below. They were found by a full security and reliability review of upstream `52ddbdd`; the review turned up no serious security problems. The fixes are also offered upstream as a pull request. This fork has its own plugin id, `io.github.nobledoodle.localsend` (upstream is `bredda.localsend`). Both would run a receiver on port 53317, so install one, not both: remove upstream first with `omarchy plugin remove bredda.localsend --yes`.

## Fixes in this fork

| Fix | Upstream | What changes for you |
| --- | --- | --- |
| **The controller no longer crashes when the shell restarts.** The daemon wrote events with `println!`. When `omarchy-shell` exited or restarted, that write failed on the closed pipe and panicked. The panic message then failed on the closed stderr too, and the double panic aborted the process (SIGABRT, a core dump every time). Writes now report failure instead of panicking, and a closed stdout shuts the daemon down cleanly. | [#6](https://github.com/cryptobredda/omarchy-localsend/issues/6) | No core dumps in `coredumpctl` after shell restarts. |
| **No more polling every 1.5 seconds.** The panel asked for a fresh snapshot every 1.5 s even when closed. Each request started the bash launcher, which re-hashed the 6.8 MB controller, plus a new controller process: about 40 process launches a minute. Now the daemon prints a `changed` event when something happens, and the panel refreshes on it. A 15 s fallback poll remains, and polling is fast only during an active transfer. | — | Less background CPU use and fewer wakeups on battery. |
| **Received text messages no longer look like lost files.** A LocalSend text message is copied to the clipboard on Accept and never saved. The activity list showed it as a `<uuid>.txt` file marked COMPLETE, next to "Incoming files save to ~/Downloads". It now reads **Text message · COPIED**. | [#13](https://github.com/cryptobredda/omarchy-localsend/issues/13) | The text is in your clipboard, as before; the list now says so. |
| **The receiver starts on Omarchy releases that hide `__sourceDir`.** Some 4.x releases (from 4.0.3) stripped the plugin's own directory from its manifest, so the receiver stayed on STARTING forever. The service now falls back to its own file location. Current Omarchy is not affected. | [#7](https://github.com/cryptobredda/omarchy-localsend/issues/7), [#10](https://github.com/cryptobredda/omarchy-localsend/issues/10) | Works on those older releases too. |

The fork runs its own controller release, [`controller-v2.0.4`](https://github.com/NobleDoodle/omarchy-localsend/releases/tag/controller-v2.0.4). This repository's release workflow built it from the tagged source on GitHub-hosted runners and published a build-provenance attestation. As upstream does, the launcher pins its exact size and SHA-256 in `controller-release.env` and checks both before every run. To check it yourself:

```bash
gh attestation verify localsend-controller-x86_64-unknown-linux-gnu \
  --repo NobleDoodle/omarchy-localsend \
  --signer-workflow NobleDoodle/omarchy-localsend/.github/workflows/release-controller.yml \
  --source-ref refs/tags/controller-v2.0.4
```

## Added in this fork

- **Receiver on/off switch.** The panel's first row is a switch. You can also right-click the bar icon or press `o` with the panel open. Off stops the controller completely: nothing listens on port `53317` and nothing is announced to the network. A pending request is declined and an active transfer is cancelled. The choice is kept across shell restarts in `$XDG_STATE_HOME/omarchy/localsend-receiver`.
- **Bar icon from the bar's own icon font.** The icon is now the Material Design broadcast glyph 󱜠, with 󱜡 when the receiver is off. It takes the same size, weight and color as the other bar icons. The urgent color and a slow pulse mark a waiting request, and the tooltip shows the receiver's state and how many devices are nearby.
- **Panel laid out like Omarchroma, with a key for everything.** A glyph header with Settings and About at its right, then rows that each show the key that works them: the receiver switch, Files, Folder and Clipboard, and every nearby device (digits `1`–`9` send to it). Accept, Decline, Cancel and Clear have keys too. Escape backs out of a view before it closes the panel.
- **Settings.** Device name (what nearby devices see), the folder received files save to, whether an incoming request opens the panel by itself (on by default), and whether it sends a notification. They are kept in `$XDG_STATE_HOME/omarchy/localsend-settings.json` and passed to the controller as arguments. A new name or folder restarts the receiver, so it is refused while a request or transfer is in progress. The name field exists only while you edit it, because an editable text field in the shell reads the clipboard on every change.
- **Hidden while you are away.** Two settings stop the receiver for you and bring it back when you return: **Hide after inactivity** (Off, 5, 10, 15, 30 or 60 minutes without keyboard or mouse input; a playing video counts as present, the way it keeps the screen on) and **Hide while locked** (on by default). A transfer already running finishes first. The receiver switch is left as you set it, and the bar icon shows the off glyph while hidden.
- **The panel opens for a request.** When a device asks to send you something, the panel opens on its own, on the main view, instead of only flashing the bar icon. Not while the screen is locked. Because it takes the keyboard, Accept and Decline (and `a` / `n`) wait one second after it opens, so a letter typed for another window cannot answer for you. Turn it off in Settings (`o`).
- **About.** Plugin and controller versions, port, fingerprint, license, and links to this fork and to upstream.

### Known, not changed

- While the receiver is on and you are present, it listens on TCP/UDP `53317` on every network and announces your device name. Nothing is ever accepted without your click. Turn it off on untrusted networks.
- Incoming requests show the alias the sender chose. Any device on the network can call itself "Alex's Phone", so accept only what you expect.

## Runtime Data

- Management socket: `$XDG_RUNTIME_DIR/omarchy-localsend.sock`
- Persistent identity: `$XDG_STATE_HOME/omarchy/localsend-controller/identity.pem`
- Verified controller cache: `$XDG_CACHE_HOME/omarchy-localsend/controllers/`
- Settings: `$XDG_STATE_HOME/omarchy/localsend-settings.json`
- Incoming files: the folder chosen in Settings, otherwise the XDG Downloads directory, normally `~/Downloads`

The socket and identity are created with mode `0600`. Incoming transfers are never accepted automatically.

## Build From Source

Requirements:

- Current stable Rust toolchain
- `qmllint` for QML validation
- Omarchy for manifest validation and runtime testing

Build the controller and SHA-256 checksum into `dist/`:

```bash
./scripts/build-controller
```

Run all local checks:

```bash
./scripts/check
```

Cargo output is kept under `$XDG_CACHE_HOME/omarchy-localsend/target` by default, outside the plugin tree. This avoids triggering Omarchy's recursive plugin watcher for every Cargo artifact.

## Release Verification

No compiled executable is committed to this repository. `bin/localsend-controller` is a readable Bash launcher, and `controller-release.env` pins one release tag, asset name, expected byte size, source commit, and SHA-256 digest. The launcher applies that byte ceiling while downloading, then verifies the exact size and digest before every execution and rejects modified or unexpected artifacts.

`.github/workflows/release-controller.yml` builds releases from tagged source using Rust 1.97.1 and actions pinned by full commit SHA. It publishes the checksum and a GitHub artifact provenance attestation. The regular CI workflow independently downloads that exact release, verifies its checksum and attestation against the expected workflow, tag, and source commit, and only then executes it.

## Architecture

`service/Receiver.qml` supervises one foreground controller process for the shell session. The launcher at `bin/localsend-controller` resolves the reviewed release and replaces itself with the verified executable. `widget/LocalSendBar.qml` is a thin per-monitor view that communicates with the service through short JSON RPC commands.

The Rust controller uses LocalSend's official core library at pinned commit `af0416be50770a97760f7070684bc667b759a15c`. It provides discovery, HTTPS transport, transfer decisions, progress, and cancellation without wrapping the interactive LocalSend CLI.

## License

MIT. LocalSend and the Rust dependencies retain their respective licenses.
