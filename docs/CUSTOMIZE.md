# Customize: skins, wallpapers, layout, your CSS, keys

How to change the dashboard's look, layout and keys — from a click to your own skin, wallpapers and CSS. The file format
in full: [`skins/README.md`](../skins/README.md).

| you want | where | applies to |
|---|---|---|
| another skin, font, text size, density, wallpaper | **Settings → Appearance** (the header's cog → Appearance), the cog's Skin switch, `⌘K` → "Skin: …", `Alt+Shift+T` / `Alt+Shift+W` | every browser and device (saved in the database) |
| a skin of your own | a file in `./custom/skins/` of the checkout | the deployment, no restart |
| another order, width or fewer sections on Today | the header's **Customize** switch (`Alt+Shift+C`) | every browser and device (saved in the database) |
| your own CSS | `./custom/styles/*.css` of the checkout | the deployment, every page, no restart |
| other keys | **Settings → Shortcuts → App keys** | this browser |

## 1. Pick a look

A new deployment shows **Aurora** (dark, frosted glass, a wallpaper). Settings → Appearance shows every skin as a
preview card: click one and every page changes at once. Under it:

- **Font** and **Text size**: the skin's own, or one of System · Inter · Mono · Serif and Small · Medium · Large.
- **Density**: Comfortable (each skin as it is) or Compact — over any skin: flat hairline panels, lower table rows, a
  shorter header (two rows instead of four on a phone), so more rows fit a screen. A skin file does not set it.
- **Wallpaper**: a folder skin's images (Aurora ships two); **Next** steps through them, **None** turns it off.
- **Saved, but gone** (only when there is one): a skin, wallpaper, font or text size the saved appearance names and no
  skin has any more (its file was removed). Each is said on every page in a red banner and kept as it is — every other
  choice still saves — until you choose again or click **Forget** (a save without it).
- **History**: every save is a revision (who, when); the newest is the one shown.

The result of a click is said in its own section; someone saved in between → nothing is saved, the newest is shown.

The choice is the deployment's: a second browser, a phone and the sign-in page show the same. `Auto` follows the
system's light or dark.

## 2. Make your own skin

Skins live in two places: `skins/` of the checkout (busyyaks's own: `light`, `dark`, `matrix`, `aurora`) and
`./custom/skins/` (yours — compose mounts `./custom` read-only into web as `/custom`). Never edit `skins/`: an update replaces it. Work in
`./custom/skins/`:

```bash
mkdir -p custom/skins                       # ./custom is yours: git-ignored, made by bin/setup check
cp -r skins/aurora custom/skins/ocean        # a folder skin: skin.yml + backgrounds/
$EDITOR custom/skins/ocean/skin.yml
```

```yaml
label: Ocean                               # its name on Appearance and in the cog
base: dark                                 # light | dark: everything you do not set comes from that base
style: { font: serif, radius: round, text: large, glass: true }
tokens:
  "--bg": "#06202b"
  "--panel": "#0b2a3a"
  "--accent": "#36d1c4"
```

Save, then open Settings → Appearance (or go back to it): **Ocean** is in the grid — the page reads the skins when it
opens, and the files are looked at once a second at most — no restart, no build. Pick it. Other pages already open
learn of a new skin when they reload or when Appearance is opened in them.

- **Wallpapers**: put png / jpg / webp files in `custom/skins/ocean/backgrounds/` (names `a-z 0-9 . _ -`, ≤ 8 MiB,
  ≤ 32, regular files — never a link). The first by name is shown until Appearance names another. Remove
  `backgrounds/` for none. Wallpapers for a busyyaks skin: copy it into `custom/skins/<key>/skin.yml` (below) and put
  them in `custom/skins/<key>/backgrounds/`.
- **A one-file skin** (colours only, no wallpapers): `custom/skins/ocean.yml` with the same content.
- **Change a built-in skin**: a skin in `custom/skins/` with the same key (`dark.yml`, `aurora/`) stands in for
  busyyaks's own. A base you replace must still set every token and every style key — copy `skins/dark.yml` first.
- **A mistake**: a file that does not load is named on Settings → Appearance with the reason and its layer
  (`custom/skins/…` yours, `skins/…` busyyaks's), while the last good skins keep working. A saved skin whose file you
  delete shows the dark base and a red banner on every page until you pick another; a deleted wallpaper is said the
  same way (§ 1, Saved, but gone).

### What to set

`tokens` are colours over the base (`#rgb`, `#rrggbb`, `#rrggbbaa`, `rgb(…)`, `rgba(…)`; the four status colours hex
only). The ones that change the most:

| token | paints |
|---|---|
| `--bg` | the page behind everything |
| `--panel`, `--panel-2`, `--surface-3` | cards, inner panels, raised rows |
| `--ink`, `--ink-dim`, `--ink-faint` | text: main, secondary, hints (keep ≥ 4.5:1 on `--panel`) |
| `--line`, `--line-strong` | borders and dividers |
| `--accent`, `--button-fill` | links, focus, the selected item · the primary button behind white text |
| `--ok`, `--warn`, `--bad`, `--working` | green / amber / red states, a running agent |
| `--mat-bar`, `--mat-card`, `--mat-fill`, `--mat-fill-2`, `--mat-thumb` | frosted header and cards (give them alpha to let a wallpaper through), segmented controls |
| `--vivid-*` | chart and tile colours (blue, green, orange, red, yellow, purple, teal, pink) |

Every token: `Busyyaks::Skins::TOKENS` in [`lib/busyyaks/skins.rb`](../lib/busyyaks/skins.rb); every value of a base:
[`skins/dark.yml`](../skins/dark.yml), [`skins/light.yml`](../skins/light.yml).

`style` (optional; a base sets all four):

| key | values |
|---|---|
| `font` | `system` · `inter` · `mono` · `serif` |
| `radius` | `none` · `sharp` · `soft` · `round` |
| `text` | `small` (13 px) · `medium` (14 px) · `large` (15 px) |
| `glass` | `true` (frosted, blurred surfaces) · `false` (flat) |

## 3. Rearrange the navbar and a page (Customize mode)

Switch **Customize** on in the header (or `Alt+Shift+C`, or `⌘K` → "Customize this page") — on every page. The navbar
(Today, Projects, Reports, GitHub, Session boards and your own links) turns into chips:

| you do | it does |
|---|---|
| drag a chip by its name (a mouse at once; a finger: press and hold, then drag) | moves the link |
| `‹` / `›` on a chip (Tab to them, Enter) | the same from the keyboard |
| `−` on a built-in link | hides it — it waits at the end of the navbar as `+ <name>`; a click adds it back where it was |
| **+ Link** | adds your own link: a name (1–40 characters) and a page of this dashboard — a path such as `/projects/my-repo?tab=board` (the page you are on, to start with). Never another site: a URL, `//host` or `\` is refused. At most 12 |
| `✎` / `×` on your own link | edits / removes it |

The bar's **Skin** button opens a carousel of every skin of the moment (Light, Dark, Auto, then the other skin files,
yours under `custom/skins/` too), each drawn small from its colours, corners and wallpaper:

| you do | it does |
|---|---|
| click a skin (on a phone: swipe the row, tap one) | shows it at once — nothing is saved yet |
| `‹` / `›` (not on a phone: swipe) | pages through the row |
| `←` / `→`, `Home` / `End` on the row (Tab lands on the skin shown) | pick the skin beside, the first, the last |
| **Done**, the switch, leaving the page | saves the skin as an Appearance revision (§ 1: every browser and device), beside the layout revision |
| **Cancel**, `Esc` | puts the skin shown before back |

**Reset** leaves the skin as it is. The font, text size, density and wallpapers stay on Settings → Appearance.

On Today every section also becomes a tile:

| you do | it does |
|---|---|
| drag a tile by its name (a mouse at once; a finger: press and hold, then drag — a swipe scrolls the page) | moves it; the others glide out of the way, the page scrolls when you drag toward an edge |
| `↑` / `↓` on a tile (Tab to them, Enter) | the same from the keyboard |
| `−` at its corner | hides it — it waits under **Hidden** in the bar; a click there adds it back where it was |
| the half / full frames | half or full width of the row; two halves side by side share it by Today's proportions (commits 1.25 : merged PRs 1, report 1.5 : per-day table 1). Not shown on a narrow screen: it has one column |
| **Reset** | the default layout: the navbar and this page's sections |
| **Done**, the switch, leaving the page | saves everything you changed as ONE revision |
| **Cancel**, `Esc` | drops the changes |

Today's widgets: `stats` (the figures), `commits`, `merged` (merged PRs), `report`, `daily` (the per-day table),
`year`, `week` (7 days per repo), `projects`. The scan / launcher error lines are not widgets: they stay on top.

The layout is the deployment's, like the Appearance: a database revision (`layout_settings`), in every page's head, so
another browser or a phone shows the same after its next load. Someone saved in between → yours is not saved, the
newest is shown and the page says so. Any other failed save keeps the mode and your changes — also when you leave the
page: coming back to Today, or switching Customize on again, opens the mode on them. Motion is off under the system's "reduce motion".

From a shell (checked like a save: every widget and built-in link named once, `size: full | half`, `hidden: true |
false`; an import equal to the current revision writes nothing and says so; a file that is not YAML is refused with one
line). The navbar is the page `nav`: `{id, hidden}` per built-in link (`today`, `projects`, `reports`, `github`,
`session-boards`) and `{id: link-<1–16 of a-z 0-9>, label, path, hidden}` per own link:

```bash
docker compose exec -T web bin/layout-settings show > layout.yml
$EDITOR layout.yml
docker compose exec -T web bin/layout-settings import < layout.yml
```

A version that adds a widget shows it **after** the ones your saved layout names, at its default width, until you place
it (the next save writes it down). A layout that names a widget, page or size the running version does not know is
refused by name — on save and on read; nothing is ever dropped silently. A version that removes a widget rewrites
the saved layouts in its own database migration.

## 4. Your own CSS

Every `*.css` file in `./custom/styles/` is written, by name, into a `<style>` at the end of every page's head — after
busyyaks's own stylesheets and the skins, so your rule wins over one of the same specificity:

```bash
mkdir -p custom/styles
cat > custom/styles/10-wide.css <<'CSS'
.wrap { max-width: 1500px; }
:root[data-skin="dark"] .card { box-shadow: 0 0 0 1px var(--line-strong); }
CSS
```

Reload a page: it applies — no restart, no build (files are looked at once a second at most). Use the skin tokens
(`var(--accent)`, …) so every skin keeps working.

- Names `a-z 0-9 . _ -` ending `.css`, ≤ 256 KiB each and ≤ 512 KiB together (every page carries it inline), ≤ 32 files, UTF-8. A `README.md` is left alone.
- Refused, with the file named on Settings → Appearance (the last good CSS stays; at boot a refused file stops web):
  a link, a folder, another extension, a file over the size, text holding `</style`.
- The sign-in page carries it too. Class names are busyyaks's internals: an update may rename one.
- Never test `:hover` or `:active` on every element (`*:hover`, `:not(.x):hover`, a bare `:hover`) where a finger can
  touch the screen: a touch browser then takes every element for a tap target, and a tap beside a button lands on the
  box next to it. Name the element (`.card:hover`), or keep the rule under `@media not all and (any-pointer: coarse)`.

## 5. From a shell

The Appearance as YAML, read and written inside the web container (checked like a save on the page: what it changes
against the skins of the moment; an import equal to the current revision writes nothing):

```bash
docker compose exec -T web bin/appearance-settings show
printf 'skin: ocean\nfont: null\ntext: large\ndensity: compact\nbackgrounds: { ocean: none }\n' \
  | docker compose exec -T web bin/appearance-settings import
```

## 6. Keys

Press `Ctrl+/` (`⌘/` on a Mac) anywhere for every key; `⌘K` / `Ctrl+K` is search and the command palette (type `>`
for commands only: every action with its key, a switch to each skin, every settings page).

| action | default |
|---|---|
| Search · commands | `⌘K` / `Ctrl+K` |
| Keyboard shortcuts | `⌘/` / `Ctrl+/` |
| Go to Today · Projects · Reports · GitHub | `Alt+Shift+1` … `4` |
| Go to Appearance | `Alt+Shift+0` |
| Next skin · next wallpaper | `Alt+Shift+T` · `Alt+Shift+W` |
| Customize this page | `Alt+Shift+C` |

Settings → Shortcuts → **App keys**: **Record** and press the new combination, **None** to unbind, **Default** to go
back. A combination the browser or the OS keeps (`Ctrl+W`, `Ctrl+T`, …) or another action's is refused with the
reason. Keys are this browser's (a keyboard belongs to a device), kept in its local storage; stored keys that are not
readable bind nothing and are said so on Shortcuts until you Record, turn off or reset one (that replaces them). The
board's own keys (`?` on a board) and the dictation key are listed in the cheatsheet too; `Tab` stays in it, `Esc`
closes it only.

## Not yet

- Your own entries in the command palette (links or commands from a YAML file).
- Installing a skin from a git URL (`yaks skin install`).
- Hooks: your scripts run when something happens (a skin set, a card moved).
