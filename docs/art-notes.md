# Art notes — original medieval-tabletop set

Non-commercial private-LAN fan game repository.

## Originality statement

All artwork in `game/assets/art/` is **original**, drawn procedurally from scratch by
`tools/art/generate_cards.py` (Pillow + numpy). Nothing was downloaded, copied, traced,
or closely imitated.

- **No official Sheriff of Nottingham artwork, logo, card frame, card layout, icon, or
  other asset was used, referenced, or bundled.**
- Inspiration is limited to the general public-domain genre: illuminated manuscripts,
  woodcut prints, aged parchment, tooled leather, heraldic gold filigree, and a muted
  gold / olive / burgundy palette.
- The card frame (rounded leather border with faction band, gold fillet, arched
  illustration window, ribbon banner, coin/seal stat medallions, write-your-own ribbon)
  is an original layout built for this game. The crest (stone gatehouse + gold key +
  coin pouch) is an original motif shared by the card back and the app icon.
- Fonts are Windows system fonts loaded at generation time; **no font files were copied
  into the project**.
- The goods names, values, penalties, stamp artwork, flavor lines, and ornaments were
  written/drawn for this project.

## Style: "Illuminated Merchant's Ledger"

A consistent hand-painted storybook / manuscript look:

| Element | Design |
|---|---|
| Frame | Dark tooled leather, faction-colored plait band, double gold fillet, gold corner studs |
| Body | Warm aged parchment with mottle, stains and inner shadow |
| Banner | Faction-colored ribbon with gold trim; large Chinese brush-script name (KaiTi) + small tracked Latin name (Palatino) |
| Illustration | Romanesque gold arch window, painterly objects with ink outlines, gradient shading, highlights and texture |
| **Legal goods** | Olive-green frame/banner/ribbon, **daylight** meadow-and-hills scene, green leaf ribbon icon, tag `合法货物 · LEGAL GOODS` |
| **Contraband** | Burgundy frame/banner/ribbon, **night** cellar/table scene with warm lantern rays, gold padlock icon, tag `违禁货物 · CONTRABAND` |
| Value | Gold coin medallion, embossed dark numeral, label `价值 VALUE` |
| Penalty | Crimson wax-seal medallion, ivory numeral, label `罚金 PENALTY` |
| Footer | Small flavour line in KaiTi flanked by gold diamonds and corner sprays |
| Card back | Tooled wine leather, diamond lattice, gold fleurons, beaded medallion with the guild crest |
| Table | Dark walnut planks + aged parchment map sheet with a faint compass rose, coin and wax-seal props, warm candle glow, strong vignette, **no text** |
| App icon | Rounded burgundy tile, gold frame, sunburst glow, the guild crest (gatehouse + key + coin pouch) |

Legal vs contraband is therefore readable three ways at a glance: frame/banner color,
day vs night illustration, and the icon/tag on the bottom ribbon. At ~120×168 px the
Chinese name, illustration silhouette, coin/seal numerals and green/burgundy coding all
remain legible.

## Card data (baked into the PNGs)

| Key | 中文 | English | Value | Penalty | Type |
|---|---|---|---|---|---|
| `apple` | 苹果 | APPLE | 2 | 2 | legal |
| `cheese` | 奶酪 | CHEESE | 3 | 2 | legal |
| `bread` | 面包 | BREAD | 3 | 2 | legal |
| `chicken` | 鸡肉 | CHICKEN | 4 | 2 | legal |
| `pepper` | 胡椒 | PEPPER | 6 | 4 | contraband |
| `mead` | 蜜酒 | MEAD | 7 | 4 | contraband |
| `silk` | 丝绸 | SILK | 8 | 4 | contraband |
| `crossbow` | 强弩 | CROSSBOW | 9 | 4 | contraband |

Illustrations (all original): two apples with blossom on a wooden board; waxed cheese
wheel with stamped rind + cut wedge with holes and herbs; scored boule, roll and wheat
sheaves on a linen cloth; a russet hen with red comb, dark tail plumes, straw and a
farm fence; burlap pepper sack spilling peppercorns, vine with fresh berries, brass
weight; wooden tankard of foaming mead with honey dipper, honeycomb, bees and tray;
teal silk bolt with crimson-lined spiral end, gold woven bands, bow/tassels, cascading
drape, plum folded fabric and a gold spool/needle; wooden crossbow with steel prod,
drawn string, loaded and spare bolts, crimson runner and coins.

## Deliverables

| File | Size | Notes |
|---|---|---|
| `game/assets/art/cards/apple.png` | 400×560 RGBA | legal 2/2 |
| `game/assets/art/cards/cheese.png` | 400×560 RGBA | legal 3/2 |
| `game/assets/art/cards/bread.png` | 400×560 RGBA | legal 3/2 |
| `game/assets/art/cards/chicken.png` | 400×560 RGBA | legal 4/2 |
| `game/assets/art/cards/pepper.png` | 400×560 RGBA | contraband 6/4 |
| `game/assets/art/cards/mead.png` | 400×560 RGBA | contraband 7/4 |
| `game/assets/art/cards/silk.png` | 400×560 RGBA | contraband 8/4 |
| `game/assets/art/cards/crossbow.png` | 400×560 RGBA | contraband 9/4 |
| `game/assets/art/cards/card_back.png` | 400×560 RGBA | matching back |
| `game/assets/art/table_bg.png` | 2560×1440 RGB | tabletop background, no text (rendered at 3.2× design grid) |
| `game/assets/art/app_icon.png` | 512×512 RGBA | original gate/key/coin-pouch icon |
| `tools/art/generate_cards.py` | — | reproducible generator (single file) |
| `docs/art-notes.md` | — | this file |

Optional inspection sheets (not used by the game, regenerated by `--preview`):
`tools/art/_preview/cards_contact.png` (all faces at 400×560) and
`tools/art/_preview/readability_120x168.png` (all eight at in-game thumbnail size).

## Reproducing

Requirements: Windows with the standard system fonts, Python 3.12+ with Pillow and numpy.

```powershell
python tools/art/generate_cards.py                 # everything (~45 s)
python tools/art/generate_cards.py --only cards   # only the 8 card faces
python tools/art/generate_cards.py --only back,table,icon
python tools/art/generate_cards.py --only apple,pepper   # single cards
python tools/art/generate_cards.py --preview      # also write 120x168 / contact sheets
python tools/art/generate_cards.py --list
```

The script is deterministic (fixed seeds): re-running produces the same images. It
writes only to `game/assets/art/` (and to `tools/art/_preview/` when `--preview` is
passed). All image content is vector-style procedural drawing at 2× supersampling:
cards are designed on an 800×1120 grid and rendered at 1600×2240 before LANCZOS
downscale to 400×560; the table is designed on 800×450 and rendered at 2560×1440; the
icon is designed on 512×512 and rendered at 1024×1024 before downscale.

### Fonts (loaded from `C:\Windows\Fonts`, not bundled)

| Role | Font file | Fallback chain |
|---|---|---|
| Chinese names, labels, flavour (brush script) | `simkai.ttf` (KaiTi) | STKaiti, FangSong, SimSun, YaHei Bold |
| Chinese bold fallback | `msyhbd.ttc` (Microsoft YaHei Bold) | SimHei, DengXian Bold |
| Latin names, small caps, labels | `palab.ttf` (Palatino Linotype Bold) | Georgia Bold, Cambria Bold |
| Numerals | `cambriab.ttf` (Cambria Bold, lining figures) | Georgia Bold, Times Bold |

If a font is missing, the script falls back through the listed candidates; see
`_FONT_CANDIDATES` at the top of `generate_cards.py` to add a system font.

## Integration notes

- **Card format**: 400×560 PNG with alpha; the outer corners are rounded (transparent),
  so cards composite cleanly over `table_bg.png` or any panel. Use normal alpha
  blending; at 120×168 the 2× supersampled art still reads crisply.
- **Text is baked in** — no runtime fonts or labels are needed for card faces, values,
  penalties or the back. Card faces are finalized art, not layered templates.
- **Table background**: 2560×1440, opaque RGB, matches the 16:9 `project.godot`
  viewport (1600×900, stretch `canvas_items`) and native fullscreen. It is intentionally dark and low-contrast in the
  center, with the main light source at top-center, so UI panels/cards read on top.
- **App icon**: 512×512 RGBA with rounded transparent corners; downscales cleanly to
  256/128/64/32 px. If Godot's project icon needs a square opaque image, composite it
  over the dark table color; it is not referenced in `project.godot` yet (art was kept
  to `game/assets/art/` only).
- **Suggested Godot import** (when wiring up): defaults are fine; for card thumbnails
  use linear filtering + mipmaps (`texture_filter` / `mipmaps` on import) to keep the
  small sizes crisp. No `.import` files were created here.
- **Naming**: card files are lowercase single words matching the goods keys above;
  card back is `cards/card_back.png`.
- At 120×168 px the tag line (`合法货物 · LEGAL GOODS` / `违禁货物 · CONTRABAND`) and
  small English name become decorative, so the green/burgundy frame + banner + day/night
  illustration carry the legal/contraband distinction.

## Verification performed

- All 11 PNGs open and decode correctly (Pillow `verify()` + reopen); dimensions checked:
  cards 400×560, table 2560×1440, icon 512×512.
- Values/penalties on every face checked against the card data table above (coin and
  wax-seal numerals + labels).
- Visual inspection at 400×560, at 120×168 (in-game thumbnail size), of the card back,
  table background, and icon.
- `--only all` full rebuild from a clean output directory completes without errors.
