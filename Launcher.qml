import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model
import "Calc.js" as Calc

// Spotlight-style launcher overlay.
//
// Injected by omarchy-shell: `shell` owns summon/hide, `manifest` is this
// plugin's manifest. Search is local and synchronous except file search,
// which runs fd through bin/launcher-helper in the background.
Item {
  id: root

  property var shell: null
  property var manifest: null

  property bool opened: false
  property string query: ""
  property var apps: []
  property var windows: []
  property var files: []
  property var results: []
  property int selectedIndex: 0
  property int sectionCount: 0
  property bool appsLoaded: false
  property string pendingFileQuery: ""

  // Shortcut editing
  property bool shortcutMode: false
  property string currentChord: ""
  property string defaultChord: "SUPER + A"
  property string pendingChord: ""
  property string shortcutStatus: ""

  // Search engine
  property bool engineMode: false
  property var engines: []
  property int engineIndex: 0
  property string engineId: "duckduckgo"
  property string engineName: "DuckDuckGo"
  property string engineUrl: "https://duckduckgo.com/?q="

  readonly property string pluginId: root.manifest && root.manifest.id ? String(root.manifest.id) : "jason.launcher"
  readonly property string helper: String(Qt.resolvedUrl("bin/launcher-helper")).replace(/^file:\/\//, "")
  readonly property string home: Quickshell.env("HOME") || ""

  // Theme
  readonly property color foreground: Commons.Color.menu.text
  readonly property color background: Commons.Color.menu.background
  readonly property color borderColor: Commons.Color.menu.border
  readonly property color accent: Commons.Color.accent
  readonly property color selectedBackground: Commons.Color.menu.selectedBackground
  readonly property color scrim: Commons.Color.menu.scrim
  readonly property var borderSpec: Border.surfaceSpec("menu", "border", root.borderColor, Math.max(1, Style.space(1)))
  readonly property string fontFamily: Style.font.menuFamily

  // Metrics
  readonly property int cardWidth: Math.min(Style.space(780), overlay.width - Style.gapsOut * 4)
  readonly property int topMargin: Math.max(Style.space(72), Math.round(overlay.height * 0.16))
  readonly property int searchHeight: Style.space(58)
  readonly property int rowHeight: Style.space(44)
  readonly property int sectionHeight: Style.space(24)
  readonly property int footerHeight: Style.space(34)
  readonly property int maxListHeight: Style.space(420)
  readonly property int shortcutBodyHeight: Style.space(190)
  readonly property int hairline: Style.spacing.hairline
  readonly property int listHeight: {
    if (root.shortcutMode) return root.shortcutBodyHeight
    if (root.engineMode) return Math.min(root.maxListHeight, Math.max(Style.space(120), root.engines.length * root.rowHeight + Style.space(8)))
    if (root.results.length === 0) return Style.space(150)
    var rows = root.results.length * root.rowHeight + root.sectionCount * root.sectionHeight + Style.space(8)
    // The preview column is taller than one or two result rows; give it room
    // instead of letting its last line run under the footer.
    if (root.showPreview) rows = Math.max(rows, Style.space(210))
    return Math.min(root.maxListHeight, rows)
  }
  readonly property int cardHeight: root.searchHeight + root.hairline + root.listHeight + root.hairline + root.footerHeight
  readonly property string modeLabel: root.shortcutMode
    ? strings.t("launcher.mode.shortcut")
    : (root.engineMode ? strings.t("launcher.mode.engine")
    : (root.query.charAt(0) === ">" ? strings.t("launcher.mode.commands") : strings.t("launcher.mode.search")))

  // Preview column for the highlighted row.
  readonly property int previewWidth: Style.space(240)
  readonly property var currentRow: root.results.length > 0
    ? root.results[Math.min(root.selectedIndex, root.results.length - 1)]
    : null
  readonly property bool showPreview: root.results.length > 0 && root.cardWidth >= Style.space(640)
  readonly property string previewMeta: {
    var row = root.currentRow
    if (!row) return ""
    var action = row.action || {}
    if (action.type === "file") return String(action.path || "")
    if (action.type === "app") return String(action.id || "")
    if (action.type === "command") return (action.argv || []).join(" ")
    if (action.type === "window") return String(row.subtitle || "")
    if (action.type === "web") return root.engineName
    if (action.type === "copy") return strings.t("launcher.copyResult")
    return ""
  }
  readonly property string previewActionLabel: {
    var row = root.currentRow
    if (!row) return ""
    var action = row.action || {}
    if (action.type === "window") return strings.t("launcher.action.focus")
    if (action.type === "copy") return strings.t("launcher.action.copy")
    if (action.type === "web") return strings.t("launcher.action.search")
    return strings.t("launcher.action.open")
  }

  readonly property var commands: [
    { title: "Lock screen", glyph: "󰌾", argv: ["omarchy-system-lock"] },
    { title: "Suspend", glyph: "󰒲", argv: ["omarchy-toggle-suspend"] },
    { title: "Omarchy menu", glyph: "󰣇", argv: ["omarchy-shell", "shell", "toggle", "omarchy.menu", "{\"menu\":\"root\"}"] },
    { title: "Theme menu", glyph: "󰸌", argv: ["omarchy-shell", "shell", "toggle", "omarchy.menu", "{\"menu\":\"theme\"}"] },
    { title: "Keybindings", glyph: "󰌌", argv: ["omarchy-menu", "keybindings"] },
    { title: "Change search engine…", glyph: "󰖟", special: "engine" },
    { title: "Change launcher shortcut…", glyph: "󰒓", special: "shortcut" }
  ]

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  // ------------------------------------------------------------ lifecycle

  // The window persists between summons, so it has to be moved to whichever
  // output is focused now; otherwise it keeps appearing on the first monitor
  // it ever mapped to.
  function screenForFocusedMonitor() {
    var monitor = Hyprland.focusedMonitor
    var screens = Quickshell.screens
    if (monitor) {
      for (var i = 0; i < screens.length; i++) {
        if (screens[i].name === monitor.name) return screens[i]
      }
    }
    return screens.length > 0 ? screens[0] : null
  }

  function open(payloadJson) {
    var initial = ""
    try {
      var payload = JSON.parse(String(payloadJson || "{}"))
      if (payload && typeof payload.query === "string") initial = payload.query
    } catch (error) {}
    var target = root.screenForFocusedMonitor()
    if (target) overlay.screen = target
    root.opened = true
    // Re-read the saved engine so an edit to launcher.json is picked up
    // without restarting the shell.
    engineShowProc.running = false
    engineShowProc.command = [root.helper, "engine-show"]
    engineShowProc.running = true
    root.shortcutMode = false
    root.pendingChord = ""
    root.shortcutStatus = ""
    root.selectedIndex = 0
    root.query = initial
    input.text = initial
    root.rebuild()
    root.scheduleFiles()
    root.refreshWindows()
    Qt.callLater(function() { input.forceActiveFocus() })
  }

  function close() {
    root.opened = false
  }

  function dismiss() {
    if (root.shell && typeof root.shell.hide === "function") root.shell.hide(root.pluginId)
    root.opened = false
  }

  function toggle(payloadJson) {
    if (root.opened) root.dismiss()
    else root.open(payloadJson)
  }

  // --------------------------------------------------------------- search

  function setQuery(text) {
    root.query = String(text || "")
    if (input.text !== root.query) input.text = root.query
    root.selectedIndex = 0
    root.rebuild()
    root.scheduleFiles()
  }

  function loadApps(raw) {
    try {
      var data = JSON.parse(String(raw || "[]"))
      root.apps = Array.isArray(data) ? data : []
    } catch (error) {
      root.apps = []
    }
    root.appsLoaded = true
    root.rebuild()
  }

  function applyWindowJson(raw) {
    try {
      var data = JSON.parse(String(raw || "[]"))
      root.windows = Array.isArray(data) ? data : []
    } catch (error) {
      root.windows = []
    }
    root.rebuild()
  }

  function receiveFiles(raw) {
    if (root.pendingFileQuery !== root.query.trim()) return
    try {
      var data = JSON.parse(String(raw || "[]"))
      root.files = Array.isArray(data) ? data : []
    } catch (error) {
      root.files = []
    }
    root.rebuild()
  }

  function scheduleFiles() {
    fileDebounce.stop()
    var text = root.query.trim()
    if (root.shortcutMode || text.length < 2 || text.charAt(0) === ">") {
      root.files = []
      return
    }
    root.pendingFileQuery = text
    fileDebounce.restart()
  }

  function startFileSearch() {
    var text = root.pendingFileQuery
    if (!text) return
    filesProc.running = false
    filesProc.command = [root.helper, "files", text, "40"]
    filesProc.running = true
  }

  function refreshWindows() {
    windowsProc.running = false
    windowsProc.command = [root.helper, "windows"]
    windowsProc.running = true
  }

  // ------------------------------------------------------------- results

  function appRow(app) {
    return {
      kind: "app",
      section: strings.t("launcher.section.apps"),
      title: String(app.name || ""),
      subtitle: String(app.comment || ""),
      accessory: "App",
      keywords: Array.isArray(app.keywords) ? app.keywords.join(" ") : "",
      glyph: "󰣇",
      iconSource: app.icon ? Quickshell.iconPath(String(app.icon), true) : "",
      uses: Number(app.uses || 0),
      action: { type: "app", id: String(app.id || ""), exec: Array.isArray(app.exec) ? app.exec : [], terminal: app.terminal === true }
    }
  }

  // Most-used first for the empty state; ties fall back to the helper's
  // alphabetical order.
  function topApps(limit) {
    var copy = root.apps.filter(function(app) { return Number(app.uses || 0) > 0 })
    copy.sort(function(a, b) {
      var ua = Number(a.uses || 0)
      var ub = Number(b.uses || 0)
      if (ub !== ua) return ub - ua
      return String(a.name).localeCompare(String(b.name))
    })
    return copy.slice(0, limit)
  }

  function commandRow(command) {
    return {
      kind: "command",
      section: strings.t("launcher.section.commands"),
      title: String(command.title || ""),
      subtitle: "",
      accessory: "Command",
      glyph: String(command.glyph || "󰘳"),
      iconSource: "",
      action: command.special === "shortcut"
        ? { type: "shortcut" }
        : (command.special === "engine" ? { type: "engine" } : { type: "command", argv: Array.isArray(command.argv) ? command.argv : [] })
    }
  }

  function fileRow(path) {
    return {
      kind: "file",
      section: strings.t("launcher.section.files"),
      title: Model.basename(path),
      subtitle: Model.homeRelative(Model.dirname(path), root.home),
      accessory: "File",
      glyph: "󰈔",
      iconSource: "",
      action: { type: "file", path: String(path) }
    }
  }

  function windowRow(entry) {
    var detail = String(entry.class || "")
    if (entry.workspace) detail += (detail ? " · " : "") + String(entry.workspace)
    return {
      kind: "window",
      section: strings.t("launcher.section.windows"),
      title: String(entry.title || ""),
      subtitle: detail,
      accessory: "Window",
      glyph: "󰖯",
      iconSource: "",
      action: { type: "window", address: String(entry.address || "") }
    }
  }

  function webRow(text) {
    return {
      kind: "web",
      section: strings.t("launcher.section.web"),
      title: strings.t("launcher.searchWeb").arg(text),
      subtitle: root.engineName,
      accessory: "Web",
      glyph: "󰖟",
      iconSource: "",
      action: { type: "web", query: text, url: root.engineUrl }
    }
  }

  function rebuild() {
    if (root.shortcutMode || root.engineMode) {
      root.results = []
      root.sectionCount = 0
      return
    }
    var text = root.query.trim()
    var out = []
    var sections = []

    function push(row) {
      out.push(row)
      if (sections.length === 0 || sections[sections.length - 1] !== row.section) sections.push(row.section)
    }

    if (text === "") {
      var frequent = root.topApps(6)
      for (var a = 0; a < frequent.length; a++) push(root.appRow(frequent[a]))
      for (var c = 0; c < Math.min(3, root.commands.length); c++) push(root.commandRow(root.commands[c]))
    } else if (text.charAt(0) === ">") {
      var needle = text.slice(1).trim()
      var commandRows = []
      for (var i = 0; i < root.commands.length; i++) commandRows.push(root.commandRow(root.commands[i]))
      var rankedCommands = needle ? Model.rank(needle, commandRows, function(row) { return [row.title] }) : commandRows
      for (var r = 0; r < rankedCommands.length; r++) push(rankedCommands[r])
    } else {
      var conversion = Calc.convert(text)
      if (conversion) {
        push({
          kind: "convert",
          section: strings.t("launcher.section.convert"),
          title: conversion.text,
          subtitle: conversion.detail,
          accessory: "Copy",
          glyph: "󰑤",
          iconSource: "",
          action: { type: "copy", text: conversion.text }
        })
      } else {
        var calculation = Calc.evaluate(text)
        if (calculation) {
          push({
            kind: "calc",
            section: strings.t("launcher.section.calc"),
            title: calculation.text,
            subtitle: strings.t("launcher.copyResult"),
            accessory: "Copy",
            glyph: "󰃬",
            iconSource: "",
            action: { type: "copy", text: calculation.text }
          })
        }
      }

      var appRows = []
      for (var p = 0; p < root.apps.length; p++) appRows.push(root.appRow(root.apps[p]))
      var rankedApps = Model.rank(text, appRows, function(row) { return [row.title, row.subtitle, row.keywords] }, 60, 0.6)
      for (var ap = 0; ap < Math.min(5, rankedApps.length); ap++) push(rankedApps[ap])

      var windowRows = []
      for (var w = 0; w < root.windows.length; w++) windowRows.push(root.windowRow(root.windows[w]))
      var rankedWindows = Model.rank(text, windowRows, function(row) { return [row.title, row.subtitle] }, 60, 0.6)
      for (var wi = 0; wi < Math.min(3, rankedWindows.length); wi++) push(rankedWindows[wi])

      var fileRows = []
      for (var f = 0; f < root.files.length; f++) fileRows.push(root.fileRow(root.files[f]))
      var rankedFiles = Model.rank(text, fileRows, function(row) { return [row.title, row.subtitle] }, 40, 0.4)
      for (var fi = 0; fi < Math.min(4, rankedFiles.length); fi++) push(rankedFiles[fi])

      var rankedMoreCommands = Model.rank(text, (function() {
        var rows = []
        for (var q = 0; q < root.commands.length; q++) rows.push(root.commandRow(root.commands[q]))
        return rows
      })(), function(row) { return [row.title] }, 200, 0.6)
      for (var cm = 0; cm < Math.min(2, rankedMoreCommands.length); cm++) push(rankedMoreCommands[cm])

      push(root.webRow(text))
    }

    root.results = out.slice(0, 14)
    root.sectionCount = sections.length
    root.selectedIndex = Model.clampSelection(root.selectedIndex, root.results.length)
  }

  function move(delta) {
    var count = root.results.length
    if (count === 0) return
    root.selectedIndex = (root.selectedIndex + delta + count) % count
    list.positionViewAtIndex(root.selectedIndex, ListView.Contain)
  }

  function activate() {
    if (root.shortcutMode) {
      root.applyShortcut()
      return
    }
    var row = root.results[root.selectedIndex]
    if (!row) return
    var action = row.action || {}
    if (action.type === "shortcut") {
      root.enterShortcutMode()
      return
    }
    if (action.type === "engine") {
      root.enterEngineMode()
      return
    }
    if (action.type === "app") {
      Quickshell.execDetached([root.helper, "record", action.id])
      if (action.terminal) Quickshell.execDetached(["xdg-terminal-exec", "--"].concat(action.exec))
      else Quickshell.execDetached(["gtk-launch", action.id])
    } else if (action.type === "file") {
      Quickshell.execDetached(["xdg-open", action.path])
    } else if (action.type === "window") {
      Quickshell.execDetached(["hyprctl", "dispatch", "focuswindow", "address:" + action.address])
    } else if (action.type === "command") {
      Quickshell.execDetached(action.argv)
    } else if (action.type === "web") {
      var base = String(action.url || root.engineUrl || "https://duckduckgo.com/?q=")
      Quickshell.execDetached(["xdg-open", base + encodeURIComponent(action.query)])
    } else if (action.type === "copy") {
      clipboard.text = String(action.text || "")
      clipboard.selectAll()
      clipboard.copy()
    }
    root.dismiss()
  }

  // ------------------------------------------------------------ shortcut

  function enterShortcutMode() {
    root.shortcutMode = true
    root.pendingChord = ""
    root.shortcutStatus = ""
    root.query = ""
    input.text = ""
    root.rebuild()
    showChordProc.running = false
    showChordProc.command = [root.helper, "show"]
    showChordProc.running = true
    Qt.callLater(function() { input.forceActiveFocus() })
  }

  function exitShortcutMode() {
    root.shortcutMode = false
    root.pendingChord = ""
    root.shortcutStatus = ""
    root.setQuery("")
    Qt.callLater(function() { input.forceActiveFocus() })
  }

  function receiveChord(raw) {
    try {
      var data = JSON.parse(String(raw || "{}"))
      if (data && data.chord) root.currentChord = String(data.chord)
      if (data && data.default) root.defaultChord = String(data.default)
    } catch (error) {}
  }

  function receiveBind(raw) {
    var data = null
    try {
      data = JSON.parse(String(raw || "{}"))
    } catch (error) {}
    if (!data) {
      root.shortcutStatus = strings.t("launcher.shortcut.failed").arg("unexpected reply")
      return
    }
    if (data.error) {
      root.shortcutStatus = strings.t("launcher.shortcut.failed").arg(String(data.error))
      return
    }
    root.currentChord = String(data.chord || "")
    root.pendingChord = ""
    root.shortcutStatus = strings.t("launcher.shortcut.saved").arg(root.currentChord)
  }

  function applyShortcut() {
    if (!root.pendingChord) return
    bindProc.running = false
    bindProc.command = [root.helper, "bind", root.pendingChord]
    bindProc.running = true
  }

  function chordKeyName(event) {
    var key = event.key
    if (key >= Qt.Key_A && key <= Qt.Key_Z) return String.fromCharCode(65 + (key - Qt.Key_A))
    if (key >= Qt.Key_0 && key <= Qt.Key_9) return String.fromCharCode(48 + (key - Qt.Key_0))
    if (key >= Qt.Key_F1 && key <= Qt.Key_F12) return "F" + (1 + key - Qt.Key_F1)
    switch (key) {
      case Qt.Key_Space: return "SPACE"
      case Qt.Key_Return:
      case Qt.Key_Enter: return "RETURN"
      case Qt.Key_Tab: return "TAB"
      case Qt.Key_Escape: return "ESCAPE"
      case Qt.Key_Up: return "UP"
      case Qt.Key_Down: return "DOWN"
      case Qt.Key_Left: return "LEFT"
      case Qt.Key_Right: return "RIGHT"
      case Qt.Key_Home: return "HOME"
      case Qt.Key_End: return "END"
      case Qt.Key_PageUp: return "PAGEUP"
      case Qt.Key_PageDown: return "PAGEDOWN"
      case Qt.Key_Backspace: return "BACKSPACE"
      case Qt.Key_Delete: return "DELETE"
      case Qt.Key_Insert: return "INSERT"
    }
    var text = String(event.text || "")
    if (text.length === 1) {
      var punctuation = {
        " ": "SPACE", ".": "PERIOD", ",": "COMMA", "/": "SLASH", ";": "SEMICOLON",
        "-": "MINUS", "=": "EQUAL", "\\": "BACKSLASH", "`": "GRAVE",
        "'": "APOSTROPHE", "[": "BRACKETLEFT", "]": "BRACKETRIGHT"
      }
      if (punctuation[text]) return punctuation[text]
      if (/[a-zA-Z0-9]/.test(text)) return text.toUpperCase()
    }
    return ""
  }

  // ---------------------------------------------------------- search engine

  function enterEngineMode() {
    root.engineMode = true
    root.setQuery("")
    root.engines = []
    root.engineIndex = 0
    engineListProc.running = false
    engineListProc.command = [root.helper, "engine-list"]
    engineListProc.running = true
    Qt.callLater(function() { input.forceActiveFocus() })
  }

  function exitEngineMode() {
    root.engineMode = false
    root.setQuery("")
    Qt.callLater(function() { input.forceActiveFocus() })
  }

  function loadEngines(raw) {
    try {
      var data = JSON.parse(String(raw || "[]"))
      root.engines = Array.isArray(data) ? data : []
    } catch (error) {
      root.engines = []
    }
    for (var i = 0; i < root.engines.length; i++) {
      if (root.engines[i].id === root.engineId) {
        root.engineIndex = i
        break
      }
    }
  }

  function receiveEngine(raw) {
    try {
      var data = JSON.parse(String(raw || "{}"))
      if (data && data.id) {
        root.engineId = String(data.id)
        root.engineName = String(data.name || data.id)
        root.engineUrl = String(data.url || "https://duckduckgo.com/?q=")
        if (!root.engineMode && !root.shortcutMode) root.rebuild()
      }
    } catch (error) {}
  }

  function applyEngine() {
    var engine = root.engines[root.engineIndex]
    if (!engine) return
    engineSetProc.running = false
    engineSetProc.command = [root.helper, "engine-set", String(engine.id)]
    engineSetProc.running = true
  }

  function receiveEngineSet(raw) {
    root.receiveEngine(raw)
    root.exitEngineMode()
  }

  function handleEngineKey(event) {
    if (event.key === Qt.Key_Escape) {
      root.exitEngineMode()
      event.accepted = true
      return
    }
    if (event.key === Qt.Key_Up) {
      if (root.engines.length > 0) root.engineIndex = (root.engineIndex - 1 + root.engines.length) % root.engines.length
      event.accepted = true
      return
    }
    if (event.key === Qt.Key_Down || event.key === Qt.Key_Tab) {
      if (root.engines.length > 0) root.engineIndex = (root.engineIndex + 1) % root.engines.length
      event.accepted = true
      return
    }
    if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
      root.applyEngine()
      event.accepted = true
      return
    }
  }

  function handleShortcutKey(event) {
    if (event.key === Qt.Key_Escape) {
      root.exitShortcutMode()
      event.accepted = true
      return
    }
    if (event.key === Qt.Key_Backspace) {
      root.pendingChord = root.defaultChord
      event.accepted = true
      return
    }
    if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
      root.applyShortcut()
      event.accepted = true
      return
    }
    var name = root.chordKeyName(event)
    if (!name) return
    var modifiers = []
    if (event.modifiers & Qt.MetaModifier) modifiers.push("SUPER")
    if (event.modifiers & Qt.ControlModifier) modifiers.push("CTRL")
    if (event.modifiers & Qt.AltModifier) modifiers.push("ALT")
    if (event.modifiers & Qt.ShiftModifier) modifiers.push("SHIFT")
    if (modifiers.length === 0 && !/^F([1-9]|1[0-2])$/.test(name)) return
    root.pendingChord = modifiers.concat([name]).join(" + ")
    event.accepted = true
  }

  // ------------------------------------------------------------ processes

  Process {
    id: appsProc
    command: [root.helper, "apps"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.loadApps(text)
    }
    Component.onCompleted: running = true
  }

  Process {
    id: windowsProc
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.applyWindowJson(text)
    }
  }

  Process {
    id: filesProc
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.receiveFiles(text)
    }
  }

  Process {
    id: showChordProc
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.receiveChord(text)
    }
  }

  Process {
    id: bindProc
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.receiveBind(text)
    }
  }

  Process {
    id: engineShowProc
    command: [root.helper, "engine-show"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.receiveEngine(text)
    }
  }

  Process {
    id: engineListProc
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.loadEngines(text)
    }
  }

  Process {
    id: engineSetProc
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.receiveEngineSet(text)
    }
  }

  Timer {
    id: fileDebounce
    interval: 140
    repeat: false
    onTriggered: root.startFileSearch()
  }

  TextEdit {
    id: clipboard
    visible: false
  }

  // ------------------------------------------------------------------- UI

  PanelWindow {
    id: overlay
    visible: root.opened
    anchors.top: true
    anchors.left: true
    anchors.right: true
    anchors.bottom: true
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive
    WlrLayershell.namespace: "jason-launcher"

    Rectangle {
      anchors.fill: parent
      color: root.scrim
    }

    MouseArea {
      anchors.fill: parent
      onClicked: root.dismiss()
    }

    Item {
      id: cardHost
      width: root.cardWidth
      height: Math.min(overlay.height - root.topMargin - Style.space(32), root.cardHeight)
      anchors.horizontalCenter: parent.horizontalCenter
      anchors.top: parent.top
      anchors.topMargin: root.topMargin

      // The effect draws the card plus a soft shadow behind it; the card below
      // covers the source copy, leaving only the shadow around the edges.
      MultiEffect {
        anchors.fill: card
        source: card
        shadowEnabled: true
        shadowColor: "#000000"
        shadowBlur: 1.0
        shadowOpacity: 0.7
        shadowHorizontalOffset: 0
        shadowVerticalOffset: Style.space(8)
      }

      BorderSurface {
        id: card
        anchors.fill: parent
        radius: Style.cornerRadius
        color: Util.alpha(root.background, 0.97)
        borderSpec: root.borderSpec
        clip: true

        // A hair of light down from the top edge: enough to read as glass
        // rather than a flat cut-out, gone before it reaches the first row.
        Rectangle {
          anchors.fill: parent
          radius: card.radius
          gradient: Gradient {
            GradientStop { position: 0.0; color: Util.alpha("#ffffff", 0.05) }
            GradientStop { position: 0.12; color: "transparent" }
          }
        }

        MouseArea { anchors.fill: parent; onClicked: {} }

        Column {
        anchors.fill: parent
        spacing: 0

        // ---- search field
        Item {
          width: parent.width
          height: root.searchHeight

          Text {
            id: searchGlyph
            anchors.left: parent.left
            anchors.leftMargin: Style.space(18)
            anchors.verticalCenter: parent.verticalCenter
            text: "󰍉"
            color: root.accent
            font.family: root.fontFamily
            font.pixelSize: Style.font.title
          }

          TextInput {
            id: input
            anchors.left: searchGlyph.right
            anchors.leftMargin: Style.space(12)
            anchors.right: modePill.left
            anchors.rightMargin: Style.space(14)
            anchors.verticalCenter: parent.verticalCenter
            color: root.foreground
            selectionColor: Util.alpha(root.accent, 0.45)
            selectedTextColor: root.foreground
            font.family: root.fontFamily
            font.pixelSize: Math.round(Style.font.baseSize * 1.45)
            clip: true
            selectByMouse: true
            readOnly: root.shortcutMode || root.engineMode
            onTextChanged: if (text !== root.query) root.setQuery(text)

            Keys.onPressed: function(event) {
              if (root.engineMode) {
                root.handleEngineKey(event)
                return
              }
              if (root.shortcutMode) {
                root.handleShortcutKey(event)
                return
              }
              if (event.key === Qt.Key_Escape) {
                if (root.query !== "") root.setQuery("")
                else root.dismiss()
                event.accepted = true
              } else if (event.key === Qt.Key_Up) {
                root.move(-1)
                event.accepted = true
              } else if (event.key === Qt.Key_Down || event.key === Qt.Key_Tab) {
                root.move(1)
                event.accepted = true
              } else if (event.key === Qt.Key_PageUp) {
                root.move(-5)
                event.accepted = true
              } else if (event.key === Qt.Key_PageDown) {
                root.move(5)
                event.accepted = true
              } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                root.activate()
                event.accepted = true
              }
            }
          }

          Text {
            anchors.left: input.left
            anchors.right: input.right
            anchors.verticalCenter: parent.verticalCenter
            visible: input.text.length === 0
            text: strings.t("launcher.placeholder")
            color: root.foreground
            opacity: 0.42
            elide: Text.ElideRight
            font.family: root.fontFamily
            font.pixelSize: input.font.pixelSize
          }

          Rectangle {
            id: modePill
            anchors.right: parent.right
            anchors.rightMargin: Style.space(16)
            anchors.verticalCenter: parent.verticalCenter
            width: modeText.implicitWidth + Style.space(16)
            height: Style.space(22)
            radius: height / 2
            color: Util.alpha(root.accent, 0.12)
            border.width: Math.max(1, root.hairline)
            border.color: Util.alpha(root.accent, 0.28)

            Text {
              id: modeText
              anchors.centerIn: parent
              text: root.modeLabel
              color: root.accent
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
              font.letterSpacing: 1.2
              font.bold: true
            }
          }
        }

        Rectangle {
          width: parent.width - Style.space(24)
          height: root.hairline
          anchors.horizontalCenter: parent.horizontalCenter
          color: root.foreground
          opacity: 0.08
        }

        // ---- results
        Item {
          width: parent.width
          height: !root.shortcutMode && root.results.length > 0 ? root.listHeight : 0
          visible: !root.shortcutMode

          ListView {
            id: list
            width: previewPane.visible ? parent.width - previewPane.width - root.hairline : parent.width
            height: parent.height
            model: root.results
            clip: true
            boundsBehavior: Flickable.StopAtBounds

          delegate: Item {
            id: entry
            required property int index
            required property var modelData
            readonly property bool showHeader: index === 0 || root.results[index - 1].section !== modelData.section

            width: list.width
            height: (showHeader ? root.sectionHeight : 0) + root.rowHeight

            Item {
              visible: entry.showHeader
              width: parent.width
              height: root.sectionHeight

              Text {
                id: sectionLabel
                anchors.left: parent.left
                anchors.leftMargin: Style.space(18)
                anchors.bottom: parent.bottom
                anchors.bottomMargin: Style.space(4)
                text: entry.modelData.section
                color: root.foreground
                opacity: 0.45
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                font.letterSpacing: 1.2
                font.bold: true
              }

              Rectangle {
                anchors.left: sectionLabel.right
                anchors.leftMargin: Style.space(10)
                anchors.right: parent.right
                anchors.rightMargin: Style.space(18)
                anchors.verticalCenter: sectionLabel.verticalCenter
                height: root.hairline
                color: root.foreground
                opacity: 0.08
              }
            }

            Rectangle {
              id: row
              x: Style.space(6)
              y: entry.showHeader ? root.sectionHeight : 0
              width: parent.width - Style.space(12)
              height: root.rowHeight - Style.space(2)
              radius: Math.max(0, Style.cornerRadius - Style.space(2))
              color: entry.index === root.selectedIndex
                ? Util.alpha(root.accent, 0.16)
                : (rowMouse.containsMouse ? Util.alpha(root.foreground, 0.06) : "transparent")

              Rectangle {
                width: Math.max(2, Style.space(2))
                height: parent.height - Style.space(12)
                radius: width / 2
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                visible: entry.index === root.selectedIndex
                color: root.accent
              }

              Rectangle {
                id: rowIcon
                anchors.left: parent.left
                anchors.leftMargin: Style.space(10)
                anchors.verticalCenter: parent.verticalCenter
                width: Style.space(28)
                height: Style.space(28)
                radius: Style.cornerRadius > 0 ? Math.min(Style.cornerRadius, Style.space(7)) : 0
                color: entry.index === root.selectedIndex
                  ? Util.alpha(root.accent, 0.18)
                  : Util.alpha(root.foreground, 0.06)

                Text {
                  anchors.centerIn: parent
                  visible: !entry.modelData.iconSource
                  text: entry.modelData.glyph
                  color: entry.index === root.selectedIndex ? root.accent : root.foreground
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.title
                }

                Image {
                  anchors.centerIn: parent
                  visible: !!entry.modelData.iconSource
                  source: entry.modelData.iconSource || ""
                  sourceSize.width: Style.space(20)
                  sourceSize.height: Style.space(20)
                  width: Style.space(20)
                  height: Style.space(20)
                  fillMode: Image.PreserveAspectFit
                  smooth: true
                }
              }

              Text {
                id: accessory
                anchors.right: parent.right
                anchors.rightMargin: Style.space(10)
                anchors.verticalCenter: parent.verticalCenter
                text: entry.index === root.selectedIndex ? "↵" : (entry.modelData.accessory || "")
                color: entry.index === root.selectedIndex ? root.accent : root.foreground
                opacity: entry.index === root.selectedIndex ? 1 : 0.3
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                font.letterSpacing: 0.5
              }

              Column {
                anchors.left: rowIcon.right
                anchors.leftMargin: Style.space(12)
                anchors.right: accessory.left
                anchors.rightMargin: Style.space(10)
                anchors.verticalCenter: parent.verticalCenter
                spacing: Style.space(1)

                Text {
                  width: parent.width
                  text: entry.modelData.title
                  textFormat: Text.PlainText
                  elide: Text.ElideRight
                  color: root.foreground
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.body
                  font.bold: entry.index === root.selectedIndex
                }

                Text {
                  width: parent.width
                  visible: text !== ""
                  text: entry.modelData.subtitle || ""
                  textFormat: Text.PlainText
                  elide: Text.ElideRight
                  color: root.foreground
                  opacity: 0.5
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.bodySmall
                }
              }

              MouseArea {
                id: rowMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onEntered: root.selectedIndex = entry.index
                onClicked: {
                  root.selectedIndex = entry.index
                  root.activate()
                }
              }
            }
          }
        }

          Rectangle {
            id: previewDivider
            visible: previewPane.visible
            x: list.width
            width: root.hairline
            height: parent.height
            color: root.foreground
            opacity: 0.08
          }

          Item {
            id: previewPane
            visible: root.showPreview
            anchors.right: parent.right
            width: root.previewWidth
            height: parent.height
            clip: true

            Column {
              anchors.left: parent.left
              anchors.right: parent.right
              anchors.top: parent.top
              anchors.leftMargin: Style.space(18)
              anchors.rightMargin: Style.space(18)
              anchors.topMargin: Style.space(20)
              spacing: Style.space(10)

              Rectangle {
                width: Style.space(46)
                height: width
                radius: Style.cornerRadius > 0 ? Math.min(Style.cornerRadius, Style.space(10)) : 0
                color: Util.alpha(root.accent, 0.12)

                Text {
                  anchors.centerIn: parent
                  visible: !(root.currentRow && root.currentRow.iconSource)
                  text: root.currentRow ? root.currentRow.glyph : ""
                  color: root.accent
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.display
                }

                Image {
                  anchors.centerIn: parent
                  visible: !!(root.currentRow && root.currentRow.iconSource)
                  source: root.currentRow ? (root.currentRow.iconSource || "") : ""
                  sourceSize.width: Style.space(32)
                  sourceSize.height: Style.space(32)
                  width: Style.space(32)
                  height: Style.space(32)
                  fillMode: Image.PreserveAspectFit
                  smooth: true
                }
              }

              Text {
                width: parent.width
                text: root.currentRow ? root.currentRow.title : ""
                textFormat: Text.PlainText
                wrapMode: Text.WordWrap
                maximumLineCount: 2
                elide: Text.ElideRight
                color: root.foreground
                font.family: root.fontFamily
                font.pixelSize: Style.font.title
                font.bold: true
              }

              Text {
                width: parent.width
                visible: text !== ""
                text: root.currentRow ? (root.currentRow.subtitle || "") : ""
                textFormat: Text.PlainText
                wrapMode: Text.WordWrap
                maximumLineCount: 4
                elide: Text.ElideRight
                color: root.foreground
                opacity: 0.55
                font.family: root.fontFamily
                font.pixelSize: Style.font.bodySmall
              }

              Text {
                width: parent.width
                visible: text !== ""
                text: root.previewMeta
                textFormat: Text.PlainText
                wrapMode: Text.WrapAnywhere
                maximumLineCount: 3
                elide: Text.ElideRight
                color: root.foreground
                opacity: 0.35
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
              }
            }

            Row {
              anchors.left: parent.left
              anchors.bottom: parent.bottom
              anchors.leftMargin: Style.space(18)
              anchors.bottomMargin: Style.space(16)
              spacing: Style.space(6)

                Rectangle {
                  anchors.verticalCenter: parent.verticalCenter
                  width: Style.space(18)
                  height: Style.space(18)
                  radius: Style.space(4)
                  color: Util.alpha(root.accent, 0.16)

                  Text {
                    anchors.centerIn: parent
                    text: "↵"
                    color: root.accent
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.caption
                  }
                }

                Text {
                  anchors.verticalCenter: parent.verticalCenter
                  text: root.previewActionLabel
                  color: root.accent
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                }
              }
          }
        }

        // ---- empty state
        Item {
          width: parent.width
          height: !root.shortcutMode && !root.engineMode && root.results.length === 0 ? root.listHeight : 0
          visible: !root.shortcutMode && !root.engineMode && root.results.length === 0

          Column {
            anchors.centerIn: parent
            width: parent.width - Style.space(64)
            spacing: Style.space(10)

            Text {
              width: parent.width
              horizontalAlignment: Text.AlignHCenter
              text: "󰍉"
              color: root.foreground
              opacity: 0.22
              font.family: root.fontFamily
              font.pixelSize: Style.font.displayLarge
            }

            Text {
              width: parent.width
              horizontalAlignment: Text.AlignHCenter
              wrapMode: Text.WordWrap
              text: root.query.trim() === ""
                ? strings.t("launcher.emptyHint")
                : strings.t("launcher.noResults").arg(root.query.trim())
              textFormat: Text.PlainText
              color: root.foreground
              opacity: 0.55
              font.family: root.fontFamily
              font.pixelSize: Style.font.body
            }
          }
        }

        // ---- search engine picker
        Item {
          width: parent.width
          height: root.engineMode ? root.listHeight : 0
          visible: root.engineMode

          Column {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: Style.space(10)
            spacing: Style.space(2)

            Repeater {
              model: root.engines

              Rectangle {
                required property int index
                required property var modelData
                width: parent.width
                height: root.rowHeight - Style.space(2)
                radius: Math.max(0, Style.cornerRadius - Style.space(2))
                color: index === root.engineIndex
                  ? Util.alpha(root.accent, 0.16)
                  : (engineMouse.containsMouse ? Util.alpha(root.foreground, 0.06) : "transparent")

                Text {
                  id: engineGlyph
                  anchors.left: parent.left
                  anchors.leftMargin: Style.space(12)
                  anchors.verticalCenter: parent.verticalCenter
                  text: "󰖟"
                  color: index === root.engineIndex ? root.accent : root.foreground
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.title
                }

                Column {
                  anchors.left: engineGlyph.right
                  anchors.leftMargin: Style.space(12)
                  anchors.right: engineCheck.left
                  anchors.rightMargin: Style.space(10)
                  anchors.verticalCenter: parent.verticalCenter
                  spacing: Style.space(1)

                  Text {
                    width: parent.width
                    text: modelData.name
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    color: root.foreground
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.body
                    font.bold: index === root.engineIndex
                  }

                  Text {
                    width: parent.width
                    text: modelData.url
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    color: root.foreground
                    opacity: 0.4
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.bodySmall
                  }
                }

                Text {
                  id: engineCheck
                  anchors.right: parent.right
                  anchors.rightMargin: Style.space(12)
                  anchors.verticalCenter: parent.verticalCenter
                  text: modelData.id === root.engineId ? "󰄲" : ""
                  color: root.accent
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.title
                }

                MouseArea {
                  id: engineMouse
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onClicked: {
                    root.engineIndex = index
                    root.applyEngine()
                  }
                }
              }
            }
          }
        }

        // ---- shortcut editor
        Item {
          width: parent.width
          height: root.shortcutBodyHeight
          visible: root.shortcutMode

          Column {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.leftMargin: Style.space(20)
            anchors.rightMargin: Style.space(20)
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.space(10)

            Text {
              text: strings.t("launcher.shortcut.title")
              color: root.foreground
              font.family: root.fontFamily
              font.pixelSize: Style.font.title
              font.bold: true
            }

            Text {
              text: strings.t("launcher.shortcut.current").arg(root.currentChord || "…")
              color: root.foreground
              opacity: 0.6
              font.family: root.fontFamily
              font.pixelSize: Style.font.body
            }

            Rectangle {
              width: parent.width
              height: Style.space(52)
              radius: Style.cornerRadius
              color: Util.alpha(root.foreground, 0.05)
              border.width: Math.max(1, root.hairline)
              border.color: Util.alpha(root.accent, 0.55)

              Text {
                anchors.centerIn: parent
                text: root.pendingChord || strings.t("launcher.shortcut.press")
                color: root.pendingChord ? root.accent : root.foreground
                opacity: root.pendingChord ? 1 : 0.5
                font.family: root.fontFamily
                font.pixelSize: Style.font.heading
                font.bold: !!root.pendingChord
              }
            }

            Text {
              width: parent.width
              wrapMode: Text.WordWrap
              text: root.shortcutStatus || strings.t("launcher.shortcut.hint")
              textFormat: Text.PlainText
              color: root.foreground
              opacity: root.shortcutStatus ? 0.85 : 0.45
              font.family: root.fontFamily
              font.pixelSize: Style.font.bodySmall
            }
          }
        }

        Rectangle {
          width: parent.width - Style.space(24)
          height: root.hairline
          anchors.horizontalCenter: parent.horizontalCenter
          color: root.foreground
          opacity: 0.08
        }

        // ---- footer
        Item {
          width: parent.width
          height: root.footerHeight

          Row {
            anchors.left: parent.left
            anchors.leftMargin: Style.space(16)
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.space(14)

            Row {
              visible: !root.shortcutMode
              spacing: Style.space(5)
              Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: navigateKeys.implicitWidth + Style.space(10)
                height: Style.space(18)
                radius: Style.space(4)
                color: Util.alpha(root.foreground, 0.08)
                Text {
                  id: navigateKeys
                  anchors.centerIn: parent
                  text: "↑↓"
                  color: root.foreground
                  opacity: 0.75
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                }
              }
              Text {
                anchors.verticalCenter: parent.verticalCenter
                text: strings.t("launcher.footer.navigate")
                color: root.foreground
                opacity: 0.38
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
              }
            }

            Row {
              spacing: Style.space(5)
              Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: openKeys.implicitWidth + Style.space(10)
                height: Style.space(18)
                radius: Style.space(4)
                color: Util.alpha(root.foreground, 0.08)
                Text {
                  id: openKeys
                  anchors.centerIn: parent
                  text: "↵"
                  color: root.foreground
                  opacity: 0.75
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                }
              }
              Text {
                anchors.verticalCenter: parent.verticalCenter
                text: root.shortcutMode || root.engineMode ? strings.t("launcher.footer.save") : strings.t("launcher.footer.open")
                color: root.foreground
                opacity: 0.38
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
              }
            }

            Row {
              spacing: Style.space(5)
              Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: escKeys.implicitWidth + Style.space(10)
                height: Style.space(18)
                radius: Style.space(4)
                color: Util.alpha(root.foreground, 0.08)
                Text {
                  id: escKeys
                  anchors.centerIn: parent
                  text: "esc"
                  color: root.foreground
                  opacity: 0.75
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                }
              }
              Text {
                anchors.verticalCenter: parent.verticalCenter
                text: root.shortcutMode || root.engineMode ? strings.t("launcher.footer.cancel") : strings.t("launcher.footer.close")
                color: root.foreground
                opacity: 0.38
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
              }
            }

            Row {
              visible: root.shortcutMode
              spacing: Style.space(5)
              Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: resetKeys.implicitWidth + Style.space(10)
                height: Style.space(18)
                radius: Style.space(4)
                color: Util.alpha(root.foreground, 0.08)
                Text {
                  id: resetKeys
                  anchors.centerIn: parent
                  text: "⌫"
                  color: root.foreground
                  opacity: 0.75
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                }
              }
              Text {
                anchors.verticalCenter: parent.verticalCenter
                text: strings.t("launcher.footer.reset")
                color: root.foreground
                opacity: 0.38
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
              }
            }
          }

          Text {
            visible: !root.shortcutMode && root.results.length > 0
            anchors.right: parent.right
            anchors.rightMargin: Style.space(18)
            anchors.verticalCenter: parent.verticalCenter
            text: strings.tn("launcher.footer.results", root.results.length).arg(Commons.I18n.formatNumber(root.results.length))
            color: root.foreground
            opacity: 0.3
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
          }
        }
      }
    }
  }
}
}
