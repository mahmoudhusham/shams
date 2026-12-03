# Shams app — overrides MASTER.md

The generated MASTER picked a landing-page pattern ("Trust & Authority + Conversion") and a
futuristic display pairing (Syncopate / Space Mono). Neither fits an offline, Arabic-first,
night-time household tool, so these rules override it. Kept from MASTER: rounded cards
(16–24 px), natural shadows, 4.5:1 text contrast, no emoji icons, dark-mode support.

## Direction
"A calm lamp at night." The app is opened in the evening, often in the dark, by a family
deciding what to switch on. One sentence leads every screen; detail sits one tap away.

## Colour (semantic tokens, `app/lib/ui/theme.dart`)
| token | night (default after sunset) | day |
|---|---|---|
| background | #0E1422 (deep indigo night) | #FAF6EE (warm sand paper) |
| surface/card | #172035 | #FFFFFF |
| surfaceRaised | #1F2A44 | #F2ECE0 |
| text | #F3EEE3 | #1C1A16 |
| textMuted | #B4BCCB (7.9:1 on bg) | #5A5447 (7.0:1) |
| sun (primary) | #F5B544 solar amber, text on it #1C1A16 | #B26A00 (4.6:1 on white), on it #FFFFFF |
| good | #5CC98A | #1E7A46 |
| warn | #F0A04B | #9A5200 |
| stop | #FF7A6B | #B42318 |
| border | #2C3956 | #E2D9C6 |

Status is never colour-only: every warning carries an icon + a word ("STOP", "warning",
"not checked").

## Type
System font (Android: Roboto + Noto Sans Arabic fallback) — works offline, no download.
Scale: display 30/36 bold (the lead sentence), title 20/28 semibold, body 16/24, label 14/20,
caption 13/18 (never below 13). Large-text option multiplies by 1.3. Numbers use Western
digits and tabular figures.

## Shape & space
4/8 rhythm; card padding 20; card radius 20; chip radius 14; min touch target 48 dp.

## Components
- **Lead sentence** — display style, sun-coloured time ("until **3:40 am**").
- **Result card** — title row (icon, title, "how?" info button, read-aloud button), one big
  number, one plain sentence, optional chart/body. Every number is tappable → "How was this
  calculated?" bottom sheet listing inputs, assumptions, steps.
- **Estimate badge** — outlined amber pill "estimate"/"تقديري".
- **Picture choice card** — large drawn icon (CustomPaint, no raster), label, selected state
  = 2 px sun border + check icon (not colour alone).
- **Chips** — single-select rows, always include "I don't know".
- **Accuracy meter** — horizontal bar + "add X to improve" list ordered by impact.

## Motion
150–250 ms ease-out for state changes; what-if toggles animate the "runs out" time via
AnimatedSwitcher. Respect `MediaQuery.disableAnimations`.

## Chart (tonight)
Single-series area chart of battery % from sunset to sunrise, empty floor as dashed line,
"runs out at" vertical marker labelled with text. Mirrors in RTL (time flows right→left).
