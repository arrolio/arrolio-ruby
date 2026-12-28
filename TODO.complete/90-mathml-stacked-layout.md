---
priority: P2
impact: medium
depends_on: [75]
layer: flowable
status: done
est: 1d
---

## Problem

MathML stacked layout (mfrac, msqrt) renders flat.

## Measured nuance (2026-08-19)

Do NOT expand line height for every line carrying sub/superscript
runs: the reference keeps ordinary symbol sub/sups compact (the
terminology region's E_min/D_max/v_min lines are single-height and
were aligned). Only the parenthesized display-style expressions
(e.g. 5.3.2's ": (0.3 <= pLC <= 0.8)," after a colon) lay out stacked
- whole expression ~10pt below the text baseline, parens at the
text level, box two lines tall. A global 1.9x on math lines was
tested and overshoots the document by 2 pages (29 vs 28). The
discriminator between compact sub/sup and stacked expressions is in
the base XSL's stem handling (not the OIML extension) - find it
before implementing.


MathML fractions (`<mfrac>`) render as "numerator denominator" on one
line instead of a stacked fraction. Other stacked elements (mroot,
msqrt) also need vertical layout.

## Current state

- MathML integration: SHIPPED (plurimath/mml)
- `ELEMENT_HANDLERS` registry: mi, mn, mo, msub, msup, msubsup, mfrac
- 10 specs covering basic elements

## Approach

1. **Stacked fraction flowable.** Create a `MathFractionFlowable` that
   renders numerator centered above denominator with a horizontal rule.

2. **Vertical layout in renderer.** The renderer needs to handle
   `Output::PlacedBox` with `data[:type] == :math_fraction`:
   - Draw numerator at top
   - Draw horizontal rule at middle
   - Draw denominator at bottom

3. **Mroot/msqrt.** Render radical sign with content.

4. **Mtable.** Render simple matrices.

## Done-When

- [x] `<mfrac>` renders as stacked fraction with dividing line
- [x] `<msqrt>` renders with radical sign
- [x] `<mroot>` renders with index
- [x] Math content vertically centered in line (numerator raised 0.55em,
      denominator lowered 0.35em, narrower part centred on the wider one)
- [x] Specs cover fraction, sqrt, root

## Resolution (2026-12-28)

Runs carry the stacking: `Content::InlineRun#fraction_part`
(:numerator / :denominator), `#overline` (radicand vinculum) and `#radical`
(the radical sign, drawn as three strokes because the standard 14 fonts have
no U+221A). `MathML::InlineRunExtractor` emits them for mfrac/msqrt/mroot
in document order (the node's `element_order`, interleaved with the typed
collections — the typed collections alone are grouped by element type, so
`<mfrac><mrow>…</mrow><mn>2</mn></mfrac>` came out with the denominator
first). `TextLayout::FractionStacking` (shared by the greedy and Knuth-Plass
breakers) folds the denominator back over the numerator and pulls the rest of
the line left; the renderer raises/lowers the parts, draws the fraction bar
at the union extent, the radical and the vinculum; `TextFlowable` gives a
fraction line the taller math slot. The greedy breaker also stopped dropping
`baseline_shift`/`font_size_scale`/`href` when slicing runs (sub/superscripts
rendered flat on the default path). Specs: `spec/arrolio/math_stacked_layout_spec.rb`,
`spec/arrolio/math_ml/inline_run_extractor_spec.rb`.

## Measurement

Affects ~5 formula references in OIML body text.
Last measured: 2026-08-08.
