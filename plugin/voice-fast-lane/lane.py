"""Parse and run the small set of commands that need no model.

Rules: the WHOLE utterance must be one known command, or it goes to the model. While the user is
still talking only harmless "open" commands may run (``early``); everything else waits for the end.
"""

from __future__ import annotations

import json
import logging
import re
import shutil
import subprocess
import threading
import time
from decimal import Decimal
from pathlib import Path
from typing import NamedTuple, Optional

logger = logging.getLogger(__name__)

HOME = Path.home()
HYPRUSE = shutil.which("hypruse") or str(HOME / ".local/bin/hypruse")
FILES = "folio" if shutil.which("folio") else "xdg-open"
APP_DIRS = (HOME / ".local/share/applications", Path("/usr/share/applications"))
FOLDERS = {"downloads": "Downloads", "documents": "Documents", "pictures": "Pictures",
           "videos": "Videos", "music": "Music", "home": ""}
# Spoken name -> desktop entry id.
ALIASES = {
    "file manager": "folio", "files": "folio", "file browser": "folio", "calculator": "omacalc",
    "browser": "omarchy-browser", "web browser": "omarchy-browser", "chrome": "google-chrome",
    "terminal": "omarchy-terminal", "obs": "com.obsproject.Studio", "libre office": "libreoffice-startcenter",
    "spreadsheet": "libreoffice-calc", "word processor": "libreoffice-writer",
}
# Never launched by voice without the model in the loop.
BLOCKED = re.compile(r"\bstop\b|restore|debloat|imager|server|client|console|shell$", re.I)
NUMBERS = {w: i for i, w in enumerate(
    "zero one two three four five six seven eight nine ten".split())}
DEDUPE_S = 20.0

_FILLER_HEAD = re.compile(
    r"^(?:(?:ok|okay|hey|hi|so|now|please|hermes|alright|and|can you|could you|would you|will you|"
    r"go ahead and|just|i want you to|i need you to)\s+)+")
_FILLER_TAIL = re.compile(r"(?:\s+(?:please|now|for me|real quick|again|thanks|thank you|hermes))+$")
_OPEN = r"(?:open up|open|launch|pull up|bring up|start up)"
_DET = r"(?:(?:my|the|a|an)\s+)?"


class Command(NamedTuple):
    kind: str    # app | folder | close | workspace | volume | mute | unmute
    target: str  # desktop id, folder key, number, ...
    label: str


class App(NamedTuple):
    id: str
    name: str
    command: str
    hints: tuple


def normalize(text: str) -> str:
    text = re.sub(r"[^\w\s%+']", " ", text.lower())
    text = re.sub(r"\s+", " ", text).strip()
    text = _FILLER_HEAD.sub("", text + " ").strip()
    return _FILLER_TAIL.sub("", text).strip()


_apps: dict[str, App] = {}
_apps_at = 0.0


def apps() -> dict[str, App]:
    """Spoken name -> app, from the desktop entries (re-read every minute)."""
    global _apps, _apps_at
    if _apps and time.monotonic() - _apps_at < 60:
        return _apps
    by_id: dict[str, App] = {}
    found: dict[str, App] = {}
    for folder in APP_DIRS:  # the user's own entries win
        for path in sorted(folder.glob("*.desktop")):
            if path.stem in by_id:
                continue
            fields: dict[str, str] = {}
            for line in path.read_text(errors="ignore").splitlines():
                if line.startswith("[") and line != "[Desktop Entry]":
                    break
                key, sep, value = line.partition("=")
                if sep:
                    fields.setdefault(key.strip(), value.strip())
            name, command = fields.get("Name", ""), re.sub(r"\s*%[a-zA-Z]", "", fields.get("Exec", ""))
            if not name or not command:
                continue
            host = re.search(r"https?://(?:www\.)?([^/\s\"']+)", command)
            hints = {fields.get("StartupWMClass", "").lower(), path.stem.lower()}
            if host:
                hints = {host.group(1).lower()}
            app = App(path.stem, name, command, tuple(h for h in hints if len(h) > 2))
            by_id[path.stem] = app
            spoken = re.sub(r"\s+", " ", re.sub(r"[^\w\s+]", " ", name.lower())).strip()
            if fields.get("NoDisplay") != "true" and len(spoken) > 2 and not BLOCKED.search(name):
                found.setdefault(spoken, app)
    for spoken, app_id in ALIASES.items():
        if app_id in by_id:
            found[spoken] = by_id[app_id]
    _apps, _apps_at = found, time.monotonic()
    return found


def _app(spoken: str) -> Optional[App]:
    table = apps()
    for candidate in (spoken, re.sub(r"\s+(?:app|application|window)$", "", spoken)):
        if candidate in table:
            return table[candidate]
        squeezed = candidate.replace(" ", "")
        for name, app in table.items():
            if len(squeezed) > 4 and name.replace(" ", "") == squeezed:
                return app
    return None


def _open_target(rest: str) -> Optional[Command]:
    folder = re.fullmatch(
        rf"(?:{_DET}(?:file manager|files)\s+(?:and show me|and go to|to|in|at)\s+)?{_DET}(\w+)\s+(?:folder|directory)"
        r"|(downloads)", rest)
    if folder:
        key = folder.group(1) or folder.group(2)
        key = key if key in FOLDERS else key + "s"
        if key in FOLDERS:
            return Command("folder", key, "Your home folder" if key == "home" else key.capitalize())
        return None
    app = _app(re.sub(rf"^{_DET}", "", rest))
    return Command("app", app.id, app.name if app.id != "folio" else "Files") if app else None


_OPS = {"times": "*", "multiplied by": "*", "x": "*", "*": "*", "×": "*", "plus": "+", "+": "+",
        "minus": "-", "-": "-", "divided by": "/", "over": "/", "/": "/", "÷": "/"}
_NUM = r"(\d[\d,]*(?:\.\d+)?|" + "|".join(NUMBERS) + ")"
_MATH = re.compile(
    r"(?:(?:ok|okay|now|and|hey|hermes|please|can you|go ahead and)[ ,]+)*"
    r"(?:(?:do|calculate|compute|work out|what is|what's|whats|how much is)\s+)?"
    + _NUM + r"\s*(" + "|".join(re.escape(o) for o in sorted(_OPS, key=len, reverse=True)) + r")\s*" + _NUM
    + r"(?:[ ,]+(?:please|for me))*\s*[.?!=]*")


def parse_math(text: str) -> Optional[Command]:
    m = _MATH.fullmatch(text.strip().lower())
    if not m:
        return None
    a, b = (Decimal(NUMBERS[n]) if n in NUMBERS else Decimal(n.replace(",", "")) for n in (m.group(1), m.group(3)))
    op = _OPS[m.group(2)]
    if op == "/" and b == 0:
        return None
    value = {"*": a * b, "+": a + b, "-": a - b, "/": a / b if b else a}[op]
    rounded = round(value, 4)
    shown = f"{rounded:,f}"
    shown = shown.rstrip("0").rstrip(".") if "." in shown else shown
    return Command("math", f"{a:f}{op}{b:f}", ("About " if rounded != value else "") + shown)


def parse(text: str) -> Optional[Command]:
    if math := parse_math(text):
        return math
    said = normalize(text)
    if m := re.fullmatch(rf"{_OPEN}\s+(.+)", said):
        return _open_target(m.group(1))
    if m := re.fullmatch(rf"(?:show me|go to)\s+(.+\s(?:folder|directory)|{_DET}downloads)", said):
        return _open_target(re.sub(rf"^{_DET}", "", m.group(1)))
    if m := re.fullmatch(rf"(?:close|quit|exit)\s+(?:out of\s+)?{_DET}(.+)", said):
        app = _app(m.group(1))
        return Command("close", app.id, app.name if app.id != "folio" else "Files") if app else None
    if m := re.fullmatch(r"(?:go to|switch to|show me|show)\s+(?:workspace|desktop)\s+(?:number\s+)?(\w+)", said):
        number = NUMBERS.get(m.group(1), int(m.group(1)) if m.group(1).isdigit() else 0)
        return Command("workspace", str(number), f"Workspace {number}") if 1 <= number <= 10 else None
    if m := re.fullmatch(r"(?:set |turn )?(?:the )?volume (?:to )?(\d{1,3}) ?(?:%|percent)?", said):
        level = int(m.group(1))
        return Command("volume", f"{level}%", f"Volume {level} percent") if level <= 100 else None
    if re.fullmatch(r"(?:turn (?:the )?volume up|turn up (?:the )?volume|volume up|turn it up)", said):
        return Command("volume", "10%+", "Volume up")
    if re.fullmatch(r"(?:turn (?:the )?volume down|turn down (?:the )?volume|volume down|turn it down)", said):
        return Command("volume", "10%-", "Volume down")
    if m := re.fullmatch(r"(mute|unmute)(?: (?:the )?(?:sound|audio|volume|speakers|computer))?", said):
        return Command(m.group(1), "", m.group(1).capitalize() + "d")
    return None


def parse_early(partial: str) -> Optional[Command]:
    """An "open" command already certain mid-sentence. Waits when more words could name another app
    ("open text" may become "open text editor") or a folder."""
    said = normalize(partial)
    head = re.split(r"\s+(?:and|then)\s+", said)[0]
    m = re.fullmatch(rf"{_OPEN}\s+{_DET}(.+)", head)
    if not m:
        return None
    command = parse(head)
    if command is None or command.kind not in ("app", "folder"):
        return None
    if command.target == "folio":  # "...and show me my downloads" would open a second window
        return None
    if command.kind == "app" and head == said:
        spoken = m.group(1)
        if any(n != spoken and n.startswith(spoken) for n in apps()):
            return None
    return command


# ── running ──

_recent: dict[tuple, float] = {}
_lock = threading.Lock()


def recently_ran(command: Command) -> bool:
    return time.monotonic() - _recent.get(command[:2], -1e9) < DEDUPE_S


def _run(args: list[str], timeout: float = 5) -> str:
    done = subprocess.run(args, capture_output=True, text=True, timeout=timeout, stdin=subprocess.DEVNULL)
    if done.returncode:
        raise RuntimeError((done.stderr or done.stdout).strip()[:200] or f"exit {done.returncode}")
    return done.stdout


def windows(app: App) -> list[str]:
    out = []
    for client in json.loads(_run(["hyprctl", "-i", "0", "clients", "-j"])):
        cls = (client.get("class") or "").lower()
        if "nousresearch.hermes" in cls:
            continue
        if any(h == cls or ("." in h and h in cls) for h in app.hints):
            out.append(client["address"])
    return out


def _by_id(app_id: str) -> App:
    return next(a for a in apps().values() if a.id == app_id)


def _spawn(command: list[str]) -> None:
    """Launch without waiting for the window; a launch that dies at once is an error."""
    proc = subprocess.Popen([HYPRUSE, "launch", "--foreground", "--wait", "5", "--", *command],
                            stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True,
                            start_new_session=True)

    def reap() -> None:
        out, _ = proc.communicate()
        logger.info("fast lane launch %s -> %s %s", command, proc.returncode, (out or "").strip()[:200])
    try:
        proc.wait(0.15)
    except subprocess.TimeoutExpired:
        threading.Thread(target=reap, daemon=True).start()
        return
    if proc.returncode:
        raise RuntimeError((proc.stdout.read() if proc.stdout else "").strip()[:200])


def _show_on_calculator(expression: str) -> None:
    """Also enter it in the calculator when one is open; the spoken answer never waits for this."""
    try:
        for window in windows(_by_id("omacalc"))[:1]:
            for step in (["key", "esc"], ["type", expression], ["key", "enter"]):
                _run([HYPRUSE, "keyboard", step[0], step[1], "--window", window])
    except Exception as exc:
        logger.warning("calculator entry failed: %s", exc)


def execute(command: Command) -> Optional[str]:
    """Run it; the spoken reply, or None to hand the request to the model."""
    with _lock:
        if command.kind in ("app", "folder") and recently_ran(command):
            return f"{command.label}'s open." if command.kind == "app" else f"{command.label} is open."
        started = time.monotonic()
        try:
            reply = _execute(command)
        except Exception as exc:
            logger.warning("fast lane %s failed, using the model: %s", command, exc)
            return None
        if reply is not None:
            _recent[command[:2]] = time.monotonic()
            if command.kind == "close":
                _recent.pop(("app", command.target), None)
        logger.info("fast lane %s -> %r in %.0f ms", command, reply, (time.monotonic() - started) * 1000)
        return reply


def _execute(command: Command) -> Optional[str]:
    kind, target, label = command
    if kind == "folder":
        path = HOME / FOLDERS[target]
        if not path.is_dir():
            return None
        _spawn([FILES, str(path)])
        return f"{label} is open."
    if kind == "app":
        app = _by_id(target)
        open_now = windows(app)
        if open_now and app.id not in ("folio", "omarchy-terminal", "foot"):
            _run([HYPRUSE, "hypr", "focus_window", open_now[0]])
        else:
            _spawn(["uwsm-app", "--", f"{app.id}.desktop"])
        return f"{label}'s open."
    if kind == "math":
        threading.Thread(target=_show_on_calculator, args=(target,), daemon=True).start()
        return f"{label}."
    if kind == "close":
        open_now = windows(_by_id(target))
        if len(open_now) != 1:  # none, or which one: the model can look or ask
            return None
        _run([HYPRUSE, "hypr", "close_window", open_now[0]], timeout=8)
        return f"{label} is closed."
    if kind == "workspace":
        _run([HYPRUSE, "hypr", "workspace", target])
        return f"{label}."
    if kind == "volume":
        _run(["wpctl", "set-volume", "-l", "1.0", "@DEFAULT_AUDIO_SINK@", target])
        return f"{label}."
    if kind in ("mute", "unmute"):
        _run(["wpctl", "set-mute", "@DEFAULT_AUDIO_SINK@", "1" if kind == "mute" else "0"])
        return f"{label}."
    return None
