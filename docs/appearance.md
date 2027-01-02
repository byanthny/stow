# Appearance

Open **Stow → Settings → Appearance** to choose a preset, colors, background opacity, and separate interface and note fonts. Font menus search installed font names; sizes are in points. Note fonts also set the size of titles and headings, while code keeps its monospaced styling. Changes apply to the board and open notes and are saved locally.

<img src="images/appearance.png" width="440" alt="Stow settings after a search for Appearance">

Opacity affects background fills, never text or controls. Overlapping backgrounds can look more opaque than the selected value. macOS **Accessibility → Display → Reduce transparency** keeps backgrounds solid without changing the saved preference. Stow uses native window transparency without blur.

## Copy and edit a config

Themes use short `key = value` plaintext configs. Start with [graphite.conf](themes/graphite.conf):

```ini
preset = graphite
font-family = Menlo
font-size = 14
background-opacity = 0.85
```

**Copy config** copies the current appearance as text. **Edit config…** opens a native sheet where you can paste or edit a config and apply it. **Export…** saves a `.conf` file; **Import…** reads one. Import or apply the text again after editing an exported file; Stow does not watch it.

Each config starts from its named preset, then applies the supplied overrides. Without `preset`, the base is `stow`. Omitted settings reset to that base's defaults, rather than keeping values from the previously active theme. A short config is enough; it need not list the entire palette.

Blank lines and full-line comments beginning with `#` are allowed. A `#` inside a color value is part of the hex color, not a comment:

```ini
# a small variation on the light preset
preset = paper
name = Paper notes
note = #FFF9E8
```

## Settings

| key | accepted value |
| --- | --- |
| `preset` | `stow`, `graphite`, or `paper`; default `stow` |
| `name` | 1–80 characters, no control characters |
| `color-scheme` | `dark` or `light` |
| `background`, `surface`, `note`, `text`, `muted`, `amber`, `red`, `green` | `#RRGGBB`; Settings calls `amber` Attention, `red` Failure, and `green` Ready |
| `panel.<module ID>`, `cards.<module ID>` | `#RRGGBB` for one module's panel, or the cards on it, such as `panel.org.stow.github = #10243A` |
| `font-family`, `ui-font-family` | installed note or interface font name, or `system`; maximum 200 characters |
| `font-size` | note size, 10–32 points |
| `ui-font-size` | interface size, 10–22 points |
| `line-height` | 1–2 times the note font's line height |
| `background-opacity` | 0.2–1, where 1 is solid |

Module colors show while **Panels behind modules** is on, under Settings → **Modules**, where you can also pick them. Cards without a color of their own follow their panel's. Choosing a preset clears them. A config with module colors needs Stow 0.9.0 or later.

The purple outline on merged pull requests follows the color scheme and isn't a theme setting. All numbers must be finite. Files are limited to 1 MB. A font missing on the current Mac falls back to the system font while retaining its saved name. Themes do not install fonts or load code, plugins, or remote resources. Exported configs contain appearance settings only, with no notes, pull requests, account information, or app paths.

Invalid or unsupported input keeps the current appearance unchanged. **Reset** restores all defaults. JSON themes such as [graphite.json](themes/graphite.json) can be imported too. Exports use plaintext configs.
