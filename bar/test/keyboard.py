#!/usr/bin/env python3
"""One steady virtual US keyboard for testing the bar (wtype's one-letter keyboards get garbled in Chrome).

Listens on a private socket. Request: "T" + UTF-8 text, or "K" + "mod mod key" (XKB names), then end of stream.
Reply: "ok", or "no" when something is not on a US keyboard (nothing is typed then). Only the wtype wrapper beside it uses it. Logs nothing.
"""
import fcntl, os, socket, struct, time

PATH = os.path.join(os.environ["XDG_RUNTIME_DIR"], "hermes-bar-keyboard.sock")
ROWS = [("1234567890-=", "!@#$%^&*()_+", 2), ("qwertyuiop[]", "QWERTYUIOP{}", 16),
        ("asdfghjkl;'`", 'ASDFGHJKL:"~', 30), ("\\zxcvbnm,./", "|ZXCVBNM<>?", 43)]
KEYS = {" ": (57, 0), "\n": (28, 0), "\t": (15, 0)}
for plain, shifted, first in ROWS:
    for i, (a, b) in enumerate(zip(plain, shifted)):
        KEYS[a], KEYS[b] = (first + i, 0), (first + i, 1)
SHIFT = 42
MODS = {"ctrl": 29, "shift": 42, "alt": 56, "logo": 125}
NAMED = {"Return": 28, "Tab": 15, "Escape": 1, "BackSpace": 14, "Delete": 111, "Insert": 110, "Home": 102, "End": 107,
         "Prior": 104, "Next": 109, "Page_Up": 104, "Page_Down": 109, "Up": 103, "Down": 108, "Left": 105, "Right": 106,
         "space": 57, "minus": 12, "equal": 13, "comma": 51, "period": 52, "slash": 53, "bracketleft": 26,
         "bracketright": 27, "semicolon": 39, "apostrophe": 40, "grave": 41, "backslash": 43, "F11": 87, "F12": 88}
NAMED |= {f"F{i}": 58 + i for i in range(1, 11)} | {c: KEYS[c][0] for c in "abcdefghijklmnopqrstuvwxyz0123456789"}

fd = os.open("/dev/uinput", os.O_WRONLY)
fcntl.ioctl(fd, 0x40045564, 1)  # UI_SET_EVBIT EV_KEY
for code in range(1, 128):  # the full set, so it is recognised as a keyboard
    fcntl.ioctl(fd, 0x40045565, code)  # UI_SET_KEYBIT
fcntl.ioctl(fd, 0x405C5503, struct.pack("HHHH80sI", 3, 0x1209, 0x0517, 1, b"hermes-bar-keyboard", 0))  # UI_DEV_SETUP
fcntl.ioctl(fd, 0x5501)  # UI_DEV_CREATE


def event(kind, code, value):
    os.write(fd, struct.pack("llHHi", 0, 0, kind, code, value))


def key(code, down):
    event(1, code, down)
    event(0, 0, 0)
    time.sleep(0.003)


def type_text(text):
    for char in text:
        code, shift = KEYS[char]
        if shift:
            key(SHIFT, 1)
        key(code, 1)
        key(code, 0)
        if shift:
            key(SHIFT, 0)


def press(words):
    *mods, name = words
    if name not in NAMED or any(m not in MODS for m in mods):
        return False
    try:
        for m in mods:
            key(MODS[m], 1)
        key(NAMED[name], 1)
        key(NAMED[name], 0)
    finally:
        for m in reversed(mods):
            key(MODS[m], 0)
    return True


try:
    os.unlink(PATH)
except FileNotFoundError:
    pass
server = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
os.umask(0o177)
server.bind(PATH)
server.listen(4)
while True:
    link, _ = server.accept()
    with link:
        try:
            link.settimeout(2)
            data = b""
            while part := link.recv(65536):
                data += part
            kind, text = data[:1], data[1:].decode()
            if kind == b"K":
                good = bool(text.split()) and press(text.split())
            else:
                good = kind == b"T" and all(c in KEYS for c in text)
                if good:
                    type_text(text)
            link.sendall(b"ok" if good else b"no")
        except (OSError, UnicodeDecodeError):
            pass
