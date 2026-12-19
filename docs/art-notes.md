# Art notes — original medieval-tabletop set

Non-commercial private-LAN fan game repository.

## Originality statement

All artwork in `game/assets/art/` is **original**, drawn procedurally from scratch by
`tools/art/generate_cards.py` (Pillow + numpy). Nothing was downloaded, copied, traced,
or closely imitated. This includes the original 8 goods cards, card back, table
background, app icon **and the 7 Royal Goods cards** added later.

- **No official Sheriff of Nottingham artwork, logo, card frame, card layout, icon, or
  other asset was used, referenced, or bundled** — for the normal cards *or* for the
  Royal Goods. "Royal Goods" here is only a rules concept from the fan project; every
  crown, sheriff star, seal, crest, illustration and layout element is an original
  drawing made for this project.
- Inspiration is limited to the general public-domain genre: illuminated manuscripts,
  woodcut prints, aged parchment, tooled leather, heraldic gold filigree, and a muted
  gold / olive / burgundy palette.
- The card frame (rounded leather border with faction band, gold fillet, arched
  illustration window, ribbon banner, coin/seal stat medallions, write-your-own ribbon)
  is an original layout built for this game. The guild crest (stone gatehouse + gold
  key + coin pouch) on the card back / app icon, and the crown + sheriff-star royal
  emblems on the Royal Goods cards, are original motifs.
- Fonts are Windows system fonts loaded at generation time; **no font files were copied
  into the project**.
- The goods names, values, penalties, conversion text, stamp artwork, flavor lines, and
  ornaments were written/drawn for this project.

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
| **Royal Goods** (contraband) | Deep wine/purple band and banner with gold beading; gold **crown** + gold **sheriff-star** emblems in the banner; crown keystone on the arch; royal-treasury backdrop (plum/wine gradient, gold lattice, faint crown watermark, golden rays); **crimson velvet cushion** with gold piping and tassels; small gold sheriff-star seal on the cushion; a gold crown on the hero item; a round **count seal** (`×N` + legal-good name); a gold-framed **royal nameplate** reading `计为 N 个XX` / `COUNTS AS N ...`; bottom ribbon `皇家货物` + crimson `违禁品` pill + `ROYAL GOODS`, with a crown icon |
| Value | Gold coin medallion, embossed dark numeral, label `价值 VALUE` |
| Penalty | Crimson wax-seal medallion, ivory numeral, label `罚金 PENALTY` |
| Footer | Small flavour line in KaiTi flanked by gold diamonds and corner sprays |
| Card back | Tooled wine leather, diamond lattice, gold fleurons, beaded medallion with the guild crest |
| Table | Dark walnut planks + aged parchment map sheet with a faint compass rose, coin and wax-seal props, warm candle glow, strong vignette, **no text** |
| App icon | Rounded burgundy tile, gold frame, sunburst glow, the guild crest (gatehouse + key + coin pouch) |

Legal vs contraband is readable three ways at a glance: frame/banner color, day vs
night illustration, and the icon/tag on the bottom ribbon. Royal Goods read as a
distinct **royal contraband tier**: wine/purple + gold rather than plain crimson, crown
and sheriff-star emblems, velvet cushion, `违禁品` pill, and the count seals/nameplate.
At ~120×168 px the Chinese name, illustration, coin/seal numerals and
green/burgundy/royal-wine coding remain legible; the `×N` count seal is also visible at
thumbnail size.

## Card data (baked into the PNGs)

### Normal goods (8)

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

### Royal Goods (7) — all **contraband** (皇家货物 · 违禁品)

| Key | 中文 | English | Value | Penalty | Counts as (折算) | Card text |
|---|---|---|---|---|---|---|
| `green_apple` | 青苹果 | GREEN APPLE | 4 | 3 | 2 apples | `计为 2 个苹果` / `COUNTS AS 2 APPLES` |
| `golden_apple` | 金苹果 | GOLDEN APPLE | 6 | 4 | 3 apples | `计为 3 个苹果` / `COUNTS AS 3 APPLES` |
| `gouda_cheese` | 古达奶酪 | GOUDA CHEESE | 6 | 4 | 2 cheeses | `计为 2 个奶酪` / `COUNTS AS 2 CHEESES` |
| `bleu_cheese` | 蓝纹奶酪 | BLEU CHEESE | 9 | 5 | 3 cheeses | `计为 3 个奶酪` / `COUNTS AS 3 CHEESES` |
| `rye_bread` | 黑麦面包 | RYE BREAD | 6 | 4 | 2 breads | `计为 2 个面包` / `COUNTS AS 2 BREADS` |
| `pumpernickel_bread` | 裸麦面包 | PUMPERNICKEL BREAD | 9 | 5 | 3 breads | `计为 3 个面包` / `COUNTS AS 3 BREADS` |
| `royal_rooster` | 皇家公鸡 | ROYAL ROOSTER | 8 | 4 | 2 chickens | `计为 2 个鸡肉` / `COUNTS AS 2 CHICKENS` |

Each Royal card carries the conversion **twice**: a round gold count seal at the
top-left of the illustration (`×2 苹果`, `×3 奶酪`, …) and the gold-framed royal
nameplate on the cushion front (`计为 N 个XX` + `COUNTS AS N ...`). The illustration
also shows **N items** (2 green apples, 3 golden apples, 1 Gouda wheel + 1 cut wedge,
3 Bleu wedges, 2 rye loaves, 3 pumpernickel loaves, 1 crowned rooster + 1 hen), so the
count is readable even as a glance.

### Illustrations (all original)

Normal goods: two apples with blossom on a wooden board; waxed cheese wheel with
stamped rind + cut wedge with holes and herbs; scored boule, roll and wheat sheaves on
a linen cloth; a russet hen with red comb, dark tail plumes, straw and a farm fence;
burlap pepper sack spilling peppercorns, vine with fresh berries, brass weight; wooden
tankard of foaming mead with honey dipper, honeycomb, bees and tray; teal silk bolt
with crimson-lined spiral end, gold woven bands, bow/tassels, cascading drape, plum
folded fabric and a gold spool/needle; wooden crossbow with steel prod, drawn string,
loaded and spare bolts, crimson runner and coins.

Royal Goods: two crisp green apples (one crowned, with a blossom twig) on a crimson
cushion; three metallic golden apples with a crown and sparkles; a deep red-wax Gouda
wheel with a gold crown seal + cut wedge with holes, red grapes and leaves; three
ivory blue-veined Bleu wedges with grey rinds and crumbles; two dark rye loaves with
caraway seeds, rye ears and a crown; three near-black pumpernickel loaves, one cut open
to show seeded dark crumb, with rye ears; a grand crowned rooster (crimson-gold body,
gold hackles, teal/emerald/gold tail plumes, gold spurs) with a small hen. Every Royal
illustration sits on a crimson velvet cushion with gold piping and tassels against the
royal-treasury backdrop and includes a resting gold sheriff-star badge.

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
| `game/assets/art/cards/green_apple.png` | 400×560 RGBA | Royal contraband 4/3, counts as 2 apples |
| `game/assets/art/cards/golden_apple.png` | 400×560 RGBA | Royal contraband 6/4, counts as 3 apples |
| `game/assets/art/cards/gouda_cheese.png` | 400×560 RGBA | Royal contraband 6/4, counts as 2 cheeses |
| `game/assets/art/cards/bleu_cheese.png` | 400×560 RGBA | Royal contraband 9/5, counts as 3 cheeses |
| `game/assets/art/cards/rye_bread.png` | 400×560 RGBA | Royal contraband 6/4, counts as 2 breads |
| `game/assets/art/cards/pumpernickel_bread.png` | 400×560 RGBA | Royal contraband 9/5, counts as 3 breads |
| `game/assets/art/cards/royal_rooster.png` | 400×560 RGBA | Royal contraband 8/4, counts as 2 chickens |
| `game/assets/art/cards/card_back.png` | 400×560 RGBA | matching back |
| `game/assets/art/table_bg.png` | 2560×1440 RGB | tabletop background, no text (rendered at 3.2× design grid) |
| `game/assets/art/app_icon.png` | 512×512 RGBA | original gate/key/coin-pouch icon |
| `tools/art/generate_cards.py` | — | reproducible generator (single file, normal + Royal Goods) |
| `docs/art-notes.md` | — | this file |

Optional inspection sheets (not used by the game, regenerated by `--preview`):

- `tools/art/_preview/cards_contact.png` — all 15 faces at 400×560
- `tools/art/_preview/readability_120x168.png` — all 15 at in-game thumbnail size
- `tools/art/_preview/royal_contact.png` — the 7 Royal Goods at 400×560
- `tools/art/_preview/royal_readability_120x168.png` — the 7 Royal Goods at 120×168

The 8 normal cards, `card_back.png`, `table_bg.png` and `app_icon.png` were **not
modified** when the Royal Goods cards were added (byte-identical; checked by SHA-256).

## Reproducing

Requirements: Windows with the standard system fonts, Python 3.12+ with Pillow and numpy.

```powershell
python tools/art/generate_cards.py                   # everything (15 cards + back + table + icon)
python tools/art/generate_cards.py --only royal      # just the 7 Royal Goods cards
python tools/art/generate_cards.py --only cards      # all 15 card faces
python tools/art/generate_cards.py --only back,table,icon
python tools/art/generate_cards.py --only apple,pepper            # individual normal cards
python tools/art/generate_cards.py --only green_apple,gouda_cheese  # individual royal cards
python tools/art/generate_cards.py --preview         # also write contact + readability sheets
python tools/art/generate_cards.py --list
```

The script is deterministic (fixed seeds): re-running produces the same images byte for
byte. It writes only to `game/assets/art/` (and to `tools/art/_preview/` when
`--preview` is passed). All image content is vector-style procedural drawing at 2×
supersampling: cards are designed on an 800×1120 grid and rendered at 1600×2240 before
LANCZOS downscale to 400×560; the table is designed on 800×450 and rendered at
2560×1440; the icon is designed on 512×512 and rendered at 1024×1024 before downscale.
A full rebuild of 15 cards + back + table + icon takes roughly 1.5–2 minutes.

Royal-specific generator internals (all original code added for this extension):

- `GOODS` now holds the 8 normal goods plus the 7 Royal Goods (`kind="royal"`,
  `royal=True`, `counts`, `equiv_zh`, `counts_en`); `ROYAL_KEYS` lists the 7 royal keys.
  All old keys and old CLI usages keep working.
- `render_card()` dispatches royal keys to `render_royal_card()`; normal cards still use
  the original code path unchanged.
- Royal-only helpers: `draw_crown`, `draw_sheriff_star`, `draw_royal_banner`,
  `draw_arch_royal_keystone`, `draw_royal_frame_trim`, `backdrop_royal`,
  `draw_royal_cushion`, `draw_royal_count_badge`, `draw_royal_nameplate`,
  `draw_royal_ribbon`, `draw_fancy_apple`, `draw_gouda_wheel`, `draw_gouda_wedge`,
  `draw_bleu_wedge`, `draw_rye_stalk`, `draw_dark_loaf`, `draw_pumpernickel_slice`,
  `draw_royal_bird`, and the seven `illustrate_royal_*` functions.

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
  penalties, counts or the back. Card faces are finalized art, not layered templates.
- **Royal Goods filenames / ids**: `green_apple`, `golden_apple`, `gouda_cheese`,
  `bleu_cheese`, `rye_bread`, `pumpernickel_bread`, `royal_rooster` (all in
  `game/assets/art/cards/`). They are all **contraband** and each counts as the legal
  good listed in the data table above (e.g. `green_apple` counts as 2 apples,
  `bleu_cheese` counts as 3 cheeses, `royal_rooster` counts as 2 chickens).
- **Pre-existing art**: the 8 normal cards, card back, `table_bg.png` (2560×1440) and
  `app_icon.png` were left untouched by this extension; old generation paths are
  unchanged and reproduce those files byte for byte.
- **Table background**: 2560×1440, opaque RGB, matches the 16:9 `project.godot`
  viewport (1600×900, stretch `canvas_items`) and native fullscreen. It is intentionally
  dark and low-contrast in the center, with the main light source at top-center, so UI
  panels/cards read on top.
- **App icon**: 512×512 RGBA with rounded transparent corners; downscales cleanly to
  256/128/64/32 px. If Godot's project icon needs a square opaque image, composite it
  over the dark table color; it is not referenced in `project.godot` yet (art was kept
  to `game/assets/art/` only).
- **Suggested Godot import** (when wiring up): defaults are fine; for card thumbnails
  use linear filtering + mipmaps (`texture_filter` / `mipmaps` on import) to keep the
  small sizes crisp. No `.import` files were created here.
- **Naming**: normal cards are lowercase single words; Royal cards use the ids above;
  card back is `cards/card_back.png`.
- At 120×168 px the tag/ribbon text, flavour line and nameplate English line become
  decorative; the green/burgundy/royal-wine coding, banner emblems, illustration,
  `×N` count seal and coin/seal numerals carry the meaning.
- The Royal cards assume the game treats them as contraband for inspection/penalty
  purposes and uses the "counts as N legal goods" value for declarations/scoring; the
  art only encodes the printed numbers (value, penalty, counts as) and does not change
  any game logic.

## Verification performed

- All 18 PNGs (15 cards + card back + table + icon) open and decode correctly (Pillow
  `verify()` + reopen); dimensions checked: cards 400×560, table 2560×1440, icon
  512×512; card/icon outer corners have alpha 0.
- Values/penalties/counts on every Royal face checked against the task specification:
  green apple 4/3 → 2 apples; golden apple 6/4 → 3 apples; Gouda 6/4 → 2 cheeses;
  Bleu 9/5 → 3 cheeses; rye 6/4 → 2 breads; pumpernickel 9/5 → 3 breads; royal rooster
  8/4 → 2 chickens. Normal card values re-checked too.
- Visual inspection at 400×560 (contact sheets + each Royal face individually) and at
  120×168 (in-game thumbnail size): text readable, no clipping, Chinese + English names,
  value/penalty and the Royal/count markers all present.
- SHA-256 comparison: the 8 normal cards, card back, table background and app icon are
  byte-identical before and after the Royal Goods work.
- Reproducibility: a fresh copy of the generator in an isolated scratch tree
  (`--only cards,back,table,icon`) reproduced all 15 card faces, card back, table and
  icon byte-identically; `--only royal`, `--only cards`, `--only back,table,icon`,
  comma-separated single keys, `--preview` and `--list` all exercised.
- No files outside `game/assets/art/cards/`, `tools/art/generate_cards.py`,
  `docs/art-notes.md` and `tools/art/_preview/` were modified; game scripts/scenes,
  `project.godot` and `native/` were untouched; no commits were made.
