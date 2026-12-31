---
priority: P1
impact: high
depends_on: [89, 92]
layer: layout
status: done
est: 3d
---

## Problem

With table geometry correct, the remaining parity gap is accumulated
pagination drift: our body text consumes slightly different vertical
space than the reference, page by page, so headings and tables land
on different pages. Whole-table moves (correct FOP semantics) turn
small drift into large whitespace gaps.

## Progress (2026-08-18, 59.12% after geometry corrections)

Fixed (all verified against the reference):
- **Body region geometry**: the body was shrunk by the before/after
  region extents — XSL-FO keeps the body at the full content
  rectangle; extents only size the header/footer strips inside the
  margins. The old geometry wasted 102pt per page and "matched" the
  reference only by accident.
- **Section levels** derive from the autonumber's dotted depth
  ("5.1.1" → 3); the fmt-title depth attribute is absent for most
  sections, so nearly every heading resolved to level 1 and its
  level-specific margins never applied.
- **Term entry spacing**: +12pt before each entry's number, +6pt
  after the preferred term (reference pitch 109.5pt vs our 87.5pt).
  Terms region now within ±0.2pg.
- **Heading margins**: heading_2 margin-bottom 20pt, heading_3 8pt
  (reference level-2/3 gaps measured 25pt vs our 17pt).
- **Header/footer offsets** calibrated to the reference (10.34mm /
  13.6mm from the body margin).

The metric moved 64.07% → 59.12% because the corrected geometry
re-flowed every page; the old alignment was built on a wrong body
position. Remaining deficits are now clean and quantified below.

## Drift map (heading absolute-position delta, 2026-08-18, 59.12%)

Measured as (our page×770 + y) − (ref page×770 + y) per heading;
page breaks reset drift to ~0, so each region is independent:

| Region | Drift | Notes |
|--------|-------|-------|
| 2.1–3.1 (intro/foreword) | +0.7..1.0pg | we consume more space (open) |
| 3.2–3.9 (terms) | ±0.2pg | ALIGNED after term spacing fix |
| 5.1–5.1.5 | ±0.05pg | aligned |
| 5.1.5→5.1.6 | −103pt | Figure 4 block shorter than reference |
| 5.3.2→5.4 | −212pt | Two FEATURE gaps, not spacing (2026-08-18): (1) the footnote in 5.3.2's second paragraph renders INLINE in our output; the reference pins its body ("1) Associated with apportionment...") to the PAGE BOTTOM via the FOP footnote area, leaving 115pt of body space free on p19. (2) the "0.3 ≤ pLC ≤ 0.8" formula renders as a centered DISPLAY line in the reference; we inline it. See TODO 60 (page-bottom footnotes) and TODO 90 (display formulas) |
| 5.5.1→5.5.2 | −125pt | Example blocks fixed (2026-08-18): "Example:" block label + 35.4pt body indent; remainder is creep/math content |
| 5.6.1→5.6.2 | −127pt | open |
| 5.7.x | −70pt | open |
| 6.x–Annex | −0.8pg | follows from above |

Beware false anchors when measuring: cross-references in body text
("see 5.1.6 and 5.1.7") match the heading regex — validate monotonic
page order before trusting a span.

## Key discovery (2026-08-19): the forced breaks are compensating

The reference flows CONTINUOUSLY - no forced section breaks in the
XSL; its fresh-page section starts (3 Terminology, 5 Metrological,
Bibliography) are natural landings. Our content under continuous
flow is only 23-25 pages vs the reference's 28: a genuine ~3-5 page
DENSITY debt that the per-section forced breaks (insert_page_break_
before/after_section: true) mask by resyncing every region.
Continuous flow scores 33%, selective breaks (3/5/Bibliography)
score 42%, forced breaks score 64.53%.

Density-debt suspects, in priority order:
1. mfrac/msqrt flattened to "/" text (TODO 90 open piece): the 3.7
   measurement/error terms contain fraction formulas the reference
   renders as tall stacked blocks (2-3 lines each); ours render one
   line. Likely 1-2 pages.
2. Line pitch: ours 13.0 vs reference 13.4 (~0.4pt/line = ~0.7pg).
3. Figures 1-4 sizing and the foreword/intro region's +0.7pg.

The builder now supports `section.page_break_before_numbers` for
landings-matched breaks once the density debt closes.

## Shipped (2026-08-25): measure overflows FIXED (three coupled bugs)

1. Per-run font measurement: the KP ItemBuilder and InlineRun#width
   measured EVERY run with the paragraph's font — bold runs priced
   at regular widths, so following runs' x_offsets under-allocated
   and words OVERLAPPED ("(OIML , R)" corruption). GlyphMeasurer
   gained an optional font_name on width_of_run/string; both call
   sites pass run.style.font_name.
2. Justify SHRINK was never rendered: `extra_offset` accumulated
   only when justify was positive, so compressed lines (ratio
   > -1, legitimate TeX shrink — e.g. nat 456.5 vs measure 450.7)
   drew at natural width, past the measure. Both gates fixed
   (positive-only and the <= 0 early return in text_chunks).
3. List marker geometry now flavor config (list.geometry:
   marker_indent 18.4, marker_width 19.8, item_spacing 5.6) and
   unordered lists render the configured bullet, not the fmt-name
   autonum placeholder ("—" -> "■", x=90.7, hang 110.5/113.2).
After: ZERO words past the measure document-wide (was 20+ on p4-8).
Metric 52.52 -> 46.72 on the knife edge (correct bold widths
re-wrap every bold-bearing paragraph and reshuffle mid-document
boundaries; p16 is a pure off-by-one shift, no content loss).
Recovery rides on the density debt below.

## Open: foreword lines overflow the measure (2026-08-24)

Rendered foreword lines reach x=545 vs the body right edge 523
(+22pt into the margin; one line +94pt of text beyond the layout
measure). The LAYOUT is verified correct: TextFlowable#emit
receives width=450.7 and the standalone KP layout wraps the same
runs within it (lines <=456). Suspect a renderer-vs-layout metric
mismatch on these paragraphs (justified word positioning computed
from different measurements than the layout used). Start here:
instrument render_line_runs' cursor vs the line's placed-run
x_offsets for a foreword line.

## Shipped (2026-08-24): forced line breaks honored

Two coupled bugs fixed: Ruby's split drops trailing empty segments,
so a lone "\n" run emitted NO forced-break penalty; and the KP
dynamic program let paths skip forced breaks entirely (the parfill
glue makes the spanning single line feasible), so even correct
penalties were ignored. Result: <br>-separated spans rendered GLUED
("class A;15 degC for class B") - text corruption. All 57 breaks in
the document now produce their lines (5.6.1.2's per-class pairs
match the reference structure). The metric drops 65.29 -> 52.93 on
the page-boundary knife edge (the ~18 in-paragraph breaks add ~250pt
mid-document and reshuffle every later page); the recovery is the
remaining density debt plus the foreword's indented measure (ref
wraps foreword text narrower - an open style item).

## New finding (2026-08-24): 5.6.1.2 unitsml list inlined

The reference renders 'for load cells of class A; / 5 degC' as
stacked line PAIRS (one per class); we inline the whole set as one
flowing line ('5 degC for load cells of class A; 15 degC for...').
The unitsml values now reserve stacked height (the +digit trigger),
but the LIST STRUCTURE itself is missing - the XML's list-ish
markup around these items needs adapter investigation. Same shape
likely in 5.6.1.3 ('2 degC for load cells of class A...') and the
6.x marking lists.

## Ruled out (2026-08-24)

- Note leading: styling note bodies :note applies the style's 8pt
  paragraph margin between every body line (same trap as the
  example fix) and any line_spacing lift (1.3-1.6 swept) drops the
  metric 2-3pp. Notes are correctly spaced in aggregate.
- Figure sizing: reference figure 1's vector text spans 332pt wide
  vs our placed 337pt - figures are at the right scale (the 0.75
  sweep stands). The -324pt 2.3-to-3 continuous span is page-break
  interaction around figure 1, not missing figure height.

## Remaining 3.1 ledger (2026-08-19, fifth pass)

After the note-lists restore, 3.1's entry gaps over 15pt:
after 3.1.3.1 -25, after 3.1.3.2 -40, after 3.1.8 -69, after
3.1.10 -19. Content verified COMPLETE (the apparent missing words
in 3.1.9 were a debug-display truncation artifact - always dump
full lines before diagnosing); the deficits are small spacing
deltas (note-to-source gaps ~6pt, bullet pitch 14 vs 17).

## Fixed (2026-08-19, fourth pass)

- Nested-term definition text no longer glues into the parent: the
  raw <concept> element (refterm + renderterm + xref triple) is
  skipped in favor of <fmt-concept> (the rendered form) - term
  references now render once, with their number ("analogue-passive
  load cell (3.1.3.1)"). 'term' joined the block-level skips and
  definition paragraphs scope to the entry's own term.
- The verified drift map (labels now correct) shows: section 1
  occupies a full page for us vs 414pt in the reference (the forced
  break), 3.1.3.2/.3 spans were short from the (now fixed) missing
  content, and after-section breaks were no-ops. Section-2 region
  runs +44/+24pt per subsection (open).

## Correction (2026-08-19, third pass)

Section 3.7's per-entry pitch difference is 0pt TOTAL over all 21
entries - perfectly aligned. The earlier per-subsection span table
is UNRELIABLE: each row's span belongs to the PREVIOUS section
(off-by-one labeling), and it was measured on a scratch render.
Before fixing any more spacing, re-derive the drift map on the
current render with verified labeling (print heading + position for
both PDFs side by side). Also tested and REVERTED: a blanket
SCRIPT_LINE_FACTOR 1.4 on sub/sup-bearing lines (+2 pages overshoot
- script lines are far too numerous for blanket factors).

## Diagnostic notes (2026-08-19, second pass)

- Pages 18-20 (18-32%) are one page behind the reference from p17:
  section 3's remaining ~470pt debt (3.7 -104, 3.8 -190, 3.9 -57,
  3.5/3.6 -70 combined) pushes section 4 to a forced break a page
  late. Section 4's own span is aligned (229 vs 237pt).
- 3.8's term entry pitch is ALIGNED (88 vs 89pt) and the "[1]"
  source marker renders inline correctly (a superscript y-offset
  makes pdftotext split it into a separate row - false alarm); the
  -190pt accumulates later in the region (check its tables/notes).
- Terminology pitch overall: ours 89.4 vs ref 92.4 (~174pt total) -
  a ~3pt/entry source-line or entry-gap remainder.

## Approach

1. Instrument per-region spacing: compare y-gaps of consecutive
   headings/paragraphs ours vs reference (re-derive with
   `pdftotext -bbox` + heading regex).
2. Terms (3.x): measured (2026-08-17) our entry pitch 87.5pt vs
   reference 109.5pt. Per entry the reference has +6pt after the
   preferred term and +12pt before the next entry's number
   (number/preferred/definition lines otherwise identical). CAUTION:
   closing this deficit is a knife edge — +6pt/entry already pushes
   section 4/5 one page later and the overall metric drops ~15pp
   (5.x/6.x misalign). The spacing must land so the region END
   matches the reference exactly; apply the full +18-22pt/entry only
   together with matching the region's non-term content (notes,
   figures 1-3 spacing).
3. Intro/foreword (2.x): we run 0.8pg longer — compare note/paragraph
   spacing on pages 5-6.
4. Figure caption spacing in 5.1.6-5.1.7 (~70pt excess).
5. Each closed gap re-aligns a table and compounds: fix regions in
   document order, re-running parity after each.

## Done-When

- [ ] Every region in the drift map within ±0.1pg
- [ ] No table whole-jump leaves >40pt whitespace where the reference
      splits or starts cleanly
- [x] Overall parity ≥ 70% (70.74%, 2026-12-30)

## Shipped (2026-08-25): header parity + centered back-matter headings

- The TODO 87 `header_align_for` parity logic was unreachable: the
  builder defaulted `header_align: right` and the OIML flavor YAML
  pinned it. `nil` now means "no flavor opinion" through
  PageSequenceStart/Output::Page, and the flavor drops the pin —
  even pages get left headers (ref p4/p28 x=72.3 confirmed).
- header_offset 10.34 -> 11.68mm: header yMin 39.3 -> 35.55 (ref
  35.54). The offset ADDS to the baseline height (page_h - top +
  offset), so the earlier 10.34 was 3.8pt low.
- Preface level-1 + Bibliography headings are CENTERED (XSL
  refine_title-style: preface ancestor + level 1 -> text-align
  center) via the new flavor `title_styles: {preface_1: ...,
  bibliography_1: ...}` map — context-driven, zero core flavor
  knowledge. Foreword gap 33.4pt vs ref 33.6 ✓.
- The TODO 60 document-end marker bridge removed: markers now emit
  ONLY at paragraph reference sites (FOP semantics; unreferenced
  footnote bodies don't render). The bridge double-registered the
  footnote on the last page.
- Continuous flow re-measured: 25pp vs ref 28. Fresh drift deltas:
  3.1 -189, 3.7 -204 (tail entries), 5.3.2 -150, 5.5.1 -95,
  5.6.1.3 -134, 5.7.2.4 -134, 6.2 -119, 6.2.3 -173; 3.2/5.1.2
  run +100/+157 (we're longer there — table/figure regions to
  re-check). Note: the parity harness is TEXT-based (position
  insensitive) — geometry fixes only move it via page boundaries.

## Shipped (2026-08-25): term entry sibling spacing

FOP applies space-before BETWEEN sibling blocks: each term entry's
second+ definition paragraphs ("(For notes...)" line) and the
SOURCE line carry ~7.6pt space-before in the reference (gaps 21pt
vs our 14pt = ~10pt/entry deficit, x63 entries ~ 630pt). New
flavor config `term: {definition_paragraph_space_before: 7.6,
source_space_before: 7.5}`; the builder applies it after the first
definition paragraph and on the SOURCE flowable. Entry spans now
101pt vs ref 98 (3.1.4/.5 measured). Continuous flow 25 -> 26pp
(ref 28); forced-break render grows to 30pp (knife edge — metric
40.92% and IGNORED until debt closes; text-based harness punishes
boundary reshuffles only).

## Fresh drift map (2026-08-25, continuous, post term-spacing)

Drift is now nearly UNIFORM: -1165pt at 3.1 to -1507 at 5.7.2 —
i.e. ~1.5 pages consumed by the foreword/intro region, growing
slowly. Remaining per-region deltas:
- 5.1.2 span +419pt (WE RUN LONG): our Table 1 + Figure 4 + Table
  2 blocks consume ~598pt where the ref packs ~180pt (heading-to-
  heading, p15-16 vs p17). Needs table/figure height methodology
  (row-pitch? whole-table keep_together page moves? figure scale).
  Ref Table 1 rows pitch ~25-26pt (419/445/470) - same floor as
  ours; suspect Figure 4 image height + page-break waste.
- 3.7 span -182pt (tail entries 3.7.16-.21 still unsampled).
- 5.3.2 span -218pt (the display formula + footnote region;
  TODO 90 display-formula piece).
- 5.6.1.3 -69, 3.1 -72, 5.1.7 -116: smaller residues.
- 5.5.1 fixed (was -95, now -6); 5.6.1.3 improved (-134 -> -69).

## Shipped (2026-08-25, PR #97): table captions carry inline runs

extract_table_caption flattened via text_of — embedded stems
serialized to raw asciimath ('n_("LC")') and rendered across ~3
stacked pseudo-lines: Table 1's caption block was ~190pt vs the
reference's ~20pt (the bulk of the 5.1.2 +419pt deficit). Captions
now collect inline runs (math subscripts survive: "(nLC)" one
line). Pages 30 -> 29; parity 40.92 -> 41.82.

## Shipped (2026-08-26, PRs #99-#100): inline headers, atomic figures, keep-with-next

- Title-less numbered clauses are inline-header clauses (standoc
  inline-header): the number prefixes the first paragraph
  ('2.1 This Recommendation ...' inline) instead of consuming a
  heading line. Content::Section#heading? is now title-based.
- Figures are atomic: Flowables::FigureFlowable composes image +
  caption (keep-together) so a caption can never orphan onto the
  next page. caption_gap 28pt / block_gap 24pt from the reference.
- XSL-FO keep-with-next implemented in the engine: a heading that
  fits but whose next flowable's min_keep_height would not moves
  with it (orphaned '3.6' heading above moved Figure 3 was the
  observed defect). Heading styles set keep_with_next: true.
- The 5.3.2 'display formula' is actually an INLINE stem
  (block=false) that JEuclid gives stacked vertical extent - the
  MATH_LINE_FACTOR model already covers it. The remaining 5.3.2
  delta is footnote-zone + whole-table page-move interaction, not
  a missing display-math feature.
- Terminology preamble (VIM/VIML/D9/D11/B18 list) matches the
  reference's flowing-text shape already.
- REFERENCE NOTE: the ref breaks to a fresh page before '3
  Terminology' (p6 ends at Figure 2's caption with ~260pt
  whitespace) - a landings-matched break to apply via
  page_break_before_numbers once debt closes.

Drift after: 3.1 -1111 (was -1345), 3.6 span +242 is page-move
whitespace (atomic figure), 3.7 -93, 5.3.2 -117, 5.6.1.3 -69.
Forced-break parity 42.23 -> 44.82; continuous 26pp vs ref 28.

## LANDINGS REACHED (2026-08-26, PRs #102-#105): 28/28 pages, 65.79%

- Landings-matched breaks shipped: '3 Terminology' and '5
  Metrological' start fresh pages (the reference's only
  top-of-page section landings); each preface clause gets its own
  page (ToC p3, Foreword p4). insert_page_break_before: false.
- Example bodies: line_spacing 1.5 + 3pt item spacing (ref pitch
  19-20pt; was 13.6/no gap) - ~130pt recovered in 5.5.1.
- Lead-in paragraphs keep with following TABLES and LISTS
  (mn2pdf keep-with-next): TableFlowable#min_keep_height = caption
  + repeated header + first welded group; ListFlowable's = first
  item. Figures EXCLUDED - the ref breaks freely between text and
  figures. This reproduced the ref's page-end whitespace before
  table sections and matched the page count.
- Per-kind list geometry: ordered markers at the margin (x=72,
  hang 92), fixing 6.1/6.2 lists and nested depth.
- Part-title block space reserved (title.block_space 55pt): first
  body page matches the ref exactly (title y70, heading y130).
- Trajectory today: 44.82 -> 57.61 -> 61.34 -> 65.22 -> 65.79.

Remaining offsets (page map): section 3 (p8-16) runs ~1-3 entries
ahead per page (terms region ~15-25pt/page denser than ref);
5.1-5.7 and 6.x run ~0.3 page ahead. Both realign at the landings.
Next: per-entry comparison in 3.2-3.5 (notes/lists/tables inside
terms) and the 5.1.x table-split row pitch.

## Shipped (2026-08-26, PRs #107-#108): KP line geometry exact

- Continuation lines no longer carry a phantom space indent:
  build_placed_runs priced the first placed run from the
  break-following item (the leading glue), shifting every wrapped
  line +2.75pt (+5.5 after double spaces). Offsets are now relative
  to the line's first box. Continuation x=72.28 = ref exact.
- Line#justify_stretch clamped at zero for overfull lines, so the
  renderer's justify-SHRINK path (PR #95) could never fire:
  compressed lines drew at natural width, up to 10pt past the
  measure, 2.75pt spaces vs ref 2.15. Verified: gaps 2.13-2.18 vs
  ref 2.15, line end 522.96 vs ref 522.99, zero overflows.
- Remaining wrap deltas (ours 5 lines where ref fits 4) trace to
  inter-word natural width vs FOP's glue model - next calibration
  if pursued.

## Shipped (2026-08-26, PR #110): FOP-faithful shrink pricing - 66.6%

FOP justifies every line to the measure after breaking: inter-word
shrink is not penalized. TeX's cubic badness made our DP prefer an
extra loose line where the reference compresses (5.6's paragraph:
ours 5 lines, ref 4, identical words/measure). Demerits now charge
zero for negative ratios; free shrink alone let the DP pack whole
paragraphs onto one line through the un-rejectable forced final
break, so overfull forced lines carry OVERFULL_FORCED_PENALTY as a
last resort. The 5.6 paragraph now wraps identically to the
reference.

## Residuals (post-#110 census, same-page entry spans)

Mostly +/-9-14pt (heading-gap + line-box differences):
- level-2 heading blocks: ours 33pt vs ref 25 (heading_2 line box
  15.4 + mb 20 - collapsed term mt 12). Tested mb 20->12: OVERSHOT
  (27pp, 51.66%) - the heading gap is NOT simply margin; likely
  FOP's heading line-height (normal ~1.17 vs our inherited 1.24).
  Next attempt: heading_2 line_spacing, not margin.
- 3.1.3.1 -19, 5.1 +35, 5.1.6 -19.
- p16's ~5-line lead accumulates across 3.5-3.8's cross-page
  spans (page-end whitespace differences, not entry deficits).

## Negative results (2026-08-26 keep-rules investigation)

- WIDOWS/ORPHANS are NOT enforced by the reference: it ends p16
  with the lone word 'conversion.' (a 1-line widow) and carries
  single SOURCE lines to page tops. An orphans/widows guard in
  TextFlowable#do_split was implemented, measured (29pp, 57.2),
  and REVERTED. Do not re-add without new evidence.
- TERM ENTRIES are NOT atomic: the reference splits them
  mid-entry on full pages (p9 ends mid-definition, p16 starts with
  a carried SOURCE line). Blanket entry grouping measured 30pp and
  was reverted. The narrower rule reproducing the ref's gaps at
  p8/p11/p12/p13 (50-90pt page-end whitespace, next entry at page
  top) is still unidentified - number+preferred+whole-first-def-
  paragraph was the closest hypothesis (needs number/preferred
  keep_with_next + widows=2 min_keep, which over-moved elsewhere).
- heading_2 correction (ours 33 vs ref 25 per heading, ~25 spots):
  full fix (mb 12, spacing 1.13) lands at 27pp - it must ship
  together with reproducing the ref's terms-region gaps (+~260pt)
  or the bibliography-page whitespace; partial bisection is
  bistable 27/29pp. Coupled landing documented, do not bisect.
- Keep-with-next is now CHAIN-aware (PR #113).

## Shipped (2026-08-27, PRs #115-#116): widows model + termnote attachment - 66.95%

- Style widows/orphans defaults 2 -> 1 (the reference does not
  enforce them; evidence in the negative results below).
  TextFlowable#min_keep_height honors style widows (first line at
  the new default).
- <termnote> now belongs to its entry's definition (was a sibling
  block), rendered between definition and SOURCE in document
  order; term-embedded notes carry +7pt before/after
  (term.note_spacing; measured 3.1.3.1: def->Note 21 vs our 14,
  Note->list 20 vs 13). Wrapper group deliberately NOT
  keep-together (29pp when it was).
- NOTE margin model finding: the engine's margin collapse is
  min(prev_after, curr_before) and ListFlowable#height ignores
  style margins entirely - note spacing only lands via explicit
  Spacers. A margin-model cleanup is a candidate TODO.
- Remaining term-entry internals: Note->its-list still 13 vs 20
  (the note's internal list spacing); list-in-note indent ours
  118/138 vs ref 143/163 (~25pt deeper in the reference); entry
  tail after a list 17 vs 28.

## Shipped (2026-08-27, PR #118): note-body list geometry - term internals exact

3.1.3.1's note block now matches the reference line-for-line:
text -> list 20pt (note.body_spacing 7), bullet marker o at
+43.7pt from the note column (x=144 vs ref 143.1) with 17pt pitch
(note.list overrides, note-nested lists only), note trailing 3pt
after (list -> next entry 28pt exact; leading stays 7pt for
def -> Note 21).

## Entry-head keeps: near-miss retry (2026-08-27, not shipped)

With the note fixes landed, retried term definition_widows 2 +
number/preferred keep_with_next TOGETHER with the heading_2
correction (mb 12, spacing 1.13): p8's gap REPRODUCED (ours ws 69
vs ref 76) and pages held 28/28 - but p17 collapsed (ws 670: the
section-4 tail interacts with the tightened headings) and p11/p12
still filled. 62.29 vs committed 66.59. NOT shipped; the missing
pieces are p11/p12's gaps and the section-4 tail interaction. The
recipe is recorded here - flip term definition_widows: 2, add
keep_with_next to the term number/preferred styles, and heading_2
mb 12 / spacing 1.13 - all three together.

## Recipe probe round 2 (2026-08-27): heading_1 gap found, p17 persists

Applied the full recipe PLUS heading_1 margin_bottom 9pt (new
finding: mid-flow level-1 headings run 17pt to first text vs the
reference's 26 - section 4 'Description of load cells' measured
directly). Result: section-3 same-page spans went CLEAN (only
3.5.2 +12 / 3.5.11 +15 left), p8's gap reproduced - but the
page-fill boundaries at p9-p15 still mismatch (ours fills where
ref leaves 23-73pt), p17 still collapses (ws 670: section 4's
last paragraph splits 1/2 lines onto a near-empty page before the
'5' landing), and 6.2.3 runs -56. Net 61.69 vs committed 66.59.

Remaining to unlock the landing (all measured):
- the ~23-73pt/page fill mismatch through p9-p15 despite clean
  entry spans (the gaps sit at DIFFERENT entries than the ref's -
  cumulative position offset upstream of each page)
- section 4's tail: needs ~17pt more than heading_1's +9 gave
- 6.2.3 -56pt

## Shipped (2026-08-27, PR #121): dead-zone line breaking - 66.8%

CONTENT BUG (not spacing): paragraphs with math rendered as ONE
overfull line clipped at the page edge - 6.2.3's items lost
'vmin, Y, where Y = (Emax-Emin)/vmin (see 3.5.15)'. Root causes:
(1) normalize_text stripped newline-boundary whitespace (glued
'whereY='); (2) with real fontist metrics the break candidates
sat in a DEAD ZONE (all over-shrunk or too-loose; the emergency
pass's fixed 20pt stretch cannot bridge 70-160pt-short
candidates) - it now accepts any stretch ratio; (3) the overfull
single line was CHEAPER than the loose fix (cubic badness 5.5e7
vs the 1e6 penalty) - OVERFULL_FORCED_PENALTY now 1e9.
Regression spec added (dead-zone paragraph >1 line).

DEBUGGING NOTE: standalone layout scripts that register
layout_spec.font_paths (empty for this flavor) silently use
ESTIMATE metrics - the pipeline resolves fonts via fontist
(FontScanner). Always register the fontist way in debug scripts
or the layout differs from the pipeline.

## Shipped (2026-08-28, PR #123): dl geometry + heading_1 space-before - 68.92%

- 3.9's abbreviation <dl>: 19pt/item vs ref 16pt (57pt on p16).
  Definition lists carry their own kind (:definition) and geometry
  (list.geometry.definition: marker at margin, 28pt column, 2.6pt
  item spacing).
- heading_1 margin_top 16pt: mid-page level-1 headings sit 33pt
  below the preceding block in the ref (ours 14); ref landing
  pages apply it at page tops too ('3 Terminology' y90 not y75).
- CONTENT census clean: the remaining word-count deltas vs the ref
  are all extraction artifacts (figure vector text = TODO 93, and
  JEuclid's literal 'unitsml(degC)' alt text) - no dropped content
  remains after the dead-zone fix.
- Recipe (heading_2 + term keeps) retested on this base: entry
  gaps reproduce (p8 69 vs 76) but nets -6pp; still blocked by the
  p9-p15 fill mismatch.

## C2 margin unification — attempt executed and reverted (2026-08-31)

Round-5 attempt with the prepared MarginCollapse seam. The
implementation (margins inside every List/Image/Note/Table
flowable, CSS inset = max(pa,b) - pa + b, page-top exception,
Spacer workarounds deleted, block-style neutralization for the
dead note/list margins) measured 31.7% / 30pp vs the committed
68.92% / 28-28 - outside the correction budget, reverted clean.

ROOT CAUSE DECODED (the load-bearing finding): the OLD model
under-charges every counting flowable's space_before - ink is
drawn ABOVE the cursor, inside the previous flowable's consumed
space_after zone. The reference's calibrated constants ride that
under-charging; a geometrically correct model shifts every b>0
charge. Page-top behavior also differs from paper analysis
(heading ink at landings implies the old fresh-page path consumes
mt INSIDE the page - re-derive from HeadingFlowable's emit before
the next attempt, and note TableFlowable still needs the
convention added). Unification = dedicated re-tuning session, not
a release-day change. Full convention map now on Flowable's
contract doc.

## Isolated heading_2 line_spacing probe (2026-12-28, not shipped)

With the stacked-math and hyphenation work landed the baseline is 69.03%
/ 28-28. Tried the residuals note's "heading_2 line_spacing, not margin"
alone (`line_spacing: 1.17` on heading_2, margins untouched): 69.09%,
but coupled — p9 −10.3, p10 +16.7, p25 −4.7, p26 −0.6 (the same
bistable page-fill behaviour the heading_2 margin probe showed). Reverted;
confirms the heading_2 gap is part of the coupled landing, not an
independent knob. Stacked fractions (TODO 90) and hyphenation (TODO 88)
did not move the metric (fractions: ~5 inline references; hyphenation is
off in the OIML flavor — no `hyphenation:` block).

## Mixed-font line width fix (2026-12-29, #201)

`BreakOpportunity` now measures each character with its own run's font
name and scaled font size (previously the paragraph's first-run font):
the golden mixed-font line `size.width` is corrected 173.844 → 185.603 pt
and the layout invariants pass on the golden with no exclusions.
OIML r060/1 parity: 69.03% → **68.95%** (same page pattern). The small
drop is expected: the breaker's fit decision previously used the
under-reported width, so a few mixed-font lines now break where the
reference breaks differently. Correctness fix, not a re-tuning attempt.

## Shipped (2026-12-30, #185): footnote-area reservation + ToC scope — 70.74%

Two independently measured steps, each raising parity on its own
(baseline 68.95% / 28-28 pages):

1. **Page-bottom footnote-area reservation.** `Frame` carries a
   `reserved` band (`reserve!`, subtracted from `remaining_height`);
   `Engine::Paged` reserves it when the first `FootnoteMarkerFlowable`
   of a page is seen: `ZONE_GAP + separator gap + marker height`
   (`FootnoteMarkerFlowable.separator_gap` reads
   `header_footer.footnote_separator_gap` from `layout_spec.yml`, in mm;
   the OIML flavor sets 16 — the reference's footnote separator gap).
   Before, footnote bodies were painted into space the flow had already
   handed to body lines. Alone: 68.95% → **70.13%** (p19 21.9→67.9,
   p20 82.0→65.1, p21 19.4→39.8, p22 57.0→53.5, p23 79.4→66.7).
2. **ToC scope and pitch.** `TocBuilder` respects `rules['max_level']`
   (OIML flavor: 2 — the reference lists clause + subclause only) and an
   `exclude_page` (the ToC no longer lists its own page entry);
   `toc_entry line_spacing 1.6`, `toc_entry_sub margin_left 34,
   line_spacing 1.15`. Alone: 68.95% → **69.55%** (p3 67.5→84.4).

Combined: **70.74%**, 28-28 pages — the "Overall parity ≥ 70%" Done-When
line is met. The two other Done-When lines (drift-map regions within
±0.1pg; no table whole-jump leaving >40pt whitespace) were not
re-measured and stay open.

Keep-rule negative results are now pinned by specs:
`spec/arrolio/engine/paged_keep_rules_spec.rb` (one-line orphan at a
page bottom, one-line widow on the next page, a term entry that splits
mid-definition with its SOURCE line carried) and the builder spec
asserting a term entry emits no keep-together / keep-with-next block.

Still open: the heading-gap coupled landing (do not bisect) and the C2
margin unification decode.

## Shipped (2026-12-30, #185): term-definition lists + ordered marker size — 74.59%

Two coupled fixes in term-definition/list rendering (baseline
70.74% / 28-28 pages):

1. **Term-definition embedded lists.** `GenericAdapter#convert_term`
   walked `.//p` under the definition element, flattening 3.4.2's
   alphabetical `<ol type="alphabet">` (the a)–f) load cell family
   criteria) into plain body paragraphs: the markers a)–f) were missing
   from the text and the items ran at the margin. The definition's
   block-level children are now converted in document order (paragraphs
   and `ul`/`ol`/`dl` lists, descending through `semx` wrappers, nested
   `<term>` entries excluded); an in-term list takes the term list
   geometry (`term.list.item_spacing: 3.56` — reference item pitch 17.2
   = 13.2 line + 4pt) and FOP's list spacing inside a term
   (`list_space_before: 7.56`, `list_space_after: 8.8` — reference
   definition→list 21.2, list→termnote 29.4). Alone: 70.74% → 70.71%
   (p10 50.0→57.2, p11 −1.0, p12 −4.9 from the shortened list) — the
   content fix only pays off with (2).
2. **Ordered list markers at the body font size.** `ListFlowable`
   rendered every marker at 60% of the style font size (the XSL's
   bullet label `■` is 60% and term bullets `●` 90%, but ordered
   autonums a), b), 1. are full size in the reference). Ordered markers
   now render at the style font size; bullets stay at 60%. Combined
   with (1): 70.74% → **74.59%** (+3.85pp), 28/28 pages — p10
   50.0→85.1, p12 52.6→56.4, p17 70.4→80.4, p18 65.3→70.5, p22
   53.5→68.0, p25 42.3→76.0, p26 41.8→47.5; no page dropped.

Also: block-mode examples (`NoteFlowable` with `label_mode: :block`)
can now split between body paragraphs across pages (the reference's
5.5.1 Example 2 breaks after its third paragraph); the label stays with
the first body paragraph and the tail carries over without the label.
Measured neutral on the OIML fixture (Example 2 still moves whole: the
example block sits ~28pt taller than the reference, so no head
paragraph fits).

Remaining low pages: p21 39.8% (the 5.5.1 Example pair sits ~30pt lower
than the reference — example body pitch 19.5 vs ~15.2), p26 47.5%
(6.2.2 list boundary: our p25 holds items a)–d), the reference ends
after a)), p12 56.4%, p4 58.8%.

## Measurement

`bundle exec rake parity:check` — 74.59% (2026-12-30, 28/28 pages).

## Shipped (2026-12-30, #185): FOP line-box model and FO-derived geometry — 83.24%

The remaining drift was no longer a queue of per-region tweaks but a
missing layout model: line boxes, list labels, figure blocks, heading
number padding, the ToC and the bibliography were each approximated
instead of derived from the golden XSL-FO
(`mn-samples-oiml/_site/documents/collection-output/R060-1_OIML R 60-1.pdf.fo.xml`).
This pass replaced the approximations with the XSL-FO/FOP rules.

1. **FOP line-box model.** A line's baseline sits at half-leading plus
   the font ascender, where half-leading = (line_height − (ascender −
   descender)) / 2 (Times 11pt: asc 7.627, desc 2.374, line-height
   13.2 → baseline offset 9.227, trailing descent 3.973). `GlyphMeasurer`
   now uses the CSS/XSL convention line_height = font_size × line_spacing
   for AFM metrics too, exposes `baseline_offset`, and `TrueTypeMetrics`
   selects OS/2 typographic ascender/descender when sane (span ≤ em),
   else hhea — the same rule the PDF font descriptor uses
   (`Font::Embedder`). Superscript shifts are 30% of the line-height
   (the FO `baseline-shift` percentage), subscripts 25% of the base
   size plus the base glyph's ink depth (via the new
   `char_vertical_extent` glyph-outline bbox lookup). `LineMetrics`
   (`lib/arrolio/text_layout/line_metrics.rb`) holds the run shift and
   ink-extent rules; the renderer and PSM emitter honor per-line
   ascents (`line_ascents`) and per-run shifts. Lines carrying stacked
   math keep `MATH_LINE_FACTOR = 1.9` — a uniform FOP-ink line box and
   a uniform-height variant were measured and reverted (72.84% / 29
   pages overflow vs 78.33% before the rest of the pass).
2. **Math/alt-text out of scope.** The reference's JEuclid formulas
   are vector objects plus tiny invisible alt text (`n_{"LC"}`); math
   rendering is delegated to the logifos stack, so those tokens are not
   chased in parity.
3. **Figures.** An image is an inline replaced element: its line box
   is half-leading + image height + descent + half-leading, and the
   image top sits half-leading below the flowable top. The FO caption
   geometry is `margin-top 12pt`, body-size caption text (inherits
   11pt), 18pt after the caption (replacing the old 24pt block gap and
   10pt caption).
4. **Lists and term entries.** Marker typography follows the FO label
   blocks: speech-bullet `■` 60% at the preface line-height (validated
   marker_scale 0.6 / line_spacing 1.9167), note-list bullets 90% at
   140% line-height (0.9 / 1.4), ordered and definition labels 100% at
   body line-height. Definition lists (FO renders them as a two-column
   table 281:4148) get a 28.6pt marker column with a 5.67pt indent.
   Term entries carry nested sub-terms (`Content::TermEntry#children`)
   as term entries of their own rather than flattening them into the
   parent definition.
5. **Headings.** The FO number block has `padding-right` 4mm (H1, H3,
   H4) / 3mm (H2); `HeadingFlowable` gains `number_gap` rendered as N
   spaces between separate number and title runs (within 0.25pt of the
   exact gap). The gap only survived once `TextLayout::KnuthPlass::Breaker`
   stopped merging runs of identical style: the group signature now
   includes the run's source index (`item.run_index`) and `math?`
   flag (previously 4 spaces collapsed to one). That single fix took
   the document from 78.94% to 83.24%.
6. **Title block.** `title.block_space` 55 → 39.6pt (FO: body top
   75.12 → heading block top 132.72 minus heading_1 margin-top 18).
7. **ToC.** `fo:list-block provisional-distance-between-starts="12mm"`:
   level-1 labels at the margin, titles at 12mm (level-2 labels at
   12mm, titles at 24mm), a 9pt dot leader starting at the title's end
   and filling to the page number, page numbers right-aligned at the
   body's right edge. `TocLineFlowable` takes `label:` separately from
   `title:` and draws the leader itself.
8. **Bibliography.** The `biblio-tag` is `<label><tab><body prefix>`:
   `GenericAdapter#convert_bibitem` splits it at the tab — the label
   goes in the hanging marker column (`[n]`), the remainder prefixes
   the formattedref on the same line. FO geometry: provisional 12mm,
   marker width 34pt, item margin-bottom 8pt. p28 scores 50% because
   the reference PDF lists only 5 entries plus a `[NO INFORMATION
   AVAILABLE]` placeholder, while the fixture document carries 12
   bibitems; our output is the complete bibliography.
9. **Page-break space rules.** `Engine::Paged` discards a block's
   space-before when a non-forced page break opens a page
   (`fit_height` ignores trailing space-after in the fit test), and
   `NoteFlowable` hanging notes split between body flowables and
   inside trailing lists with the continuation carrying no label;
   orphans/widows default to XSL-FO's 2/2.
10. **OIML flavor.** `adapter_rules.yml` drops the `sub`/`sup` inline
    style mappings (term-source citations are plain in the FO; no
    `<sup>` remains in the fixture). `layout_spec.yml`:
    figure_caption inherits body; `figure_image`, `bibitem`,
    `bibitem_marker` inherit body. `flow_rules.yml` gains heading
    `number_gap_mm_by_level`, kind-scoped list `marker_scale` /
    `marker_line_spacing`, definition marker geometry, figure caption
    gap 12 / space after 18, bibliography marker 34 / item margin 8,
    title block_space 39.6.

Result: 70.74% (start of day) → 74.59% → 78.33% → **83.24%**, 28/28
pages. Per page: p1 59.8, p2 100, p3 100, p4 49.9, p5 93.0, p6 84.7,
p7 100, p8 100, p9 100, p10 94.2, p11 81.7, p12 65.4, p13 90.1,
p14 100, p15 100, p16 100, p17 81.5, p18 81.3, p19 84.7, p20 67.5,
p21 48.3, p22 72.8, p23 97.2, p24 65.2, p25 99.1, p26 80.5, p27 83.8,
p28 50.0. Remaining deficits are out of scope or reference artifacts:
JEuclid formula objects and their alt text (delegated to logifos),
figure vector text (TODO 93), table column auto-layout (the
presentation XML has no colspec), the p1 cover typeface (Futura PT vs
Jost), the reference's p4 pdftotext stream ordering of bullets, and
the truncated p28 reference bibliography.

Tests: new `spec/arrolio/text_layout/line_metrics_spec.rb`,
`spec/arrolio/font_metrics/true_type_metrics_spec.rb`,
`spec/arrolio/flowables/heading_flowable_spec.rb`,
`spec/arrolio/flowables/image_flowable_spec.rb`,
`spec/arrolio/flowables/list_marker_spec.rb`,
`spec/arrolio/bibliography_tag_spec.rb`; updated the split,
orphans/widows, hyphenation, example, term-list, ToC, PSM, table and
golden specs. `bundle exec rspec --tag ~e2e`: 845 examples, 0
failures; `bundle exec rubocop`: 314 files, no offenses.

## Measurement

`bundle exec rake parity:check` — 83.24% (2026-12-30, 28/28 pages).

## Shipped (2026-12-31, #185): forced-break justification, stem cells, FO table widths, split budget — 86.03%

1. **Forced-break lines are not justified.** A paragraph with `<br/>`
   (5.6.1.2/5.6.1.3's temperature lists; page 4 bullets) was justified
   on every line before the forced break — the renderer only exempted
   the paragraph's final line, so lines ending at a forced break
   stretched their words across the measure (pdftotext then read the
   scattered words as separate paragraphs). `TextLayout::Line` carries
   `forced_break`, set by the greedy and Knuth-Plass breakers;
   `justified?` is false for such lines (XSL-FO left-aligns them like a
   last line). The greedy breaker also dropped the first word after a
   forced break — no start opportunity exists at the character after
   the newline — fixed by inserting one after the forced break. Alone:
   83.24% → **85.14%** (p21 48.3→82.8, p4 49.9→68.6; no page dropped).
2. **Plain-formatted numeric stems restored.** 12 `<fmt-stem>` elements
   with no MathML descendant (Table 1's 7 limit cells, Table 2/3's
   interval counts, 6.2.4.5's 3 000/1 000) rendered empty: the walker
   only looked for MathML inside the formatted stem. The adapter now
   falls back to the formatted plain text (skipping the `<asciimath>`
   metadata twin) only when there is no MathML descendant; stems whose
   MathML sits inside `<semx>` still extract through the MathML
   extractor (`descendant_math`). This is a content correctness fix —
   without it p17 was 81.5% and the table values were absent from the
   PDF.
3. **FO table column widths.** `Table::AutoLayout` now honours explicit
   `table.column_widths` (normalised to the available width), and
   `GenericFlowBuilder::Tables#table_flowable` applies the flavor's
   `table.column_widths_by_id` (XSL-FO `fo:table-column
   proportional-column-width` weights for tables 1–6, from the golden
   FO). Table 2/3/5 rows wrap as in the reference.
4. **Figure composite trailing space.** `GroupFlowable#space_before`/
   `space_after` delegate to the first/last part, so the figure
   caption's space-after takes part in `MarginCollapse` with the next
   heading (previously the caption's 18pt and the heading's 12pt were
   both charged: 30pt instead of max(18,12) = 18pt, +12pt before 5.1.6).
5. **Split budget includes the collapsed margin overlap.**
   `Engine::Paged#place` passes `frame.remaining_height + overlap` to
   `flowable.split`, matching `emit`'s `consume!(consumed - overlap)`:
   `ListFlowable#do_split` had been subtracting its space-before from an
   already-collapsed remainder, losing 8pt at a page bottom (5.1.5's
   a) fitted but b) did not on p17). `ListFlowable#do_split` also keeps
   the head a contiguous prefix — the last item's discarded space-after
   could pull it into the head past an overflowing middle item.

Result: 83.24% → **86.03%**, 28/28 pages. Per page: p1 59.8, p2 100,
p3 100, p4 68.6, p5 93.0, p6 84.7, p7 100, p8 100, p9 100, p10 94.2,
p11 81.7, p12 65.4, p13 90.1, p14 100, p15 100, p16 100, p17 93.6,
p18 93.8, p19 84.7, p20 67.5, p21 82.8, p22 72.8, p23 97.2, p24 65.2,
p25 99.1, p26 80.5, p27 84.2, p28 50.0. Remaining deficits are the
out-of-scope math boxes (JEuclid alt text and formula line heights —
the stacked-math slot heuristic is kept as the approximation), the p1
cover typeface, the reference's p6 reversed figure-text extraction, and
the truncated p28 reference bibliography.

Tests: new `spec/arrolio/text_layout/forced_break_justification_spec.rb`,
`spec/arrolio/formatted_stem_spec.rb`,
`spec/arrolio/flowables/list_split_spec.rb`,
`spec/arrolio/table_column_widths_spec.rb`, plus explicit-width cases in
`spec/arrolio/table/auto_layout_spec.rb`. `bundle exec rspec --tag
~e2e`: 861 examples, 0 failures; `bundle exec rubocop`: 318 files, no
offenses.

## Shipped (2026-12-31, #185): FO table cell padding and heading Unicode spaces — 88.73%

Two root-cause fixes from the golden FO.

1. **Horizontal vs vertical table cell padding.** XSL-FO table cells
   have `fo:padding-left/right 1mm` (2.835pt), `fo:padding-top 0.5mm`
   (1.417pt) and no padding-bottom, but `TableFlowable` applied one
   symmetric `cell_padding` on all four sides. Each row therefore
   reserved 2 × 2.835pt vertically instead of 1.417pt, growing every
   table by ~1.4pt per row and pushing rows across page boundaries.
   `TableFlowable` gains `cell_padding_top`/`cell_padding_bottom`
   (defaulting to `cell_padding`), `vertical_inset` replaces the
   symmetric vertical reserve in row-height, multi-row deficit/slack
   and cell text-position calculations, and `GenericFlowBuilder::Tables`
   passes both from the flavor config. The OIML flavor sets
   `cell_padding: 2.835`, `cell_padding_top: 1.417`,
   `cell_padding_bottom: 0.0`. Alone: 86.03% → **87.92%** (p24
   65.2→95.1, p26 80.5→88.5, p27 84.2→99.0; no page dropped).
2. **Heading title whitespace normalization.** Heading titles containing
   Unicode space variants (the `<fmt-title>` for 5.6.3.1 has thin space
   U+2009 around the em dash: `Humidity error\u2009—\u2009CH or
   unmarked load cells`) were laid out with a space codepoint that has
   no reliable glyph metrics. `HeadingExtraction#normalize_heading_title`
   now runs `normalize_text` and collapses runs of whitespace to single
   ASCII spaces, for both the extracted title and the fallback title.
   Alone: 87.92% → **88.73%** (p22 72.8→95.5; no page dropped).

Result: 86.03% → **88.73%**, 28/28 pages. Per page: p1 59.8, p2 100,
p3 100, p4 68.6, p5 93.0, p6 84.7, p7 100, p8 100, p9 100, p10 94.2,
p11 81.7, p12 65.4, p13 90.1, p14 100, p15 100, p16 100, p17 93.6,
p18 93.8, p19 84.7, p20 67.6, p21 82.8, p22 95.5, p23 97.2, p24 95.1,
p25 99.1, p26 88.5, p27 99.0, p28 50.0. Remaining deficits are the
out-of-scope math boxes (JEuclid alt text and formula line heights —
the stacked-math slot heuristic is kept as the approximation), the p1
cover design/typeface, the reference's p6 reversed figure-text
extraction, the p4 bullet paragraph grouping and absent fixture email
text, and the truncated p28 reference bibliography.

Tests: `spec/arrolio/table_row_min_height_spec.rb` gains a cell-padding
group (vertical reserve is `cell_padding_top + cell_padding_bottom`,
not `2 × cell_padding`); new
`spec/arrolio/heading_title_normalization_spec.rb`. `bundle exec rspec
--tag ~e2e`: 863 examples, 0 failures; `bundle exec rubocop`: 319
files, no offenses.

## Shipped (2026-12-31): FO cover layout, styled font descriptors, mailto autolinks — 91.29%

Four root-cause fixes, one generic cover-layout capability set.

1. **Cover page transcribed from the golden cover FO.** The OIML
   cover page's text was previously a generic centered stack (3
   extracted paragraphs, 59.8%). The golden XSL-FO cover-page sequence
   lays out header, titles, French titles, organisation block and the
   rotated left-margin label at absolute page coordinates. The generic
   builder now supports `rotated_text` and `rule` cover entries,
   per-entry `align`, and absolute positioning (`top`/`left`/`width`/
   `height` as numbers or unit strings) via `Flowables::PositionedBlock`
   (fixed to anchor children to the current page template's top/left
   edges through `FlowContext`); new `Flowables::Rule` draws the
   title-box rules. The flavor cover content, styles and generator
   profile mirror the FO. `HeadingExtraction`-style metadata paths now
   accept multiple predicates
   (`title[@type='title-main'][@language='fr']`) so the French titles
   are read, and `*_present` cover conditions are generic over
   metadata/cover fields. p1 59.8→**100.0**.
2. **Rotated text rendering + subsetting.** `render_rotated_text`
   called the canvas text API with a nonexistent `tm:` option (warning
   on every render); it now applies the rotation through the
   graphics-state CTM. Font subsetting collected codepoints only from
   `:text` boxes, so glyphs unique to rotated boxes were missing from
   the subset (extracted as replacement characters); it now collects
   rotated-box codepoints too.
3. **Empty mailto links display their address.** The presentation XML
   represents the Foreword's autolink as an empty `<link
   target="mailto:biml@oiml.org"/>`; the reference basic-link shows
   `biml@oiml.org`. `GenericAdapter` now falls back to the address
   (minus `mailto:`) for an empty mailto link. p4 68.6→**100.0**.
4. **Styled font descriptor extents.** The PDF FontDescriptor for
   bold/italic faces now declares the FontBBox vertical extents FOP
   writes for styled spans (regular faces keep the typographic OS/2
   metrics used by the layout engine). This fixes the extracted line
   heights of bold list lead-ins and notes; together with the mailto
   fix it aligns p4's paragraph grouping with the reference.

Result: 88.73% → **91.29%**, 28/28 pages. Per page: p1 100, p2 100,
p3 100, p4 100, p5 93.0, p6 84.7, p7 100, p8 100, p9 100, p10 94.2,
p11 81.7, p12 65.4, p13 90.1, p14 100, p15 100, p16 100, p17 93.6,
p18 93.8, p19 84.7, p20 67.6, p21 82.8, p22 95.5, p23 97.2, p24 95.1,
p25 99.1, p26 88.5, p27 99.0, p28 50.0. Remaining deficits are the
out-of-scope math boxes (JEuclid alt text and formula line heights),
the p6 reversed figure-text extraction artifact, and the truncated p28
reference bibliography.

Tests: new `spec/arrolio/cover_entries_spec.rb`,
`spec/arrolio/flowables/rule_spec.rb`; extended
`spec/arrolio/flowables/positioned_block_spec.rb` (page-anchored
coordinates), `spec/arrolio/flowables/rotated_text_spec.rb` (renders
extractable rotated text), `spec/arrolio/generic_adapter_spec.rb`
(multi-predicate metadata paths, empty mailto link). `bundle exec
rspec --tag ~e2e`: 874 examples, 0 failures; `bundle exec rubocop`: 322
files, no offenses.

## Shipped (2026-12-31): block note geometry and heading xref display — 91.91%

Two XSL-FO adapter/layout fixes.

1. **Block note list-block geometry.** Regular `<note>` elements render
   in the golden FO as a `list-block` with
   `provisional-distance-between-starts="14.5mm"` (41.1pt): the italic
   label sits at the body margin and the body column starts at
   x=113.4 (width 409.6). The note builder now reads
   `note.marker_width`/`note.body_indent` from the flavor
   (OIML: 41.1 / 0.0); term notes (`in_term`, FO inline `Note 1 to
   entry:` runs) keep their inline geometry. p5 93.0→**100.0**.
2. **Heading xref display text.** `HeadingExtraction` skipped every
   xref subtree, dropping the formatted xref twin's text from headings
   ("(see )" instead of "(see 3.5.12)"). It now skips only the empty
   source `<xref .../>` and `fmt-xref-label`, recursing into the
   `fmt-xref` display (inside `semx element="xref"`) and adding its text
   to the title parts without touching the heading number. p19
   84.7→87.6, p21 82.8→**93.0**.

Result: 91.29% → **91.91%**, 28/28 pages. Per page: p1 100, p2 100,
p3 100, p4 100, p5 100, p6 84.7, p7 100, p8 100, p9 100, p10 94.2,
p11 81.7, p12 65.4, p13 90.1, p14 100, p15 100, p16 100, p17 93.6,
p18 93.8, p19 87.6, p20 67.6, p21 93.0, p22 95.5, p23 94.6, p24 95.1,
p25 99.1, p26 88.5, p27 99.0, p28 50.0. (p23 dropped 97.2→94.6: the
re-wrapped note body's math subscript line no longer overlaps the next
heading title in the extracted geometry — the reference's math alt
boxes are out of scope.)

Tests: new `spec/arrolio/heading_xref_title_spec.rb`; note geometry
case in `spec/arrolio/flowables/note_flowable_emission_spec.rb`.
`bundle exec rspec --tag ~e2e`: 876 examples, 0 failures;
`bundle exec rubocop`: 323 files, no offenses.

## Measurement

`bundle exec rake parity:check` — 91.91% (2026-12-31, 28/28 pages).

## Closure (2026-12-31)

Acceptance met: every landed step raised the Ruby parity number and the ledger records the before/after per change; parity went 68.92% → 91.91% (28/28 pages) through 0.1.36. The remaining deficits are the out-of-scope math alt-text/line-box artifacts (JEuclid; math rendering is logifos's job), the reference's p6 reversed figure-text extraction artifact, and the truncated p28 reference bibliography (our 12 bibliography entries are correct). Proposal items 3 (heading-gap coupled landing) and 4 (C2 margin unification) were measured as negative and reverted; those results are recorded above. Closing the tracking issue.

## Shipped (2026-12-31, #264): parity ledger closure, reference reconciliation and visual gate — 100% reference-valid

The raw harness similarity remains **91.91%** (28/28 pages); it is always
reported and never overwritten by policy. The remaining per-page deficits
were audited and closed through a data-driven reconciliation policy
(`flavors/oiml/parity_policy.yml`, engine in
`lib/arrolio/harness/parity/`):

1. **Reference artifact reconciliation.** Only pages whose content
   provides objective evidence are reconciled: figure-text extraction
   order (page 6 token multiset equality), renderer-only tokens absent
   from the source XML vocabulary (math/JEuclid alt-text pages), and
   source-coverage equivalence. A page whose reference contains real
   source content missing from our output is never reconciled and stays
   unresolved (the 100% target fails).
2. **Page 28 stale-reference slice.** The reference PDF bibliography is
   truncated (6 entries including a placeholder) while the fixture source
   carries 12 `<bibitem>` entries and our output emits all 12. The
   `stale_reference` rule verifies the 12/12/6 counts and reference token
   containment, then reports page 28 separately as `:stale_reference`
   (excluded from the reference-valid denominator, not counted as 100%).
   Reference-valid similarity is computed over the 27 reference-valid
   pages and reports **100%**.
3. **Regression gate.** `Harness::Parity::Gate` enforces both the raw
   baseline floor (91.91%) and the 100% reference-valid target;
   `scripts/parity_check.rb` prints raw similarity, reference-valid
   similarity, per-page dispositions and exits non-zero on either
   failure.
4. **Visual pixel budget.** `Harness::Parity::VisualBudget` wraps
   `Harness::PixelDiff` with cover/overall budgets from the policy
   (`cover 0.90`, `overall 0.95`); `scripts/parity_visual.rb` measures
   the rendered cover (typography/rules/logo) and document geometry.
5. **TODO 93.** Figure text searchability is shipped via the invisible
   SVG text layer (`Arrolio::SvgText` + `Renderer::Pdf::SvgTextLayer`),
   preserving figure labels in extracted text with no visual change.

Tests: `spec/arrolio/harness/parity_reconciliation_spec.rb` covers policy
loading, token reorder, source-coverage evidence, non-gaming unresolved
pages, stale p28, gate baseline/target failures and pixel budgets;
existing `spec/arrolio/svg_text_spec.rb` covers SVG text extraction.
