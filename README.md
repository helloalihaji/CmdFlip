# CmdFlip ⌘

Ultra-lightweight, zero-UI macOS background agent written in Swift 6:
1. **Single-Tap `Right Command`** switches your active keyboard language (`Left Command` stays 100% untouched for shortcuts).
2. **Subtle English Caret Dot:** Renders a tiny, calm blue dot directly underneath the blinking text cursor (`|`) **whenever your keyboard is English** — including immediately in empty inputs **before you start typing** — and vanishes the instant you switch to Persian.
3. **Distinct [Cuelume](https://cuelume.dev) Audio Cues:** Mechanical snap for English and warm glass note for Persian.

## Features
- **Zero UI Chrome:** No Menu Bar icon, no Dock icon, no `Cmd + Tab` entry (`0.0%` idle CPU on Persian).
- **Pre-Typing & Live English Dot:** Shows immediately on empty or focused inputs before typing a single character, glides with the blinking cursor as you type, and stays non-activating (`canBecomeKey = false`), click-through (`ignoresMouseEvents = true`), and hidden from screen recordings/shares (`sharingType = .none`).
- **Chord-Safe:** Never switches language on `Right Cmd + Key`, mouse clicks, or holds.
- **Auto-Start:** Runs automatically on login via `~/Library/LaunchAgents/com.alireza.cmdflip.plist`.

## Live Controls (No Restart Needed)

```zsh
# Switch Persian voice (glass | bubble | chime | ping)
defaults write com.alireza.cmdflip faVoice glass

# Switch English toggle theme (mech | default | press | bubble)
defaults write com.alireza.cmdflip theme mech

# Adjust volume (0.0 to 1.0) or mute sound
defaults write com.alireza.cmdflip volume -float 0.8
defaults write com.alireza.cmdflip enabled -bool true

# Tune or toggle the subtle English caret dot (size: 2.5..8.0, opacity: 0.15..1.0)
defaults write com.alireza.cmdflip dotEnabled -bool true
defaults write com.alireza.cmdflip dotSize -float 3.6
defaults write com.alireza.cmdflip dotOpacity -float 0.62
```

## Install / Update
```zsh
./install.sh
```

## Uninstall
```zsh
./uninstall.sh
```
