# Skins

A step-by-step guide (pick a look, make your own skin, wallpapers, keys): [`docs/CUSTOMIZE.md`](../docs/CUSTOMIZE.md).

Every skin of the dashboard is a file — `<key>.yml`, or a folder `<key>/` holding `skin.yml` and, optionally,
`backgrounds/` (its wallpapers) — in one of two places:

| layer | where | what |
|---|---|---|
| busyyaks | `skins/` of this checkout | `light`, `dark` (the bases), `matrix`, `aurora`; updated with the code |
| deployment | `./custom/skins/` (git-ignored; compose mounts `./custom` read-only into web, `SKINS_LOCAL_DIR`) | your own; a skin there with a busyyaks key stands in for it; may be absent |

Which skin every page shows — and the font, text size, density and wallpaper over it — is the deployment's
**Appearance** (Settings → Appearance, the cog's Skin switch, `bin/appearance-settings`): one database revision every
browser and device shares; the density (Comfortable / Compact) is set there only, never by a skin file. A new or edited
file in either place applies at the next page, no restart. A file that does not load keeps the last good skins and is
shown on the Appearance page with its reason; at boot it stops the services.

```yaml
label: Ocean          # shown in the cog and on Appearance, 1-40 characters
base: dark            # light | dark: the skin starts from that base skin's colours, style and rules
style:                # optional, any of: (a base sets all four)
  font: inter         #   system · inter · mono · serif
  radius: round       #   none · sharp · soft · round
  text: medium        #   small (13px) · medium (14px) · large (15px)
  glass: true         #   frosted surfaces (blur) or flat
tokens:               # required: any of the colour tokens (Busyyaks::Skins::TOKENS) over the base's — `tokens: {}` for none
  "--bg": "#0b2a3a"
  "--accent": "#36d1c4"
```

- `light.yml` and `dark.yml` are the two bases: each sets every token and every style key. Dark is the first
  Appearance of a new deployment.
- Values: `#rgb`, `#rrggbb`, `#rrggbbaa`, `rgb(r, g, b)` or `rgba(r, g, b, a)`. `--ok`, `--warn`, `--bad`,
  `--accent` take hex only (their `-rgb` triple for tints is derived).
- The key (file or folder name): `a-z`, `0-9`, `-`, starting with a letter; never `auto`.
- `backgrounds/`: png, jpg or webp files (names `a-z 0-9 . _ -`, ≤ 8 MiB, ≤ 32 per skin, no links), sorted by name; the
  first is the skin's wallpaper until Appearance names another or none. Served at `/skins/<key>/backgrounds/<file>`.
  The frosted surfaces (`--mat-bar`, `--mat-card` with alpha) let it through.
- A skin folder holds only `skin.yml`, `backgrounds/` and an optional `README.md`; anything else is refused.
