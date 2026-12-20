# CmdFlip ⌘

**Switch keyboard language with a single tap of `Right Command`.** A small background agent for macOS, written in Swift 6. It has no menu bar icon, no Dock icon and no windows.

![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)
![Platform: macOS 14+](https://img.shields.io/badge/platform-macOS%2014%2B-lightgrey.svg)
![Swift 6](https://img.shields.io/badge/Swift-6-orange.svg)

CmdFlip does three things:

1. **One tap of `Right ⌘` switches to the next keyboard input source.** `Left ⌘` is never touched, so your shortcuts keep working.
2. **A small dot shows when the keyboard is English.** A subtle blue dot sits just under the blinking text cursor while an English layout is active. It appears as soon as you focus a text field, even before you type, and disappears when you switch to Persian or another non-English layout.
3. **Each switch plays a sound.** Switching to English plays a mechanical click; switching to Persian (or another non-English layout) plays a soft glass note. The sounds are rendered with [Cuelume](https://cuelume.dev).

---

## Table of contents

- [Features](#features)
- [How it works](#how-it-works)
- [Requirements](#requirements)
- [Installation](#installation)
- [Permissions](#permissions)
- [Usage](#usage)
- [Configuration](#configuration)
- [Project structure](#project-structure)
- [Troubleshooting](#troubleshooting)
- [Privacy](#privacy)
- [Uninstall](#uninstall)
- [License](#license)

---

## Features

- **No UI at all.** CmdFlip runs as an accessory app (`LSUIElement`), so it has no menu bar icon, no Dock icon and no `⌘ Tab` entry.
- **Ignores chords and long presses.** CmdFlip switches only on a clean tap of `Right ⌘` released within 300 ms. Nothing happens if, during the tap:
  - you press a key with it (`Right ⌘ + C`)
  - `Left ⌘`, `Shift`, `Option`, `Control` or `Fn` is also held
  - you click, or scroll
  - you hold the key for longer than 300 ms
- **Cycles through all your input sources.** Each tap moves to the next enabled, selectable keyboard input source, in the order macOS lists them. With two layouts, such as English and Persian, it simply flips between them.
- **English caret dot.**
  - The dot sits under the text cursor while an English layout (U.S., ABC, British, Australian, Canadian or any `en` layout) is active.
  - It follows the cursor as you type and appears in empty, freshly focused fields.
  - It hides while you scroll, drag or move or resize a window, and appears again when things settle.
  - The dot can't take focus (`canBecomeKey = false`), lets clicks pass through (`ignoresMouseEvents = true`), and is hidden from screenshots, screen recordings and screen sharing (`sharingType = .none`).
- **Little background work on non-English layouts.** While an English layout is active, a 0.25 s timer keeps the dot in sync. On a non-English layout the timer stops and the dot is hidden, so CmdFlip only waits for events.
- **Sound and haptic feedback.** Each successful switch plays a short sound you can configure. On hardware that supports it, such as a Force Touch trackpad, you also feel a light haptic tap.
- **Starts automatically.** A LaunchAgent (`~/Library/LaunchAgents/com.alireza.cmdflip.plist`) starts CmdFlip at login and restarts it if it quits.

## How it works

```text
 Right ⌘ tap (≤ 300 ms, no other keys / mouse / modifiers)
        │
        ▼
 RightCommandDetector ── NSEvent flagsChanged global monitor + IOKit device masks
        │                + CGEventSource "recent activity" check
        ▼
 InputSourceSwitcher ─── TISCreateInputSourceList → TISSelectInputSource(next)
        │
        ├──► CuelumeAudio ───── pooled AVAudioPlayer plays the theme / voice .wav
        ├──► Haptic feedback ── NSHapticFeedbackManager (.alignment)
        └──► InputCaretInspector
                   │  AXObserver on the frontmost app (focus, selection, value,
                   │  window move/resize) + global key/mouse/scroll monitors
                   ▼
             AXInputHelpers ── find the focused editable field, compute caret rect
                   │
                   ▼
             CaretDotHUD ───── tiny click-through NSPanel drawn under the caret
```

CmdFlip also watches the system notification `kTISNotifySelectedKeyboardInputSourceChanged`. The dot therefore stays correct when you switch layouts some other way, such as from the menu bar or with `Ctrl + Space`.

To read the cursor position in Electron/Chromium apps, CmdFlip sets `AXManualAccessibility` on the frontmost app. Secure text fields (`AXSecureTextField`) are skipped, so no dot is drawn in password fields.

## Requirements

| Requirement | Details |
| --- | --- |
| macOS | 14.0 (Sonoma) or later (`LSMinimumSystemVersion`) |
| Hardware | Apple Silicon or Intel. `swiftc` builds for the machine you build on. |
| Toolchain | Xcode Command Line Tools with a Swift 6 compiler (`xcode-select --install`) |
| Node.js + npm | Needed at build time only, to install the [`cuelume`](https://www.npmjs.com/package/cuelume) package (`^0.2.8`) and render the sound files |
| Keyboard layouts | At least two keyboard input sources enabled in **System Settings → Keyboard → Text Input** |

## Installation

```zsh
git clone https://github.com/helloalihaji/CmdFlip.git
cd CmdFlip
./install.sh
```

Run `./install.sh` again later to update. The script does the following:

1. Runs `npm install cuelume` if `node_modules/cuelume` is missing.
2. Runs `node scripts/render-cuelume.mjs`. The script renders the sound themes to 48 kHz `.wav` files in `Resources/Sounds/`, a folder git ignores.
3. Compiles `Sources/*.swift` with `swiftc -O -swift-version 6` into `build/CmdFlip.app` and copies the sounds into the bundle.
4. Signs the app ad hoc (`codesign --sign -`) and copies it to `~/Applications/CmdFlip.app`.
5. **Resets the Accessibility permission** for `com.alireza.cmdflip`. You'll need to turn it on again after every install or update; see [Permissions](#permissions).
6. Writes the LaunchAgent (`RunAtLoad`, `KeepAlive`), loads it and starts CmdFlip.

To render the sounds again without rebuilding, run `npm run render-sounds`.

## Permissions

CmdFlip asks for only one permission: **Accessibility**. It uses it to find the focused text field and the cursor position for the English dot.

- On first launch, macOS shows the Accessibility prompt. Turn on **CmdFlip** in **System Settings → Privacy & Security → Accessibility**.
- CmdFlip checks every second whether the permission has been granted, and starts showing the dot as soon as it has. You don't need to restart it.
- Because `install.sh` resets the permission and signs ad hoc, you need to turn it on again after each reinstall.
- Language switching with `Right ⌘` uses a global `flagsChanged` monitor. If switching doesn't work, check that CmdFlip is turned on under Accessibility.

To stop the automatic prompt (for example on a machine where you grant access another way), run:

```zsh
defaults write com.alireza.cmdflip promptAccessibility -bool false
```

## Usage

| Action | How |
| --- | --- |
| Switch to the next keyboard layout | Tap `Right ⌘` once and release within 300 ms |
| Use shortcuts normally | Hold `⌘` and press a key. CmdFlip ignores chords. |
| See which layout is active | A blue dot under the cursor means English. No dot means a non-English layout. |

## Configuration

There are no settings windows. Change settings with `defaults`; they take effect right away, with no restart needed.

```zsh
# Sound for switching to Persian / non-English (glass | bubble | chime | ping)
defaults write com.alireza.cmdflip faVoice glass

# Sound theme for switching to English (mech | default | press | bubble)
defaults write com.alireza.cmdflip theme mech

# Volume (0.0 – 1.0), or turn sounds off entirely
defaults write com.alireza.cmdflip volume -float 0.8
defaults write com.alireza.cmdflip enabled -bool true

# English caret dot: on/off, size (2.5 – 8.0 pt), opacity (0.15 – 1.0)
defaults write com.alireza.cmdflip dotEnabled -bool true
defaults write com.alireza.cmdflip dotSize -float 3.6
defaults write com.alireza.cmdflip dotOpacity -float 0.62
```

| Key | Type | Default | Notes |
| --- | --- | --- | --- |
| `enabled` | bool | `true` | Turns all switch sounds on or off |
| `volume` | float | `1.0` | Limited to 0.0–1.0. `0` mutes. |
| `theme` | string | `mech` | English sound: `mech`, `default`, `press`, `bubble`. Unknown values fall back to `mech`. |
| `faVoice` | string | `glass` | Non-English sound: `glass`, `bubble`, `chime`, `ping`. Unknown values fall back to `glass`. |
| `dotEnabled` | bool | `true` | Shows or hides the English caret dot |
| `dotSize` | float | `3.6` | Limited to 2.5–8.0 |
| `dotOpacity` | float | `0.62` | Limited to 0.15–1.0 |
| `promptAccessibility` | bool | `true` | Whether to show the system Accessibility prompt at launch |

To go back to the defaults, delete the keys: `defaults delete com.alireza.cmdflip`.

## Project structure

```text
CmdFlip/
├── Sources/
│   ├── CmdFlip.swift              # entry point, Right ⌘ detector, input-source switching
│   ├── CuelumeAudio.swift         # preloaded AVAudioPlayer pools, theme/voice selection
│   ├── InputCaretInspector.swift  # AX observers, event monitors, dot refresh scheduling
│   ├── AXInputHelpers.swift       # focused-field detection and caret-rect calculation
│   └── CaretDotHUD.swift          # click-through, screen-share-hidden dot panel
├── Resources/Info.plist
├── scripts/render-cuelume.mjs     # renders Cuelume sounds to Resources/Sounds/*.wav
├── package.json                   # cuelume dependency + `npm run render-sounds`
├── install.sh
└── uninstall.sh
```

## Troubleshooting

- **Tapping `Right ⌘` does nothing.**
  - Make sure at least two keyboard input sources are enabled.
  - Make sure CmdFlip is turned on under **Accessibility**. You need to turn it on again after every `./install.sh`.
  - Check that the tap is short (300 ms or less) and that no other key or modifier is held.
- **The dot doesn't appear.**
  - Make sure the current layout is English and `dotEnabled` isn't `false`.
  - Some apps don't report the cursor position through Accessibility. In those apps the dot can't be shown.
  - Password fields never show the dot.
- **No sound.**
  - Check `enabled` and `volume`.
  - Make sure the sounds were rendered: `ls ~/Applications/CmdFlip.app/Contents/Resources/Sounds/` should list `.wav` files. If it doesn't, check that Node.js and npm are installed and run `./install.sh` again.
- **Check that it's running:**
  ```zsh
  launchctl print gui/$(id -u)/com.alireza.cmdflip | head
  log stream --predicate 'subsystem == "com.alireza.cmdflip"'
  ```

## Privacy

- CmdFlip makes no network requests and has no telemetry. It reads keyboard events only to detect the `Right ⌘` tap, and it uses Accessibility only to find the text field and cursor position. It never reads or stores what you type.
- Logs go to the macOS unified log (subsystem `com.alireza.cmdflip`). They contain only input-source IDs and errors.
- The only network access happens at build time, when `npm install cuelume` downloads the sound library.

## Uninstall

```zsh
./uninstall.sh
```

This stops CmdFlip and removes the LaunchAgent and `~/Applications/CmdFlip.app`. To also remove the settings and the Accessibility entry:

```zsh
defaults delete com.alireza.cmdflip
tccutil reset Accessibility com.alireza.cmdflip
```

## License

MIT. See [LICENSE](LICENSE).

Sound synthesis uses the [`cuelume`](https://www.npmjs.com/package/cuelume) npm package, which is a separate project under its own license.
