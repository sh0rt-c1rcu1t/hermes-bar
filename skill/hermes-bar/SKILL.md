---
name: hermes-bar
description: "Use when fixing or changing the Hermes Bar voice overlay."
version: 1.0.0
license: MIT
metadata:
  hermes:
    tags: [voice, desktop, hyprland, overlay, hypruse, quickshell]
    related_skills: [hypruse, hermes-agent, omarchy]
---

# Hermes Bar

The owner's Skydive-style bar (Ctrl+Space): speech or text drives the desktop with any vision-capable Hermes model.

## When to Use

The bar misbehaves, is slow, mishears, or needs a new ability, model or shortcut.

## Layout

Read `~/.local/share/hermes-bar/README.md` first. `daemon.py` = ears, brain, socket. `hands.py` = act/skill/command tools. `ui/` = Quickshell. Units `hermes-bar`, `hermes-bar-ui`; after an edit restart the matching one.

## Rules learned

- Import `hermes_bootstrap` before any Hermes module, and start with the interpreter from `hermes --print-runtime-command`. A pinned environment path loses its libraries at startup and breaks on updates.
- Keep `tools.deferral.is_deferrable_tool_name` overridden in this process: otherwise the three tools hide behind tool_search and every request gains a round trip.
- Never act or listen while the session is locked (`hypruse.trust.session_locked`). A sleeping monitor makes grim time out; wake it with dpms, never touch the lock.
- Permission: the owner wants a card only before spending money, plus commands that could wipe a drive or break the OS (`RISKY` in hands.py). Do not add others.
- Reasoning stays off for speed. Coordinates are screenshot pixels, never 0-1000: small models answer in pixels whatever the schema says, which looks like missed clicks.
- The owner pauses to think. Silence starts a draft `Turn` whose tools wait for `release`; never shorten END_S/LONG_S to gain speed, and never act mid-sentence.
- `finish` in act ends the turn without another model call; keep it for steps that cannot really fail.
- Load changes with `hermes-bar restart` (waits for the job, reopens, keeps the conversation). A systemctl restart closes the bar on the owner mid-sentence.
- The lock timer is held off by `hl.dsp.force_idle(0)` every 30 s in `guard`, only while the mic is on. A Wayland IdleInhibitor on the bar's layer surface and systemd-inhibit were both tried and do nothing here; holding it while the bar is merely open would leave the PC unlocked.
- Clear `hands.corrected` at the start of each act call, or a correction blocks its own action.
- New speech during work goes through `agent.redirect`; `hands.corrected` drops the remaining steps. Do not queue it as a new request.
- The UI must never take keyboard focus unless its text field was clicked: the agent types into other windows.
- The text field needs WlrKeyboardFocus.Exclusive: on this Hyprland OnDemand looks focused but keys go to the window below. HyprlandFocusGrab drops focus at once, so do not add it.
- Socket clients must shut down writing and read to EOF before closing; hanging up early loses the message.
- Re-record the pointer only after steps that move it, or the owner's mouse movement mid-step is missed.
- Test typing with `~/.local/share/hermes-bar/test/keyboard.py` running and `test/wtype` beside it; plain wtype triggers the Esc shortcut and closes the bar.
- Test speech by feeding audio files to `Take`, never through the speakers, with the act steps stubbed.
