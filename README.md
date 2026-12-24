# Hermes Bar

A small bar at the top of the screen. Press **Ctrl+Space**, say what you want, and an AI does it on your desktop: opens apps, clicks, types, finds things, changes settings, or draws on the screen to show you where something is.

## You need

- Omarchy 4 (Hyprland with the Lua config)
- [Hermes Agent](https://hermes-agent.nousresearch.com/docs/), installed and signed in to a model that can **see images**
- A microphone. A graphics card with about 1.5 GB free makes speech recognition fast and accurate; without one a smaller model runs on the processor.

## Install

```
git clone https://github.com/sh0rt-c1rcu1t/hermes-bar
cd hermes-bar
./install.sh
```

It asks for your password to install packages, builds the speech recognizer, and downloads its model (about 875 MB, or 150 MB without a graphics card). Read `install.sh` first if you like: it is short. Remove everything with `./uninstall.sh`.

## Use

- **Ctrl+Space** opens and closes the bar. Talk, or click the text field and type (Enter, Esc or 30 seconds without typing gives the keyboard back).
- Pause as long as you need mid-sentence. It thinks while you talk but does nothing until you finish.
- Say "actually, ..." to change your mind, "stop" to stop. **Esc twice** stops the job, or closes the bar when idle.
- Move the mouse and it pauses, then looks again. **Super+Ctrl+Shift+Backspace** is the emergency stop.
- Simple things run instantly without the AI: "open the calculator", "close Chrome", "workspace 3", "volume 40", "12 times 19".
- The model name in the bar is a menu. Fast models such as Claude Haiku 5.5 feel best; bigger ones suit harder jobs. Each needs its own sign-in in Hermes (`hermes model`). Any other: `hermes-bar model PROVIDER MODEL`.

## Please know

- **It acts without asking.** Sending, posting, deleting and installing happen when you say so. It asks only before spending money, and before commands that could wipe a drive or break the system. It relies on the AI to recognise a purchase, so watch it at checkouts.
- **Privacy.** Speech is recognised on your PC. The text and pictures of your screen go to the AI provider you chose, starting when you pause, before you have finished. Close anything private first.
- The mic is on while the bar is listening and turns off after 90 seconds of quiet. While it is on, the PC does not auto-lock.
- It does nothing while the screen is locked, and will not type passwords.

## If something is wrong

| Problem | Try |
|---|---|
| Nothing appears | `journalctl --user -u hermes-bar -u hermes-bar-ui -n 30` |
| It does not hear you | Check the default microphone in your sound settings, then `systemctl --user restart hermes-echo-cancel` |
| "Speech recognition is not answering" | `journalctl --user -u hermes-bar-whisper -n 30`; for the processor version `./install.sh --cpu` |
| "That model is not available" | Sign in with `hermes model`, or pick another in the bar |
| It cuts in too early | Raise `END_S` and `LONG_S` near the top of `~/.local/share/hermes-bar/daemon.py`, then `hermes-bar restart` |

## How it works

`daemon.py` listens and runs a small Hermes agent; `hands.py` gives it three tools (act, skill, command) through [hypruse](https://pypi.org/project/hypruse/); `ui/` is the bar, in Quickshell. The `voice-fast-lane` plugin runs the instant commands. Settings are in `~/.config/hermes-bar.json`. Hermes also gets a `hermes-bar` skill, so you can ask it to change the bar for you.
