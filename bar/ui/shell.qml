import QtQuick
import Quickshell
import Quickshell.Io

// Hermes Bar UI. Standalone: quickshell -p ~/.local/share/hermes-bar/ui/shell.qml
// Talks newline-delimited JSON over $HERMES_BAR_SOCK or $XDG_RUNTIME_DIR/hermes-bar.sock.
ShellRoot {
  id: shellRoot

  readonly property string sockPath: {
    var o = Quickshell.env("HERMES_BAR_SOCK")
    if (o && String(o).length > 0) return String(o)
    var rt = Quickshell.env("XDG_RUNTIME_DIR")
    return (rt ? String(rt) : "/tmp") + "/hermes-bar.sock"
  }
  readonly property bool debug: String(Quickshell.env("HERMES_BAR_DEBUG") || "") === "1"

  // ---- state from the daemon ----
  property bool linked: sock.connected
  property bool open: false
  property string mode: "idle"          // idle|listening|thinking|acting|paused|confirm
  property bool mic: false
  property bool speak: false
  property string modelLabel: ""
  property real level: 0
  property string heard: ""
  property bool heardFinal: false
  property string status: ""
  property string reply: ""
  property bool replyDone: false
  property string confirmId: ""
  property string confirmText: ""
  property string confirmYes: "Yes"
  property string confirmNo: "No"
  property string errorText: ""
  property var models: []               // [{id, label}]
  property string currentModel: ""
  property bool typing: false

  readonly property bool shown: linked && open
  readonly property bool busy: mode === "thinking" || mode === "acting" || mode === "paused"

  // Overlay drawing state
  property var drawItems: []
  property real drawTtl: 0
  property int drawSerial: 0
  signal pulse(real x, real y, color c)
  signal clearDrawing()

  Theme { id: hbTheme }

  // ---------------- validation helpers ----------------
  function str(v, max) {
    if (v === undefined || v === null) return ""
    var s = String(v)
    // strip control chars except newline/tab
    s = s.replace(/[\u0000-\u0008\u000B-\u001F\u007F]/g, "")
    if (s.length > max) s = s.substring(0, max - 1) + "\u2026"
    return s
  }
  function num(v, lo, hi, def) {
    var n = Number(v)
    if (typeof v === "boolean" || v === null || v === undefined || v === "" || !isFinite(n)) return def
    return Math.min(hi, Math.max(lo, n))
  }
  function bool(v, def) { return typeof v === "boolean" ? v : def }
  readonly property var namedColors: ["red", "green", "blue", "yellow", "orange", "purple", "magenta", "cyan", "white", "black", "pink", "accent", "urgent", "warning"]
  function colorOr(v, def) {
    if (typeof v !== "string") return def
    var s = v.trim().toLowerCase()
    if (/^#([0-9a-f]{3}|[0-9a-f]{6}|[0-9a-f]{8})$/.test(s)) return s
    if (s === "accent") return hbTheme.accent
    if (s === "urgent" || s === "red") return hbTheme.urgent
    if (s === "warning" || s === "yellow") return hbTheme.warning
    if (s === "green") return hbTheme.good
    if (namedColors.indexOf(s) >= 0) return s
    return def
  }

  // ---------------- outgoing ----------------
  function send(obj) {
    if (!sock.connected) return
    sock.write(JSON.stringify(obj) + "\n")
    sock.flush()
  }

  // ---------------- incoming ----------------
  function handle(line) {
    if (!line || line.length > 262144) return
    var m
    try { m = JSON.parse(line) } catch (e) { return }
    if (!m || typeof m !== "object" || typeof m.t !== "string") return
    if (debug) console.log("hermes-bar <-", m.t)
    switch (m.t) {
    case "state": {
      var wasOpen = open
      open = bool(m.open, open)
      var md = String(m.mode || "")
      if (["idle", "listening", "thinking", "acting", "paused", "confirm"].indexOf(md) >= 0) mode = md
      mic = bool(m.mic, mic)
      speak = bool(m.speak, speak)
      if (m.model !== undefined) modelLabel = str(m.model, 40)
      if (open && !wasOpen) hbTheme.reload()
      if (!open) resetTransient()
      // a confirm can't outlive the turn: drop it when the daemon goes idle
      if (mode === "idle") { confirmId = ""; confirmText = "" }
      if (mode !== "listening" || !mic) level = 0
      break
    }
    case "level":
      level = mic ? num(m.v, 0, 1, 0) : 0
      levelDecay.restart()
      break
    case "heard":
      heard = str(m.text, 600)
      heardFinal = bool(m.final, false)
      break
    case "status":
      status = str(m.text, 200)
      break
    case "reply":
      reply = str(m.text, 20000)
      replyDone = bool(m.done, false)
      if (reply.length > 0) errorText = ""
      break
    case "confirm":
      confirmId = str(m.id, 120)
      confirmText = str(m.text, 1000)
      confirmYes = str(m.yes, 24) || "Yes"
      confirmNo = str(m.no, 24) || "No"
      break
    case "confirm_end":
      if (m.id === undefined || str(m.id, 120) === confirmId) { confirmId = ""; confirmText = "" }
      break
    case "draw":
      handleDraw(m)
      break
    case "clear":
      drawItems = []
      clearDrawing()
      break
    case "models": {
      var list = []
      var items = Array.isArray(m.items) ? m.items : []
      for (var i = 0; i < items.length && list.length < 20; i++) {
        var it = items[i]
        if (!it || typeof it !== "object") continue
        var id = str(it.id, 120)
        if (!id) continue
        list.push({ id: id, label: str(it.label, 40) || id })
      }
      models = list
      if (m.current !== undefined) currentModel = str(m.current, 120)
      break
    }
    case "error":
      errorText = str(m.text, 1000)
      break
    case "ping":   // debug aid only: exercises the UI -> daemon write path
      if (debug) send({ t: "pong" })
      break
    default:
      break // unknown: ignore
    }
    if (debug) console.log("hermes-bar dump", JSON.stringify({
      t: m.t, shown: shown, mode: mode, mic: mic, speak: speak, model: modelLabel, level: level,
      heard: heard.length, status: status.length, reply: reply.length, replyDone: replyDone,
      confirm: confirmId, yes: confirmYes, no: confirmNo, error: errorText.length,
      models: models.length, current: currentModel, draw: drawItems.length, ttl: drawTtl,
      drawSample: drawItems.length ? drawItems[0] : null }))
  }

  function handleDraw(m) {
    var raw = Array.isArray(m.items) ? m.items : []
    var out = []
    var kinds = ["circle", "box", "arrow", "text", "cursor"]
    for (var i = 0; i < raw.length && i < 40; i++) {
      var it = raw[i]
      if (!it || typeof it !== "object") continue
      var k = String(it.kind || "")
      if (kinds.indexOf(k) < 0) continue
      var x = num(it.x, -100000, 100000, NaN)
      var y = num(it.y, -100000, 100000, NaN)
      if (!isFinite(x) || !isFinite(y)) continue
      var c = colorOr(it.color, hbTheme.accent)
      if (k === "cursor") { pulse(x, y, c); continue }
      var w = num(it.w, 0, 20000, 0)
      var h = num(it.h, 0, 20000, 0)
      if ((k === "box" || k === "circle") && (w < 2 || h < 2)) { w = Math.max(w, 24); h = Math.max(h, 24) }
      out.push({ kind: k, x: x, y: y, w: w, h: h, text: str(it.text, 120), color: String(c) })
    }
    // cursor-only draws just add a pulse and keep the existing items
    if (out.length === 0 && raw.length > 0) return
    drawTtl = num(m.ttl, 0.5, 300, 8)
    drawItems = out
    drawSerial++
  }

  function resetTransient() {
    heard = ""; heardFinal = false; status = ""; reply = ""; replyDone = false
    confirmId = ""; confirmText = ""; errorText = ""; level = 0
  }

  Socket {
    id: sock
    path: shellRoot.sockPath
    parser: SplitParser { onRead: data => shellRoot.handle(data) }
    onConnectedChanged: {
      if (shellRoot.debug) console.log("hermes-bar socket connected:", connected)
      if (!connected) { shellRoot.open = false; shellRoot.typing = false; shellRoot.resetTransient(); shellRoot.drawItems = []; shellRoot.clearDrawing() }
    }
    onError: e => { if (shellRoot.debug) console.log("hermes-bar socket error", e) }
  }

  // Level messages only flow while the mic is on; if they stop, settle to 0.
  Timer { id: levelDecay; interval: 400; onTriggered: shellRoot.level = 0 }

  Timer {
    id: reconnect
    interval: 1000
    repeat: true
    running: !sock.connected
    triggeredOnStart: true
    onTriggered: { sock.connected = false; sock.connected = true }
  }

  Bar { app: shellRoot; theme: hbTheme }

  Variants {
    model: Quickshell.screens
    Overlay { required property var modelData; screen: modelData; app: shellRoot; theme: hbTheme }
  }
}
