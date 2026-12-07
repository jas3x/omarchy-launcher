# Launcher

A Spotlight-style launcher for the Omarchy shell: one keyboard-first overlay
for apps, files, windows, calculator, unit conversion, commands and web search.

Summoned with **SUPER + A** by default.

## Features

- **Apps** from every XDG desktop entry, with real themed icons, fuzzy ranking
  and most-used-first suggestions on the empty screen.
- **Files** by name under `$HOME` (via `fd`), searched in the background so
  typing never blocks.
- **Windows** open in Hyprland, ranked by title and class, focused on Enter.
- **Calculator**: `12*8`, `sqrt(16)`, `2^10`, `sin(pi/2)`, `50%`.
- **Unit conversion**: `10 km to mi`, `1 gib to mib`, `10 c to f`.
- **Commands** with a `>` prefix: lock, suspend, Omarchy menu, theme menu,
  keybindings, shortcut settings.
- **Web search** fallback with DuckDuckGo.
- **Preview column** for the highlighted row: app details, full file path,
  window class and workspace, or what Enter will do.
- Enter opens the selected row, Up/Down or Tab move, Esc clears then closes.

## Changing the search engine

Open the launcher and run `>engine`, pick an engine with the arrow keys and
press Enter. The choice is saved in `~/.config/omarchy/launcher.json`:

```json
{ "webSearchEngine": "duckduckgo" }
```

Available ids: `duckduckgo`, `google`, `bing`, `brave`, `startpage`, `kagi`.
(Omarchy has no system-wide default search engine, so this is the launcher's
own setting.)

## Changing the shortcut

Open the launcher and run `>shortcut`, then press the new chord and Enter.
Backspace resets the recorder to the default, Esc cancels.

From a terminal, the same thing:

```bash
~/.config/omarchy/plugins/jason.launcher/bin/launcher-helper bind "SUPER + SPACE"
```

The shortcut lives in a managed block at the end of
`~/.config/hypr/bindings.lua`, and every change reloads Hyprland. The launcher
takes over its chord: whatever was bound there before (Exposé, for SUPER + A)
is unbound, and the chord it leaves behind is not given back automatically.
Rebind it by editing `bindings.lua` if you want it back.

## Requirements

- `python3` for `bin/launcher-helper`
- `fd` for file search (optional; everything else works without it)
- `gtk-launch` and `xdg-terminal-exec` for launching apps (terminal apps use
  the latter)
- Hyprland, for `hyprctl` window focus and the shortcut reload

## Files

| File | Purpose |
|------|---------|
| `Launcher.qml` | The overlay: input, keyboard handling, providers, UI |
| `Model.js` | Fuzzy scoring and ranking |
| `Calc.js` | Expression evaluator and unit conversion |
| `bin/launcher-helper` | Desktop entries, file search, windows, shortcut block, engine setting |
| `i18n/en.json` | UI strings |

## Enable / disable

```bash
omarchy plugin enable jason.launcher
omarchy plugin disable jason.launcher
```
