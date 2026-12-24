import QtQuick
import Quickshell
import Quickshell.Io

// Reads the current Omarchy theme palette (colors.toml) with a dark fallback.
// Live: watches colors.toml and theme.generation (rewritten on every theme
// switch), and reload() is also called whenever the bar is shown.
Item {
  id: theme
  visible: false

  readonly property string stateDir: Quickshell.env("HOME") + "/.local/state/omarchy/current"

  // Fallback palette (Tokyo Night-ish dark).
  property color accent: "#7aa2f7"
  property color text: "#c0caf5"
  property color subtext: "#a9b1d6"
  property color dim: "#565f89"
  property color background: "#13141c"
  property color raised: "#24283b"
  property color urgent: "#f7768e"
  property color warning: "#e0af68"
  property color good: "#9ece6a"
  property bool darkMode: true
  readonly property string fontFamily: "monospace"

  function alpha(c, a) { return Qt.rgba(c.r, c.g, c.b, a) }

  function reload() { colorsFile.reload() }

  function parse(raw) {
    var named = {}
    var lines = String(raw || "").split("\n")
    for (var i = 0; i < lines.length && i < 400; i++) {
      var m = lines[i].match(/^\s*([A-Za-z0-9_-]+)\s*=\s*["']?(#[0-9A-Fa-f]{6}|dark|light)["']?\s*(#.*)?$/)
      if (m) named[m[1]] = m[2]
    }
    darkMode = named.mode !== "light"
    accent = named.accent || named.color4 || named.blue || "#7aa2f7"
    text = named.bright_foreground || named.foreground || named.color15 || "#c0caf5"
    subtext = named.foreground || named.color7 || "#a9b1d6"
    dim = named.dark_foreground || named.color8 || named.muted || "#565f89"
    background = named.dark_background || named.background || named.color0 || "#13141c"
    raised = named.lighter_background || named.selection || "#24283b"
    urgent = named.red || named.color1 || "#f7768e"
    warning = named.yellow || named.color3 || "#e0af68"
    good = named.green || named.color2 || "#9ece6a"
  }

  FileView {
    id: colorsFile
    path: theme.stateDir + "/theme/colors.toml"
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: theme.parse(text())
  }

  FileView {
    id: generationFile
    path: theme.stateDir + "/theme.generation"
    watchChanges: true
    printErrors: false
    onFileChanged: { reload(); colorsFile.reload() }
  }
}
