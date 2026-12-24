"""The bar's hands and eyes: one `act` tool, plus `skill` and `command`, for a small Hermes agent.

Everything that touches the desktop goes through hypruse in this process, so its guards (password fields,
login dialogs, locked screen) stay on. Risky steps wait for the owner in the bar.
"""

from __future__ import annotations

import base64
import json
import re
import shlex
import shutil
import subprocess
import threading
import time
from pathlib import Path

BROWSERS = [("Google Chrome", "google-chrome-stable", "google-chrome"), ("Chromium", "chromium", "chromium"),
            ("Brave", "brave", "brave-browser"), ("Firefox", "firefox", "firefox")]   # name, command, window class
BROWSER = next((b for b in BROWSERS if shutil.which(b[1])), BROWSERS[1])
W = 1440  # width of the picture the model sees
TERMINALS = re.compile(r"foot|alacritty|kitty|ghostty|wezterm|konsole|terminal|xterm", re.I)
KINDS = ["open", "click", "double_click", "right_click", "move", "drag", "scroll", "type", "key", "focus",
         "close", "workspace", "wait", "zoom", "draw", "clear"]
ASK = {"pay": ("Pay", 1)}   # the owner's rule: only spending money needs a yes
# And commands that could wipe a drive or the home folder, or leave the system unable to start.
SYSTEM = r"/(?:etc|usr|boot|efi|var|lib|bin|sbin|opt|root)\b"
RISKY = re.compile(
    r"\bmkfs|\bwipefs\b|\bs?fdisk\b|\bsgdisk\b|\bparted\b|\bcryptsetup\b|\befibootmgr\b|\bbootctl\b|\blimine\b|\bmkinitcpio\b"
    r"|\bdd\b.*\bof=/dev/|>\s*/dev/(?:sd|nvme|vd|mmc)|\bshred\b.*/dev/|\bbtrfs\s+subvolume\s+delete|\bsnapper\b.*\bdelete"
    r"|\b(?:pacman|yay|paru)\s+(?:-R|--remove)|\bomarchy[ -](?:pkg[ -](?:drop|remove)|reinstall|remove)"
    r"|\brm\s+(?:-\S+\s+)*[\"']?(?:/|~|\$HOME|\$\{HOME\}|/home(?:/\w+)?|/mnt(?:/\w+)?)/?\*?[\"']?(?:\s|;|&|$)"
    r"|\bfind\s+(?:/|~|\$HOME|/home/\w+)/?\s.*-delete"
    rf"|\b(?:rm|mv|shred|truncate|chmod|chown|tee|sed\s+-i)\b[^;|&]*\s[\"']?{SYSTEM}|>\s*[\"']?{SYSTEM}"
    r"|\b(?:chmod|chown)\s+(?:-\S+\s+)*(?:\S+\s+)?(?:/|~)(?:\s|$)")

ACT = {
    "name": "act",
    "description": (
        "Do one or more steps on the user's desktop, in order, then get a fresh screenshot. Batch every step you "
        "are already sure of into ONE call. x, y, w, h are pixels in the full screenshot, from its top left.\n"
        "open: text = app name, folder name, or web address. click/double_click/right_click/move: x, y. "
        "drag: x, y to x2, y2. scroll: amount in notches, positive = down, at x, y. type: text goes to the focused "
        "field. key: text like enter, ctrl+l, ctrl+shift+t, esc. focus/close: text = window id from the list. "
        "workspace: amount = number. wait: amount in seconds (max 5). zoom: x, y, w, h = area to see enlarged "
        "(alone in its call). draw: shape circle, box, arrow (points at x, y) or text, to show the user something; "
        "clear removes drawings."),
    "parameters": {"type": "object", "required": ["say", "effect", "steps"], "properties": {
        "say": {"type": "string", "description": "What you are doing, max 6 words, shown to the user"},
        "effect": {"type": "string", "enum": ["none", *ASK],
                   "description": "pay = this step buys, orders, subscribes, donates, bids or otherwise spends money "
                                  "(the final button, not browsing or filling a cart); the bar then asks the user. "
                                  "Always declare it. none = everything else."},
        "effect_text": {"type": "string", "description": "If effect is not none: the exact action, as a question"},
        "finish": {"type": "string", "description": "Set this when these steps complete the request and cannot really go "
                   "wrong (open an app or site, type, scroll, switch, draw): a short reply to the user, e.g. 'Chrome is "
                   "open.' You are then done at once, without another look. Leave out if you must see the result."},
        "steps": {"type": "array", "minItems": 1, "maxItems": 20, "items": {
            "type": "object", "required": ["do"], "properties": {
                "do": {"type": "string", "enum": KINDS}, "text": {"type": "string"},
                "x": {"type": "number"}, "y": {"type": "number"}, "w": {"type": "number"}, "h": {"type": "number"},
                "x2": {"type": "number"}, "y2": {"type": "number"}, "amount": {"type": "number"},
                "shape": {"type": "string", "enum": ["circle", "box", "arrow", "text"]}}}}}}}
SKILL = {"name": "skill", "description": "Read one of the installed skills before a job it covers.",
         "parameters": {"type": "object", "required": ["name"], "properties": {
             "name": {"type": "string"}, "file": {"type": "string", "description": "a linked file inside it"}}}}
COMMAND = {"name": "command",
           "description": "Run a shell command on this Omarchy PC (settings, themes, files, info). It runs at once. "
                          "To delete files use gio trash, unless they said permanently.",
           "parameters": {"type": "object", "required": ["command", "say"], "properties": {
               "command": {"type": "string"}, "say": {"type": "string", "description": "max 6 words"}}}}


class Stopped(Exception):
    pass


class Moved(Exception):
    pass


class Corrected(Exception):
    pass


def out(args, timeout=6, **kw):
    return subprocess.run(args, capture_output=True, timeout=timeout, stdin=subprocess.DEVNULL, **kw).stdout


def hypr(what):
    return json.loads(out(["hyprctl", "-i", "0", what, "-j"]))


class Hands:
    """`ui` sends a message to the bar; `ask` shows a confirm card and returns True or False."""

    def __init__(self, ui, ask, mode, lane, hy):
        self.ui, self.ask, self.mode, self.lane, self.hy = ui, ask, mode, lane, hy
        self.stop = threading.Event()
        self.cursor = None       # where we left the pointer
        self.acted_at = 0.0
        self.typed = ""          # typed into a terminal since the last Enter
        self.escape_bind = lambda on: None
        self.talking = lambda: False       # is the owner speaking right now?
        self.typing = lambda: False        # is the owner typing in the bar? (it holds the keyboard)
        self.corrected = threading.Event() # they said something that changes the job

    # ── seeing ──
    def monitor(self):
        m = next(m for m in hypr("monitors") if m["focused"])
        w, h = (m["height"], m["width"]) if m["transform"] % 2 else (m["width"], m["height"])
        return m["name"], m["x"], m["y"], w / m["scale"], h / m["scale"], m["scale"]

    @staticmethod
    def size(w, h):
        k = min(1, W / w)
        return round(w * k), round(h * k)

    def point(self, x, y, mon=None):
        _, mx, my, w, h, _ = mon or self.monitor()
        iw, ih = self.size(w, h)
        if not (isinstance(x, (int, float)) and isinstance(y, (int, float)) and 0 <= x <= iw and 0 <= y <= ih):
            raise ValueError(f"x and y must be inside the {iw}x{ih} screenshot")
        return round(mx + min(x * w / iw, w - 1)), round(my + min(y * h / ih, h - 1))

    def wake(self):
        """A sleeping monitor cannot be captured. Nothing here can or should get past a lock screen."""
        if not all(m["dpmsStatus"] for m in hypr("monitors")):
            out(["hyprctl", "-i", "0", "dispatch", 'hl.dsp.dpms({ action = "on" })'])
            time.sleep(1.0)

    def picture(self, area=None):
        self.wake()
        name, mx, my, w, h, scale = self.monitor()
        if area:
            x, y = self.point(area[0], area[1])
            k = w / self.size(w, h)[0]
            gw, gh = max(40, round(area[2] * k)), max(40, round(area[3] * k))
            gw, gh = min(gw, round(mx + w - x)), min(gh, round(my + h - y))
            jpg = out(["grim", "-g", f"{x},{y} {gw}x{gh}", "-t", "jpeg", "-q", "88", "-"])
        else:
            jpg = out(["grim", "-o", name, "-s", f"{min(1, W / w):.4f}", "-t", "jpeg", "-q", "78", "-"])
        if not jpg:
            raise RuntimeError("the screen could not be captured (is it asleep or locked?)")
        return {"type": "image_url", "image_url": {"url": "data:image/jpeg;base64," + base64.b64encode(jpg).decode()}}

    def look(self, limit):
        """A picture of the screen once it has stopped changing, or after `limit` seconds."""
        end, last = time.monotonic() + limit, None
        while True:
            now = self.picture()
            if now == last or time.monotonic() > end or self.stop.is_set():
                return now
            last = now
            time.sleep(0.05)

    def windows(self):
        active = (hypr("activewindow") or {}).get("address")
        here = hypr("activeworkspace")["id"]
        rows = [f"{c['address']} {c['class'][:30]} \"{c['title'][:70]}\" workspace {c['workspace']['id']}"
                + (" FOCUSED" if c["address"] == active else "")
                for c in hypr("clients") if c["mapped"]]
        _, _, _, w, h, _ = self.monitor()
        iw, ih = self.size(w, h)
        return f"Screenshot: {iw} wide, {ih} high. On workspace {here}. Windows:\n" + "\n".join(rows[:25])

    # ── sharing the seat ──
    def where(self):
        x, y = out(["hyprctl", "-i", "0", "cursorpos"]).decode().split(",")
        return int(x), int(y)

    def yield_to_user(self):
        """If the owner moved the mouse, wait until it rests, then have the model look again."""
        if self.stop.is_set():
            raise Stopped
        if self.cursor is None or max(abs(a - b) for a, b in zip(self.cursor, self.where())) <= 12:
            return  # a nudge of the desk is not a takeover
        self.mode("paused")
        last, still = self.where(), time.monotonic()
        while time.monotonic() - still < 0.6:
            if self.stop.wait(0.08):
                raise Stopped
            now = self.where()
            if now != last:
                last, still = now, time.monotonic()
        self.cursor = last
        raise Moved

    def listen_first(self):
        """The owner is talking over us: hold the next step until we know what they said."""
        end = time.monotonic() + 5
        while self.typing() or (self.talking() and time.monotonic() < end):
            if self.stop.wait(0.03):
                raise Stopped
        if self.corrected.is_set():
            raise Corrected

    # ── acting ──
    def run(self, args, finish=lambda text: None):
        """The act tool. Returns the text and picture the model sees next, or calls `finish` and skips the look."""
        steps, say = args.get("steps") or [], str(args.get("say") or "Working")[:60]
        effect = args.get("effect") if args.get("effect") in ASK else None
        self.ui({"t": "status", "text": say})
        self.mode("acting")
        self.corrected.clear()  # the model already knows about anything said before this call
        if self.cursor is None:
            self.cursor = self.where()
        done, problem, limit, area = 0, "", 0.5, None
        try:
            if effect:
                question = str(args.get("effect_text") or say)[:300]
                self.confirm(question, *ASK[effect])
            for s in steps:
                self.listen_first()
                self.yield_to_user()
                limit = max(limit, self.step(s))
                if s["do"] == "zoom":
                    area = [s["x"], s["y"], s["w"], s["h"]]
                if s["do"] not in ("type", "key", "wait", "zoom", "draw", "clear"):
                    self.cursor = self.where()  # these steps move the pointer; after the others, any move is the owner's
                self.acted_at = time.monotonic()
                done += 1
        except Stopped:
            return "The user pressed stop. Do nothing more."
        except Moved:
            problem = "The user used the mouse, so the remaining steps were not run. Look again before going on."
        except Corrected:
            problem = "The user spoke, so the remaining steps were not run. Follow what they say next."
        except PermissionError as e:
            problem = str(e)
        except Exception as e:  # hypruse refusals explain themselves
            problem = f"Step {done + 1} failed: {str(e)[:400]}"
        text = f"{done}/{len(steps)} steps done. {problem}".strip()
        last_words = str(args.get("finish") or "").strip()
        if last_words and not problem and not area and not self.corrected.is_set() and not self.stop.is_set():
            finish(last_words)
            return text
        self.mode("thinking")
        try:
            picture = self.picture(area) if area else self.look(limit)
            if self.stop.is_set():
                return "The user pressed stop. Do nothing more."
            return {"_multimodal": True, "text_summary": text, "content": [
                {"type": "text", "text": text + ("\nEnlarged area; coordinates in act still refer to the full screen."
                                                  if area else "\n" + self.windows())}, picture]}
        except Exception as e:
            return f"{text} No picture: {e}"

    def confirm(self, question, yes, click_only):
        self.mode("confirm")
        if not self.ask(question, yes, bool(click_only)):
            if self.stop.is_set():
                raise Stopped
            raise PermissionError("The user said no. Do not try another way; ask what they want instead.")
        self.cursor = self.where()  # they just used the mouse to answer
        self.mode("acting")

    def step(self, s):
        """Run one step; returns how long the screen may need to settle."""
        do, text, hy = s["do"], str(s.get("text") or ""), self.hy
        if do in ("click", "double_click", "right_click", "move"):
            x, y = self.point(s.get("x"), s.get("y"))
            self.ui({"t": "draw", "items": [{"kind": "cursor", "x": x, "y": y}], "ttl": 1})
            hy.pointer("move" if do == "move" else "click", x, y, button="right" if do == "right_click" else "left",
                       double=do == "double_click", background=False)
            return 0.7
        if do == "drag":
            x, y = self.point(s.get("x"), s.get("y"))
            x2, y2 = self.point(s.get("x2"), s.get("y2"))
            hy.pointer("drag", x, y, to_x=x2, to_y=y2, background=False)
            return 0.7
        if do == "scroll":
            _, _, _, w, h, _ = self.monitor()
            iw, ih = self.size(w, h)
            x, y = self.point(s.get("x", iw / 2), s.get("y", ih / 2))
            hy.pointer("scroll", x, y, scroll_dy=max(-30, min(30, float(s.get("amount") or 3))), background=False)
            return 0.6
        if do in ("type", "key"):
            self.keys(do, text)
            return 1.5 if do == "key" and "enter" in text.lower() else 0.4
        if do == "open":
            return self.open(text)
        if do in ("focus", "close"):
            if not re.fullmatch(r"0x[0-9a-f]+", text):
                raise ValueError("text must be a window id from the list, like 0x55...")
            hy.hypr(f"{do}_window", target=text)
            return 0.6
        if do == "workspace":
            hy.hypr("workspace", workspace=str(int(s.get("amount") or 1)))
            return 0.5
        if do == "wait":
            self.stop.wait(max(0.1, min(5, float(s.get("amount") or 1))))
            return 0.3
        if do == "zoom":
            if not all(isinstance(s.get(k), (int, float)) for k in "xywh"):
                raise ValueError("zoom needs x, y, w and h")
            return 0
        if do == "clear":
            self.ui({"t": "clear"})
            return 0
        if do == "draw":
            mon = self.monitor()
            x, y = self.point(s.get("x"), s.get("y"), mon)
            k = mon[3] / self.size(mon[3], mon[4])[0]
            self.drawn = [*getattr(self, "drawn", []), {
                "kind": s.get("shape") or "circle", "x": x, "y": y, "w": round((s.get("w") or 60) * k),
                "h": round((s.get("h") or 60) * k), "text": text[:120]}][-20:]
            self.ui({"t": "draw", "items": self.drawn, "ttl": 20})
            return 0
        raise ValueError(f"unknown step {do}")

    def keys(self, do, text):
        active = hypr("activewindow") or {}
        enter = "\n" in text if do == "type" else bool(re.search(r"(?:^|\+)(?:enter|return)$", text.strip(), re.I))
        if TERMINALS.search(active.get("class", "")):
            self.typed = (self.typed + text)[-2000:] if do == "type" else self.typed
            if enter:
                line, self.typed = self.typed.strip(), ""
                if RISKY.search(line):
                    self.confirm(f"Run this in the terminal? {line[-200:]}", "Run it", True)
                    self.hy.hypr("focus_window", target=active["address"])
        call = dict(window=active.get("address", ""), background=False,
                    **({"text": text} if do == "type" else {"keys": text}))
        try:
            self.hy.keyboard(do, **call)
        except Exception as e:
            if "bind" not in str(e):
                raise
            self.escape_bind(False)  # our own Esc shortcut can block unusual characters
            try:
                self.hy.keyboard(do, **call)
            finally:
                self.escape_bind(True)

    def open(self, text):
        name = text.strip()
        if re.match(r"https?://", name) or re.fullmatch(r"[\w-]+(\.[\w-]+)+(/\S*)?", name):
            url = name if "://" in name else "https://" + name
            here = hypr("activeworkspace")["id"]
            browser = [c for c in hypr("clients") if c["class"] == BROWSER[2] and c["workspace"]["id"] == here]
            if browser:  # a new tab in the browser already in view
                newest = min(browser, key=lambda c: c["focusHistoryID"])
                self.hy.hypr("focus_window", target=newest["address"])
                subprocess.Popen([BROWSER[1], url], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                                 stdin=subprocess.DEVNULL, start_new_session=True)
                self.stop.wait(0.5)
            else:
                self.hy.launch(BROWSER[1] + " --new-window " + shlex.quote(url), background=False, wait_s=8)
            return 3.0
        command = self.lane.parse("open " + name) or self.lane.parse(f"open {name} folder")
        if not command:
            raise ValueError(f"no app or folder called {name!r}. Try another name, or the Apps menu")
        if command.kind == "folder":
            self.hy.launch(self.lane.FILES + " " + shlex.quote(str(Path.home() / self.lane.FOLDERS[command.target])),
                           background=False, wait_s=8)
        else:
            app = self.lane._by_id(command.target)
            existing = self.lane.windows(app)
            if existing and app.id not in ("folio", "omarchy-terminal", "foot", "google-chrome", "chromium", "brave-browser", "firefox"):
                self.hy.hypr("focus_window", target=existing[0])
            else:
                self.hy.launch(f"uwsm-app -- {app.id}.desktop", background=False, wait_s=8)
        return 1.5

    def command(self, args):
        line = str(args.get("command") or "").strip()
        self.ui({"t": "status", "text": str(args.get("say") or "Running a command")[:60]})
        try:
            if re.search(r"(?:systemctl|kill)\b.*\bhermes-bar(?!-ui)", line) and not re.search(r"\b(?:status|show|cat|is-active)\b", line):
                return "Not run: that would cut the user off mid-conversation. Use the command: hermes-bar restart"
            if RISKY.search(line):
                self.confirm(f"Run this command? {line[:260]}", "Run it", True)
            self.mode("acting")
            p = subprocess.run(["bash", "-c", line], capture_output=True, text=True, timeout=60,
                               stdin=subprocess.DEVNULL, cwd=Path.home())
            return json.dumps({"exit": p.returncode, "output": (p.stdout + p.stderr)[-6000:]})
        except Stopped:
            return "The user pressed stop. Do nothing more."
        except PermissionError as e:
            return str(e)
        except subprocess.TimeoutExpired:
            return "It ran longer than 60 seconds and was stopped."
        finally:
            self.mode("thinking")
