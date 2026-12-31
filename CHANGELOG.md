# Changelog

All notable changes to the arrolio gem will be documented in this file.

## [Unreleased]

### Added — 2026-12-31 (SOTA: C2PA-style provenance and content credentials)

* **Provenance manifests** (#263): opt-in `provenance:` pipeline/renderer/CLI
  option embeds a deterministic signed JSON content-credentials manifest
  (`arrolio-provenance.json`, `/AF` relationship `/Data`) carrying
  issuer, explicit timestamp, actions, assertions (`c2pa.actions`,
  `c2pa.hash.data`, `arrolio.ingredients` with Content/LayoutSpec/PSM
  SHA-256 hashes), claims, manifest id and an OpenSSL RSA/EC/EdDSA
  signature with certificate.
* **Verification API/CLI**: `Arrolio::Provenance.verify`/`verify!`/
  `extract_manifest` and `exe/arrolio-provenance` (verify/extract) verify
  signatures and the PDF asset hash; missing/malformed manifests raise
  typed `ProvenanceError`, tampering returns an invalid result. Works
  with PDF/UA-2, WTPDF and PDF/A-4f claims without breaking conformance.

### Added — 2026-12-31 (SOTA: 100-page deterministic benchmark and cross-runtime goldens)

* **100-page benchmark rig** (#265): `Harness::Benchmark100` renders a
  deterministic 100-page representative document (headings, paragraphs,
  lists, tables) through layout + PDF with timing, peak RSS, SHA-256,
  byte-determinism assertion and configurable budgets; CLI
  `scripts/benchmark_100.rb` and committed baseline JSON support a CI
  performance regression gate.
* **Cross-runtime golden corpus** (#265): shared fixtures and corpus
  manifest for normal, vertical/RTL, cover-image, annotation/CHAM and
  IDML cases; Ruby reference renderer emits canonical PSM/PPS/PDF
  artifacts, `GoldenStore` pins committed artifacts + SHA-256 manifest,
  and `Comparison` provides byte-level runtime differential checks for
  Rust/Python/TS/WASM alignment. CLI `scripts/cross_runtime_goldens.rb`
  verifies or regenerates goldens deterministically.

### Added — 2026-12-31 (SOTA: parity reconciliation, visual budget and ledger closure)

* **Parity reconciliation** (#264): data-driven `Harness::Parity`
  (policy, reconciler, gate, visual budget) with
  `flavors/oiml/parity_policy.yml`; raw similarity (91.91%) and
  reference-valid similarity (100% over 27 reference-valid pages) are
  reported separately. Page 28's stale truncated reference bibliography
  is verified (12 source/ours entries vs 6 reference entries) and
  excluded explicitly as `:stale_reference`; unresolved pages keep their
  raw score so the target cannot be gamed. `scripts/parity_check.rb`
  gates raw baseline + reference-valid target; `scripts/parity_visual.rb`
  applies the cover/overall pixel budget through `Harness::PixelDiff`.
* **Ledger closure**: TODO 96 closed with the audit, TODO 93 figure text
  searchability confirmed shipped.


### Added — 2026-12-31 (SOTA 2027: full CSS Paged Media evaluator, #257)

* CSS cascade/computed values: custom properties + `var()` fallbacks, `calc()`, `!important`, global keywords, named/rgb/hsl colors and logical margin/padding mapping.
* `@page` selectors `:blank`, `:nth()`, named combinations and per-template page selectors; page columns and footnote areas.
* Running content: margin boxes with `string()`, `element()`, `counter(page/pages)`, `content`/`string-set`/counters/bookmarks and pseudo-element generated content.
* `@font-face` complete manifest (`faces` descriptors alongside families), `@supports` evaluation, `@media` handling, float/position/ruby/emphasis/table properties and PSM-valid output.

### Added — 2026-12-31 (SOTA 2027: full XSL-FO 1.1 front end, #258)

* Page-sequence masters (first/odd/even conditional references), sequence start state/force-page-count and starting-page metadata.
* Markers + retrieve-marker running content, generated page-number citations/last-page counters and leader use-content.
* Floats (`Flowables::FloatFlowable`), multi-column blocks (`Flowables::MultiColumnBlock`), table repeated columns/footer rows and ordered/bullet list classification.
* Expanded FO properties: relative font sizes, font-variant, padding, text-indent, widows/orphans, hyphenate, borders/backgrounds and writing/orientation properties.

### Added — 2026-12-31 (SOTA: IDML full codec)

* **Full IDML codec** (#259): `Frontend::Idml` now imports master spreads,
  sections, conditions, layers with conditions, colour swatches and
  gradients, object/table/cell style catalogs, complete paragraph and
  character typography (tracking, capitalization, strike-through,
  stroke colour, font weight/style), page items (Rectangle/Oval/Polygon/
  GraphicLine/Group/Image/TextFrame) with path geometry, transforms,
  fills/strokes and text-wrap preferences, tables with spans/cell
  styles/row heights, footnotes, anchored images, hyperlinks,
  bookmarks, cross-references, XML backing stories and annotations.
  Export is deterministic and round-trips Content::Document (sections,
  paragraphs, character spans, tables, images, footnotes, annotations,
  layers) and LayoutSpec through a minimal IDML package. Unsupported
  constructs and malformed packages emit typed ARO-IDML-* diagnostics.



### Added — 2026-12-31 (SOTA round: conformance, forms, signatures, index, shrink, columns, pixel diff, composer, presets)

* **Pure-Ruby conformance profiles** (#239): `ConfigDrivenPipeline.render`,
  `Renderer::Pdf#render` and `exe/arrolio2pdf --conformance` accept
  `pdfa4`, `pdfa4f`, `pdfa4e`, `pdfua2`, `wtpdf1r`, `wtpdf1a`: XMP
  identification (`pdfaid`, `pdfuaid`, `pdfd:conformsTo`), PDF 2.0
  version, sRGB OutputIntent, PDF/A-4f embedded file, `/Lang`,
  `/MarkInfo`, `/ViewerPreferences`, `/Tabs /S` and PDF/A print flags.
* **Real pixel diff** (#240): `Harness::PixelDiff` decodes PNGs in pure
  Ruby, compares pixels (with dimension mismatch penalty), reports
  per-page/overall similarity, writes diff PNGs, and ships
  `exe/arrolio-pixeldiff`.
* **Conformance validation framework** (#241): `Arrolio::Conformance`
  with frozen `Rule`/`Profile`/`TestAssertion`/`ValidationResult`/
  `Location`/`View`, named checks (no eval/send), built-in
  `layout_baseline`, `pdfa4`, `pdfua2` profiles, YAML `ProfileLoader`,
  `FeatureExtractor`, `AutoFixer`, and `exe/arrolio-conformance`.
* **Composer facade and style presets** (#242): working
  `Arrolio.compose(path_or_io) { |doc| ... }` with headings, rich
  paragraphs, tables, lists, images and page breaks; presets
  `:technical_report`, `:book`, `:article` via `Style::Presets.load`
  with deep-merge overrides.
* **Interactive AcroForm fields** (#243): `<form-field>` extraction into
  `Content::FormField` (text/checkbox/choice/radio/signature, options,
  checked state), `Content::Document#form_fields`, and renderer widgets
  with grouped radio fields.
* **Digital signatures** (#244): `signature:` / `signature_config:`
  PKCS#12 signing with detached PKCS#7, DocMDP certification levels,
  reason/location/name, and verifiable output via eikogram-pdf.
* **Back-of-book index** (#245): `<index-term>` markers, engine page
  recording (`FlowContext#index_entries`), alphabetical index section
  with see-also notes and dot leaders.
* **Shrink-to-fit containers** (#246): `Content::ShrinkToFit` /
  `Flowables::ShrinkToFitFlowable` scale overflowing content uniformly
  via `:scaled_group` renderer support, including split-to-remaining-height.
* **Multi-column regions** (#247): `columns` (`count`/`gap`/`width`/
  `rule`/`balance`) on page templates, `ColumnSet` integration, engine
  column flow + last-page balancing, and column-rule rendering.
* **Cover visual parity** (#252): `cover_content` accepts `image` entries
  (absolute `top`/`left`/`width`/`height` or flow) resolved through the
  asset resolver and emitted as `Flowables::PositionedImage` /
  `PlacedBox.image`; the OIML flavor ships `assets/oiml-logo.svg` at the
  reference FO geometry with title rules and the organisation separator
  at the measured positions. PNG image streams are now populated with
  decoded pixels (alpha flattened over white) instead of an empty stream,
  so rasterized SVG figures and logos render visibly.
* **Vertical writing and RTL** (#250): `writing_mode` (lr_tb/rl_tb/tb_rl/tb_lr)
  and text orientation parse on styles and page templates with logical
  margin edges; `rl_tb` right-aligns/reverses RTL runs, propagates to table
  cells and headers and emits rtl PSM runs; `tb_rl`/`tb_lr` vertical text
  flowables stack upright CJK, rotate Latin per `text_orientation`, map
  vertical punctuation, combine tate-chu-yoko digit pairs, snap to the
  character grid, enforce kinsoku column breaks and emit ttb PSM runs;
  classical CJK furniture (frame, column rules, fish-tail, running head,
  colophon) renders from page-template config.
* **Annotation lanes, CHAM and OCG layers** (#251): CHAM annotation text and
  inline markers compile into anchored document annotations;
  `Engine::AnnotationPlacer` places over, inline_after/annotation, margin
  (collision stacking), marks, side-line (straight/wavy), interlinear and
  marker lanes; PSM emits anchors and placed annotations; the renderer draws
  all lanes and maps annotation layers to PDF OCGs with default-off state.
* **CSS Paged Media and XSL-FO coverage** (#253): CSS compiles
  `@page` :first/:left/:right/named selectors, margin boxes to
  header/footer templates, `@font-face` to the font manifest, `@media print`
  unwrapping, and font-weight/style, box shorthands, text-indent,
  keep/page-break aliases, hyphenate, writing-mode, text orientation,
  text-combine-upright and normalized colors; FO compiles tables, lists,
  footnotes, external graphics, inline SVG, basic links, static content,
  page numbers/leaders and expanded style properties with typed diagnostics.
* **IDML codec** (#254): `Arrolio::Frontend::Idml` imports and exports
  pure-Ruby ZIP/deflate packages — designmap layers, styles, fonts, stories
  and spreads — with deterministic output, round-trip equivalence and
  ARO-IDML-* diagnostics for missing parts, unsupported constructs,
  unresolved refs and malformed XML.


### Fixed — 2026-12-31 (block note geometry, heading xref display)

OIML r060/1 parity: 91.29% → 91.91% (28/28 pages). p5 93.0% → 100.0%,
p19 84.7% → 87.6%, p21 82.8% → 93.0%.

* Block notes (`<note>`, not the inline `termnote` form) use the
  golden XSL-FO list-block geometry: `provisional-distance-between-starts
  14.5mm` (41.1pt) places the note body in its own column at x=113.4
  while the italic label sits at the body margin
  (`note.marker_width: 41.1`, `note.body_indent: 0`). Term notes keep
  their inline geometry.
* Heading titles include the formatted xref display text (`fmt-xref`
  inside the `semx element="xref"` twin) — e.g. "... (see 3.5.12)" —
  while the empty source `<xref .../>` twin and `fmt-xref-label`
  remain skipped, so the xref number is neither omitted nor duplicated.

### Fixed — 2026-12-31 (FO cover layout, styled font descriptors, mailto autolinks)

OIML r060/1 parity: 88.73% → 91.29% (28/28 pages). p1 59.8% → 100.0%,
p4 68.6% → 100.0%.

* The cover page is now laid out from the golden XSL-FO cover-page
  sequence with page-relative absolute entries. `cover_content` gains
  `rotated_text` and `rule` entry types, per-entry `align`, and
  absolute placement (`top`/`left`/`width`/`height`, numbers or
  `mm`/`cm`/`in`/`pt`/`px` strings) for entries carrying `top`/`left`;
  flowing entries keep working. Absolute entries render through
  `Flowables::PositionedBlock`, now anchored to the current page
  template's top-left edges via `FlowContext` (previously its placement
  used the flow cursor). New `Flowables::Rule` draws horizontal rules.
* `RotatedText` now renders correctly: `render_rotated_text` puts the
  rotation in the graphics-state CTM (the canvas text API has no `tm:`
  option), and font subsetting collects codepoints from rotated-text
  boxes as well as text boxes, so rotated glyphs extract intact. The
  OIML cover renders the vertical left-margin label with this.
* Generic metadata paths accept multiple attribute predicates
  (`title[@type='title-main'][@language='fr']`), `*_present` cover
  conditions test any metadata or cover field, and the OIML flavor
  exposes the French titles (`title_main_fr`, `title_part_fr`) for the
  bilingual cover.
* Empty mailto links (`<link target="mailto:..."/>`) display their
  address, matching the reference's basic-link text (p4 E-mail line).
* Embedded font descriptors declare the FontBBox vertical extents for
  styled faces (bold/italic), matching the taller line boxes FOP
  writes for bold/italic spans; regular faces keep the typographic
  OS/2 metrics the layout engine measures with.

### Fixed — 2026-12-31 (FO table cell padding, heading Unicode spaces)

OIML r060/1 parity: 86.03% → 88.73% (28/28 pages).

* `TableFlowable` distinguishes horizontal and vertical cell padding
  (`cell_padding_top`/`cell_padding_bottom`, defaulting to
  `cell_padding`). XSL-FO table cells have `padding-left/right 1mm`,
  `padding-top 0.5mm` and no `padding-bottom`, so the symmetric padding
  was over-reserving each row vertically and pushing rows onto later
  pages. The OIML flavor sets the FO values (`cell_padding: 2.835`,
  `cell_padding_top: 1.417`, `cell_padding_bottom: 0.0`). p24
  65.2% → 95.1%, p26 80.5% → 88.5%, p27 84.2% → 99.0%.
* `HeadingExtraction` normalizes heading titles with `normalize_text`,
  collapsing Unicode space variants (e.g. the thin spaces U+2009
  around an em dash in "Humidity error — CH or unmarked load cells")
  to single ASCII spaces; the substituted spaces had no reliable glyph
  metrics. p22 72.8% → 95.5%.

### Fixed — 2026-12-31 (forced-break justification, stem cells, table widths, split budget, #185)

OIML r060/1 parity: 83.24% → 86.03% (28/28 pages).

* Lines ended by a forced break (`<br/>`) are no longer justified:
  `TextLayout::Line` carries a `forced_break` flag set by the greedy and
  Knuth-Plass breakers, and `justified?` is false for such lines (XSL-FO
  left-aligns them like a paragraph's last line). The greedy breaker
  also no longer drops the first word after a forced break (it now
  inserts the continuation start opportunity after the newline).
  p21 48.3% → 82.8%, p4 49.9% → 68.6%.
* Formatted stems with no MathML copy (simple numeric stems, e.g. the
  table-1 limits 50 000 / 5 000 / 500 / 100 / 100 000 / 10 000 / 1 000,
  the table-2/3 interval counts, and the 6.2.4.5 values) rendered empty.
  `GenericAdapter` now falls back to the formatted plain text, skipping
  the `<asciimath>` metadata twin; formatted stems with a MathML
  descendant (wrapped in `<semx>`) still go through the MathML
  extractor (`descendant_math`).
* Explicit table column widths are honoured: `Table::AutoLayout`
  normalises a table's `column_widths` to the available width, and
  `GenericFlowBuilder` applies the flavor's `table.column_widths_by_id`
  weights (XSL-FO `fo:table-column proportional-column-width` values)
  per table id. The OIML flavor sets the weights for tables 1–6.
* `GroupFlowable` delegates `space_before`/`space_after` to its first and
  last part, so a figure's caption trailing space participates in the
  engine's margin collapse with the following heading (previously the
  caption space-after and the heading space-before were both charged).
* `Engine::Paged#place` passes the collapsed margin overlap in the split
  height budget (`remaining + overlap`), matching what `emit` consumes;
  `ListFlowable#do_split` keeps the head a contiguous prefix (the last
  item's discarded space-after can no longer pull it into the head past
  an overflowing item).

### Changed — 2026-12-30 (XSL-FO line-box layout model, #185)

OIML r060/1 parity: 74.59% → 83.24% (28/28 pages). Geometry is now
derived from the golden XSL-FO instead of approximated per region.

* Line boxes follow the XSL-FO/FOP model: baseline = half-leading +
  font ascender, half-leading = (line-height − (ascender − descender)) /
  2. `GlyphMeasurer#baseline_offset` exposes it; AFM `line_height` is
  font-size × line-spacing (the CSS/XSL convention); `TrueTypeMetrics`
  selects OS/2 typographic ascender/descender when sane (span ≤ em),
  else hhea, matching the PDF font descriptor (`Font::Embedder`).
* `TextLayout::LineMetrics` holds the run baseline-shift rules:
  superscript 30% of the line-height (FO `baseline-shift`), subscript
  25% of the base size plus the base glyph's ink depth (new
  `char_vertical_extent` outline lookup on `TrueTypeMetrics`), fraction
  numerator/denominator shifts. `Content::InlineRun` gains `math?`; the
  renderer and PSM emitter honor per-line ascents and per-run shifts.
* `TextFlowable` and the engine honor XSL-FO page-break space rules:
  a block's space-before is discarded at a non-forced page break, and
  `Flowable#fit_height` ignores trailing space-after when testing
  whether a flowable fits. Orphans/widows default to 2/2. Hanging
  `NoteFlowable`s split between body flowables and inside trailing
  lists, the continuation carrying no label.
* Figures: images are inline replaced elements (half-leading above,
  font descent + half-leading below); caption margin-top 12pt,
  body-size caption, 18pt after the caption (replaces the 24pt block
  gap and 10pt caption).
* Lists: marker typography follows the FO label blocks — bullets 60%
  (preface line-height), note-list bullets 90% at 140% line-height,
  ordered and definition labels 100%. `ListFlowable` takes
  `marker_scale` / `marker_line_spacing`; definition marker column
  28.6pt with 5.67pt indent. `Content::TermEntry` carries nested
  sub-terms (`children`) as term entries of their own.
* Headings: `HeadingFlowable` takes `number_gap` (FO number-block
  `padding-right`: 4mm H1/H3/H4, 3mm H2) rendered as a separate gap
  run; `TextLayout::KnuthPlass::Breaker` no longer merges distinct
  inline runs of identical style (group signature includes run index
  and `math?`), so the gap survives.
* ToC: `TocLineFlowable` draws the 12mm label column, level-2 indent,
  9pt dot leader from the title to the right-aligned page number;
  `TocBuilder` passes the label separately from the title.
* Bibliography: `GenericAdapter#convert_bibitem` splits the
  `biblio-tag` at its tab — label in the hanging marker column, the
  remainder prefixed to the formattedref text; marker width 34pt,
  item margin-bottom 8pt.
* OIML flavor: term-source sub/sup mappings dropped (plain in the FO);
  figure caption, figure image, bibitem and bibitem marker inherit the
  body style; heading number gaps, list marker scales, figure caption
  gap/space-after, bibliography geometry and title block spacing
  (39.6pt) set in the flavor YAML.

### Fixed — 2026-12-30 (term-definition lists, ordered markers, #185)

* A term definition's embedded lists are converted as lists: 3.4.2's
  alphabetical a)-f) list of load cell family criteria was flattened into
  plain paragraphs (markers dropped, items at the margin). Term definition
  blocks are now converted in document order (paragraphs and `ul`/`ol`/`dl`
  lists, descending through `semx` wrappers, nested `<term>` entries
  excluded); in-term lists use the term list geometry and spacing.
* Ordered list markers (`a)`, `b)`, `1.`) render at the style's font size —
  they were scaled to 60% (the bullet label's ratio); bullet markers stay at
  60%.
* Block-mode examples (`NoteFlowable`) can split between body paragraphs
  across pages; the label stays with the first paragraph and the remaining
  paragraphs carry over without repeating it.
  OIML r060/1 parity: 70.74% → 74.59% (28/28 pages).

### Changed — 2026-12-30 (pagination parity, #185)

* `Engine::Paged` reserves the FOP page-bottom footnote area (zone gap, the
  flavor's `header_footer.footnote_separator_gap` in mm, and the footnote
  body height) on the `Frame` when a page's first footnote marker is placed,
  so body content after the marker splits or moves as if the page were
  shorter. `TocBuilder` honours `rules['max_level']` (listed depth) and
  skips the ToC's own page entry. The OIML flavor sets `toc.max_level: 2`,
  `toc_entry line_spacing 1.6`, `toc_entry_sub` `margin_left 34` /
  `line_spacing 1.15`, and `header_footer.footnote_separator_gap: 16`.
  OIML r060/1 parity: 68.95% → 70.74% (28/28 pages). The keep-rule
  negative results (no widows/orphans enforcement; term entries are not
  atomic) are pinned by specs.

### Fixed — 2026-12-30 (Windows Ruby 4.1 support, #180)

* Windows Ruby 4.1 (RubyInstaller ucrt) is supported: the `lutaml` upper pin
  (`< 0.12.48`) is dropped now that lutaml 0.12.54+ ships Ruby 4.1-capable
  mingw-ucrt platform gems, the release workflow smoke-tests the Windows
  x64/ARM64 gems on Ruby 4.1, and the rake workflow runs the suite on Ruby
  4.1 windows-2025.

### Fixed — 2026-12-30 (greedy hyphenation, #217)

* `TextLayout::Greedy` now honours dictionary hyphenation on the default line
  breaking path. `BreakOpportunity` emits `:hyphen` opportunities at the run
  style's hyphenation positions; when a word overflows the remaining measure
  the greedy breaker ends the line at the latest fitting opportunity — a
  hyphenation point included — appends the hyphen glyph measured in the run's
  font, and completes the word on the next line. Words that fit are left
  intact, and `hyphenate: false`/nil behaves as before.

### Changed — 2026-12-29 (magnus 0.9.5)

* The native extension now builds against magnus 0.9.5 from crates.io, which
  carries the Ruby 4.1 Windows `rb_len_t` fix upstream. The local
  `[patch.crates-io]` override pointing at the vendored magnus 0.9.4 copy is
  removed; `Cargo.lock` moves magnus 0.9.4 → 0.9.5.

### Fixed — 2026-12-29 (mixed-font line width, #201)

* `TextLayout::BreakOpportunity` measured every character with the
  paragraph's first-run font and font size, so a line mixing fonts (bold,
  italic, monospace inline runs) reported a `size.width` narrower than
  its placed runs (173.844 vs 185.603 pt on the layout golden). Each
  character is now measured with its own run's font name and scaled font
  size, matching `InlineRun#width` and the Knuth-Plass item builder. The
  layout golden is regenerated with the corrected width and passes the
  layout invariants with no exclusions.

### Added — 2026-12-28 (first-page template, CSS `@page :first`)

* `layout_spec.yml` `first_page_template:` — a page template used on page 1
  only. `LayoutSpec#page_template_selector` carries it (`first_template`,
  `first?`), `PageTemplateSelector#name_for(1)` returns it ahead of the odd
  template, and `LayoutSpec#first_page_template?` reports whether one is
  configured. The loader reads the key and an unknown template name raises
  `LayoutSpecError` (spec_field `:first_page_template`).

### Added — 2026-12-28 (stacked MathML layout, TODO 90)

* `<mfrac>` renders stacked: numerator raised 0.55em, denominator lowered
  0.35em, the narrower part centred on the wider one and a fraction bar at
  the union extent. `<msqrt>` / `<mroot>` render a radical sign (drawn as
  three strokes — the standard 14 fonts have no U+221A) with the radicand
  under a vinculum and the root index as a superscript. A fraction line takes
  the taller math slot. Runs carry the structure: `InlineRun#fraction_part`,
  `#overline`, `#radical`; `TextLayout::FractionStacking` (greedy and
  Knuth-Plass) folds the denominator over the numerator; the PSM text run
  offsets and font size carry the stacking.
* `MathML::InlineRunExtractor` walks children in document order (the mml
  node's `element_order` interleaved with its typed collections): a fraction
  whose numerator is an `mrow` used to come out with the denominator first.
* Fixed the greedy breaker dropping `baseline_shift`, `font_size_scale` and
  `href` when slicing runs — sub/superscripts rendered flat and links were
  lost whenever a run was split on the default path.

### Added — 2026-12-28 (dictionary hyphenation, TODO 88)

* `Arrolio::Hyphenation::PatternSet`: Liang's algorithm over TeX patterns
  parsed from a flavor-provided pattern file (`\patterns{...}`,
  `\hyphenation{...}` exceptions, `\hyphenmin{left}{right}`),
  `#positions(word)` → break offsets, plain words only, minimum word length
  and left/right minima enforced. The pattern set is deep-frozen and
  shareable.
* `layout_spec.yml` `hyphenation: { patterns:, left:, right:,
  min_word_length: }` (the pattern file is resolved relative to the flavor
  directory by `ConfigDrivenPipeline`); styles opt in with `hyphenate: true`
  and are bound to the pattern set by `Style::Registry`.
* `KnuthPlass::ItemBuilder` emits a box per syllable and a flagged penalty
  whose width is the hyphen; the breaker charges the hyphen width to a line
  that breaks there (`compute_line_width` + `hyphen_width_at`) and appends
  the hyphen to the placed run, and the width prefix sums no longer count
  penalty widths. Fixed the overfull-forced-break test, which ran after the
  infinite-ratio clamp and so never fired for a line with no glue to shrink
  (a lone long word looked perfect, so a hyphenated break never won).

### Added — 2026-12-28 (odd/even page templates, TODO 87)

* `layout_spec.yml` accepts `odd_page_template` / `even_page_template`
  beside `default_page_template`; `LayoutSpec#page_template_for(page_number)`
  (through `LayoutSpec::PageTemplateSelector`, now actually wired) selects
  by parity and `Engine::Paged` opens every page on the selected template,
  so odd and even pages can carry different margins and regions. Names not
  in `page_templates` raise `LayoutSpecError` (`spec_field: :page_templates`).
* `page_sequences[].start_on: odd|even` in `flow_rules.yml` (XSL-FO
  `force-page-count`): `Flowables::PageSequenceStart#start_on` makes the
  engine insert blank pages — no header, footer or title — until the
  sequence's first page has the requested parity.
* Every `LayoutSpecError` raise in `LayoutSpec`/`Loader` now goes through
  `LayoutSpecError.new(message, spec_field:)`: the former
  `raise LayoutSpecError, message, spec_field:` form passed the keyword as
  the backtrace and surfaced as a `TypeError` instead of the typed error.

### Added — 2026-12-28 (figure text searchability, TODO 93)

* SVG figures are still rasterized for visual fidelity, but the renderer
  now draws an invisible text layer (PDF text render mode 3) over every SVG
  image: `Arrolio::SvgText` extracts the `<text>`/`<tspan>` elements with
  their positions, inherited font sizes and accumulated
  translate/scale/matrix/rotate transforms, and `Renderer::Pdf` maps them
  from the viewBox onto the placed image rect. Figure labels are therefore
  selectable and extractable: on the OIML r060/1 render `pdftotext` gains
  +1,809 characters (56,025 → 57,834). Raster images are untouched.

### Added — 2026-12-28 (layout invariants checker)

* `Arrolio::Invariants.check(psm)` / `.check!` over a PSM `layout.json` Hash
  or the typed `Psm::LayoutDocument`: `page_geometry`, `sequential_pages`,
  `unique_ids`, `region_inside_page`, `item_inside_region`,
  `item_inside_page`, `line_inside_block`, `runs_inside_line`,
  `no_overlapping_items`, `children_inside_group`; each violation carries
  its rule, page and node id. `scripts/invariants_check.rb` and
  `rake layout:invariants LAYOUT=layout.json` (or `INPUT=xml FLAVOR=dir`) run
  it from the shell. It found the mixed-font line width mismatch tracked in
  #201 on the committed golden.
### Added — 2026-12-28 (live preview server)

* `Arrolio::Serve::Server` (`exe/arrolio-serve <input.xml> <flavor_dir>`):
  renders the document through the current Context's pipeline, watches the
  input and every file under the flavor directory, re-renders on change and
  tells the viewer over SSE. Routes: `/` (SVG pages drawn from the PSM
  `layout.json` with an overlay of region/block/line boxes carrying the PSM
  node ids; click a box or a run to inspect the node), `/pdf`,
  `/layout.json`, `/diagnostics.json`, `/svg/<n>.svg`, `/asset?src=`
  (images inside the input/flavor directories only), `/events`, `/health`.
  A failed render is reported on every route as a 500 with the error text
  instead of taking the server down.

### Changed — 2026-12-27 (per-Ractor pipeline cache)

* `Arrolio::Context#pipeline_for(flavor_dir, ...)` caches the parsed
  `ConfigDrivenPipeline` (flavor YAML, LayoutSpec, resolved fonts) on the
  Ractor's Context, keyed by the expanded flavor directory and the pipeline
  options. `Arrolio::Parallel.pipeline_render` uses it, so a pooled worker
  reuses its pipeline across the jobs of a fan-out instead of rebuilding it
  for every document. CONTEXT information: never shared across Ractors; a
  fresh Context starts empty.

### Added — 2026-12-27 (parallel benchmark script)

* `scripts/parallel_benchmark.rb` / `rake benchmark:parallel`: runs the
  native `render_pdfs` and the pure-Ruby `pipeline_pdfs` over N sample
  documents at 1/4/8 workers (plus the one-shot `map` fan-out at 4 workers)
  and prints a JSON report — environment, the one-time font-index build,
  median/best seconds and docs/s per path, and output identity across
  worker counts. `N`, `RUNS` and `BENCHMARK_JSON` come from the environment.

### Changed — 2026-12-27 (RubyGems sigstore attestations)

* The release publish job runs on Ruby 4.1 (RubyGems 4.x) with `sigstore-cli`
  installed: `gem push` on GitHub Actions against rubygems.org signs a
  sigstore attestation bundle per gem and uploads it with the push, so a
  downloaded gem can be checked against the workflow that built it. If
  signing fails RubyGems warns and pushes without the attestation.
* `.github/scripts/sigstore_json_compat.rb` (loaded through `RUBYOPT` for the
  push step only): protobug 0.2.0 (sigstore-ruby 0.3.0) calls `JSON.parse`
  with `allow_blank:`/`create_additions:`/`allow_infinity:` and
  `JSON.generate` with `allow_infinity: true` — keywords json 3.x removed.
  Without the shim the signing step fails with `unknown keywords` and gems
  are pushed unattested (0.1.19: parse; 0.1.20: generate at Rekor
  submission).

### Added — 2026-12-27 (persistent worker pool for Arrolio::Parallel)

* On Ruby 4.0+ (where `Ractor::Port` exists), `Arrolio::Parallel.render`,
  `render_pdfs` and `layout_jsons` run on a bounded pool of persistent
  worker Ractors: every worker owns the inbox Port it receives from, main
  dispatches the next job to whichever worker just reported a result, and
  the worker's `Arrolio::Context` stays warm across jobs. Input order,
  `WorkerError` (index + cause) and byte-identical output are unchanged;
  `map` keeps one Ractor per job (a user block cannot be looped under
  Ractor isolation) and Ruby 3.4 keeps the one-shot `Ractor.select` path.
* `Arrolio::Parallel.pipeline_pdfs` / `pipeline_layouts` render documents
  through the pure-Ruby pipeline on the same pool (sequentially with
  `workers: 1`, one-shot Ractors on 3.4) and publish the shared system font
  index on the main Ractor first — without it a worker rescans the fonts
  itself and the concurrent Fontisan scan collapses. `pipeline_render` is
  the single-document helper.
* Measured (Ruby 4.0.7, 10-core arm64, 200 sample documents, median of 5):
  native `render_pdfs` 617 → 1,827 docs/s at 4 workers → 2,416 at 8;
  pure-Ruby `pipeline_pdfs` 52 → 94 docs/s at 4 workers, 1.5× faster than
  the one-shot `map` fan-out (3.20 s → 2.13 s). Output byte-identical
  across worker counts.

### Changed — 2026-12-26 (rake-compiler-dock 1.13.0 dock images; fontisan 0.4.67)

* The Ruby 4.1 native payloads are cross-built on the rake-compiler-dock
  1.13.0 stable base (released 2026-12-26): the `rb-sys-dock-image` action
  builds oxidize-rb/rb-sys's docker/ Dockerfiles at a pinned commit on the
  official `ghcr.io/rake-compiler/rake-compiler-dock-image:1.13.0-mri-<platform>`
  bases and exports RCD_IMAGE; the `ghcr.io/arrolio/ruby-dock` overlay
  (`dock-image.yml`, `.github/dock`) is dropped. The 1.13.0 images carry
  the Ruby 4.1.0 final cross-rubies (ABI 8) and the upstream osxcross
  shebang fix (rake-compiler-dock#223).
* `fontisan >= 0.4.67`: Fontisan is worker-safe on Ruby 4.1
  (fontist/fontisan#485 — no more `class_eval` in
  `BinData::BasePrimitive#method_missing` in a worker); the two
  Fontisan-in-a-worker specs are ungated on Ruby 4.1.
* The lutaml pin stays (`>= 0.12.44, < 0.12.48`): 0.12.49 restored the Ruby
  4.1 platform gems for Linux/macOS only — its `x64/aarch64-mingw-ucrt`
  gems are still capped `< 4.1.dev` until magnus carries the 64-bit
  `rb_len_t` — while 0.12.47 is `< 4.2.dev` on every platform.

### Changed — 2026-12-26 (nokogiri removed; Ruby 4.1.0 final payload)

* `scripts/xsl_to_config.rb` parses the XSL stylesheet through
  `Moxml.parse(..., adapter: :leptris)` instead of Nokogiri; the generated
  `layout_spec.yml` / `adapter_rules.yml` / `flow_rules.yml` are
  byte-identical to the Nokogiri output on the OIML stylesheet.
  `nokogiri` is dropped as a dependency; `moxml >= 0.6.72` and
  `leptris >= 1.10.12.0` are direct dependencies. (nokogiri 1.19.8 caps at
  Ruby `< 4.1.dev`, so this was the last arrolio-owned 4.1 install
  blocker.)
* The Ruby 4.1 payload is now cross-built from the released Ruby 4.1.0
  (`ghcr.io/arrolio/ruby-dock:<platform>-4.1.0`), no longer from
  4.1.0-preview2: `ruby/setup-ruby` v1.350.0 installs 4.1.0 final in CI,
  so the 4.1 smoke jobs and the rake matrix run the real 4.1.0. The dock
  overlay stays until rake-compiler-dock ships a stable 1.13.0 with
  Ruby 4.1.0 (rake-compiler-dock#222, PR #226); the workflow comments
  carry that tracker.
* `lutaml >= 0.12.44, < 0.12.48` is pinned: lutaml 0.12.48 (2026-12-26)
  regressed its platform gems to Ruby `< 4.1.dev` (0.12.47 allows
  `< 4.2.dev`), which pushes Ruby 4.1 installs onto a source build that
  fails (lutaml/lutaml#1957). The constraint goes away once lutaml ships
  4.1-capable platform gems again.

### Changed — 2026-12-25 (deterministic output, shareable Content::Document, Ruby 4.1.0, fontisan 0.4.66)

* The XMP packet carries `xmp:CreateDate`/`xmp:ModifyDate` only when the
  metadata provides `created_at`/`modified_at`. The renderer used to stamp
  the current time on every render, so two renders of the same document
  differed byte-wise; the pure-Ruby pipeline is now deterministic and a
  worker Ractor's PDF is byte-identical to the main Ractor's.
* `Content::Document` is deep-frozen and Ractor-shareable by construction
  (`Ractor.make_shareable(self)` in the constructor). `ConfigDrivenPipeline#parse`
  returns that Document; `#render`/`#layout_psm` accept it in place of XML,
  so the main Ractor parses once and every worker lays out the same shared
  document.
* Floors: `fontisan >= 0.4.66` (0.4.65 removed the per-object prototype
  clone — single-threaded font scanning 11 s → 4 s, 50 concurrent font
  loads 3.5 s → 0.7 s). Concurrent Fontisan parsing still collapses on
  `BinData::Struct`'s per-instance singleton methods (fontist/fontisan#484);
  the shared system font index neutralises it for the scan path.
* **Ruby 4.1.0 final**: the suite passes on 4.1.0 final (the pure-Ruby
  pipeline in workers, `Arrolio::Parallel` and the Fontist resolver
  included); the two Fontisan-in-a-worker examples are gated on 4.1 pending
  fontist/fontisan#485 (Ruby 4.1 forbids the lazy `class_eval` BinData
  performs on a main-Ractor class). Dock images for the released Ruby 4.1.0
  are built (`ghcr.io/arrolio/ruby-dock:<platform>-4.1.0`; the cross-build
  patches apply unchanged plus a musl `file.c` stdint patch), but the 4.1
  payload keeps the 4.1.0-preview2 cross-ruby until `ruby/setup-ruby` can
  install 4.1.0 in CI: a final-built binary does not load on preview2, while
  the preview2-built payload loads and passes the installed-gem smoke on
  4.1.0 final.

### Changed — 2026-12-25 (Ractor-safe dependency floors; eikogram-pdf)

* All floors raised to the versions that made the pure-Ruby pipeline
  worker-safe: `required_ruby_version >= 3.4.0`; `pdfrb` is replaced by its
  successor `eikogram-pdf` (`Eikogram::Pdf`, `~> 0.8, >= 0.8.15`, Context
  architecture); `fontisan >= 0.4.64`, `fontist ~> 3.0`, `mml >= 2.4.20`
  (lutaml 0.12 / moxml 0.6 underneath), `parsanol >= 1.8.21.2`,
  `nokogiri ~> 1.19`, `rb_sys ~> 0.9.130`, `rexml >= 3.4.5`.
* The renderer's main-Ractor guards are gone: `ConfigDrivenPipeline.render`
  (REXML adapter, Eikogram renderer, Fontisan metrics and embedding, Mml
  MathML) now runs inside a worker Ractor and produces byte-identical
  output to the main Ractor, so `Arrolio::Parallel.map` can fan the
  pure-Ruby pipeline out too. Only the registration APIs
  (`Global.register`/`reset!`, `Flavor::Registry.register`/`reset!`) stay
  main-Ractor only.
* `Font::Resolver`'s Fontist step now calls the real Fontist 3 API
  (`Fontist::SystemFont.find`, a read-only lookup of installed fonts — the
  previous code called a `Fontist.manifest` API that never existed and was
  silently swallowed). A worker resolves fonts once the application ran
  `Fontist.publish_ractor_state!` in the main Ractor; without it the lookup
  raises `Arrolio::RactorContractError` instead of resolving nothing.
  Font installation is the application's boot phase, never a render-time
  side effect.
* `Renderer::Pdf` no longer writes page-level `/Resources`: eikogram-pdf
  attaches fonts and images to the page-tree root and pages inherit them;
  the pdfrb-era page-level dict shadowed the inherited fonts (text was
  unextractable). Embedded fonts attach through the same
  `Document::Pages#attach_resource`.
* Cross-gem payloads cover Ruby 3.4/4.0/4.1 only (`RUBY_CC_VERSION
  4.1.0:4.0.7:3.4.11`); the `stable-ruby-versions` matrix is
  `[3.4, 4.0, 4.1]`.

### Added — 2026-12-25 (parallel fan-out over Ractors)

* `Arrolio::Parallel` (`lib/arrolio/parallel.rb`): `render`, `render_pdfs`
  and `layout_jsons` run one `Arrolio::Native` engine method over many
  documents, and `map` runs a self-contained block over any items, on up to
  `workers:` Ractors (default: one per processor). Each job owns a fresh
  `Arrolio::Context` while read-only content is shared; results come back in
  input order; a failing job raises `Arrolio::Parallel::WorkerError` with the
  job `index` and the worker's exception as `cause`. Without Ractors
  (JRuby, TruffleRuby, Windows) or with `workers: 1` the jobs run
  sequentially.

### Changed — 2026-12-19 (PSM/PPS model languages parse through PARG)

* `Arrolio::ModelLanguage::Parser` now parses through the sealed PARG
  grammar artifact (`data/arrolio/arrolio-model.json`, compiled from
  `data/arrolio/arrolio-model.parg`) with the `parsanol` gem; the
  hand-written lexer and recursive-descent parser are removed. Parse
  failures raise `Arrolio::LanguageError` with line and column from the
  PARG diagnostic. The `parsanol` runtime dependency is added.

### Added — 2026-12-19 (M3 — layout.json golden suite)

* `scripts/layout_golden.rb` and `rake layout:golden`: build a small
  deterministic PSM golden from a fixed LayoutSpec (heading, inline
  runs, footnote, second text page, manual rect/line/image page),
  validate it and its first lowered PPS page against the schemas, and
  diff them against `spec/fixtures/golden/layout.json` and
  `page-1.pps.json` with `Harness::LayoutJsonDiff` (`GENERATE=1`
  rewrites the goldens).
* `spec/arrolio/harness/layout_golden_spec.rb` covers schema validity,
  zero-difference re-emission, and exact canonical golden bytes.

### Added — 2026-12-19 (M3 — PSM and PPS model languages)

* `Arrolio::Psm::Language` and `Arrolio::Pps::Language` textual model
  languages: `parse` returns the typed model, `print` emits canonical,
  deterministic source (shared grammar in `Arrolio::ModelLanguage`).
  Supports comments, JSON string escapes, constructor calls (`rect`,
  `point`, `size`, `grid`, `range`, path commands) and typed forms;
  unknown fields, forms, constructors and malformed syntax raise
  `Arrolio::LanguageError`.
* Round-trip specs for the minimal JSON fixtures, canonical printing,
  comments, error cases, and the full OIML r060/1 PSM emitted by
  `ConfigDrivenPipeline.layout_psm`.

### Added — 2026-12-19 (M3 groundwork — Content annotations and CHAM entries)

* `Arrolio::Content::Annotation` value object (id, target, open-registry
  kind, params, headword, payload, value, layer, order, display_order,
  contributor) and `Content::Document#annotations` /
  `#annotation_layers`, with ContentError validation.
* `Arrolio::Frontend::Cham.parse_annotations` parses CHAM annotation
  entries (`target kind key=value... [headword][value]`) into
  `Content::Annotation` values; malformed lines emit `ARO-CONTENT-001`
  diagnostics instead of being dropped.
* `Arrolio::Frontend::Cham.parse_inline_markers` strips CHAM `{N}`/`{/N}`
  markers and returns half-open character-offset ranges on the clean
  text (overlapping and enclosed ranges supported); duplicate ids emit
  `ARO-CONTENT-002`, unmatched/unclosed markers emit `ARO-CONTENT-001`.

### Added — 2026-12-19 (M2 — CSS Paged Media front end, first slice)

* `Arrolio::Frontend::Css` compiler: `@page` rules (size, margins,
  named page selectors) compile into a `LayoutSpec`; style rules
  (`font-family`, `font-size`, `color`, `text-align`, margins,
  `line-height`, `break-before/after`, `text-decoration`) compile into
  layout styles.
* Loss ledger: unsupported properties → `ARO-CSS-001`, at-rules →
  `ARO-CSS-002`, selectors → `ARO-CSS-003`.

### Added — 2026-12-19 (M2 — XSL-FO 1.1 front end, first slice)

* `Arrolio::Frontend::Fo` compiler: `fo:simple-page-master` (page size,
  margins, region extents/body margins) compiles into a `LayoutSpec`;
  `fo:block`/`fo:inline` (font, size, align, colour, spacing, indents,
  line-height, keep/break) compile into styled flowables that feed
  `Engine::Paged` and emit a schema-valid PSM.
* Loss ledger: unsupported elements → `ARO-FO-001`, unsupported
  properties → `ARO-FO-002`, `fox:*`/`axf:*` vendor extensions →
  `ARO-FO-003`, each with the element path in `source`.

### Added — 2026-12-19 (M1 — typed PSM)

* `Arrolio::Psm` typed layout model (LayoutDocument → pages → regions →
  boxes → lines → text runs, streams/fragments, structure tree, anchors,
  placed annotations), `Arrolio::Psm::Serializer` (canonical `layout.json`)
  and `Arrolio::Psm::Emitter`.
* `Engine::Paged#to_psm` and `ConfigDrivenPipeline.layout_psm` emit the PSM;
  engine geometry is converted to canonical top-left points.
* `rake layout:emit` writes and schema-validates the OIML r060/1
  `layout.json` (28 pages, 1013 boxes, 310 content anchors).
* Text flowables carry their content node ids into the PSM anchors
  (headings and paragraphs); `LayoutSpec` page templates accept
  `character_grid`, emitted on the PSM page.
* Diagnostic code `ARO-PSM-003` (unsupported placed box kind).
* `Arrolio::Pps` typed rendering model and `Arrolio::Pps::Lowering` — pure
  PSM → PPS lowering (marked content, glyph text runs, draw ops, font and
  image resources), `Arrolio::Pps::Serializer` emitting schema-valid
  `arrolio.pps` JSON. `rake layout:emit` validates the lowered OIML
  r060/1 pages (28 pages, 3460 ops).
* PSM structure tree now carries one `StructNode` per text block (`P`),
  footnote text block (`Note`) and image (`Figure`) with a box ref, instead
  of a flat box-ref list.
* Footnote layout is shared between the PDF renderer and the PSM emitter
  (`Flowables::FootnoteMarkerFlowable.laid_out`); the PSM carries a
  `footnote` page region, a `stream-footnote` stream, `PlacedAnnotation`
  entries per footnote and `Anchor` entries (`kind: annotation`).
* `LayoutSpec` loads `annotation_lanes` as typed `LaneSpec` values (lane,
  size_ratio, gap, orientation, collision, allow_break) and `layers` as
  typed `Layer` values; `LayoutSpec#lane_for(kind)` resolves the lane for
  an annotation kind.

### Added — 2026-12-19 (M0 — model schemas)

* JSON Schemas (Draft 2020-12) for Content, LayoutSpec, PSM, PPS and
  diagnostics (`schemas/*.schema.json`), with valid/invalid fixtures.
* Shared diagnostic code registry (`schemas/diagnostic-codes.json`) and
  `Arrolio::Diagnostics` loader.
* Open annotation kind registry (`schemas/annotation-kinds.json`).
* Golden `layout.json` diff harness (`Arrolio::Harness::LayoutJsonDiff`,
  `scripts/layout_json_diff.rb`, `rake layout:diff`).
* Development dependency: `json_schemer` (schema validation only; no
  runtime dependency added to the gemspec).

### Added — 2026-12-20 (precompiled native gems: arrolio_native, cross-gem, release)

* `ext/arrolio_native`: magnus/rb-sys extension crate wrapping the
  `arrolio-rs` engine (`Arrolio::Native` module functions); `extconf.rb`
  emits a no-op Makefile on non-CRuby engines or with `ARROLIO_PURE_RUBY=1`
  so the ruby-platform gem always installs.
* `lib/arrolio/native.rb`: lazy `Arrolio::Native` loader and typed Ruby
  API — `Arrolio::Native::Flavor` (`.new`, `.load(directory)`),
  `Arrolio::Native::Metadata`, explicit keyword arguments on every entry
  point (`layout_json`, `pps_json`, `diagnostics_json`, `content_json`,
  `render_pdf`, `render_svg_pages`, `render_html`, `render_epub`,
  `validate_json`, `detect_dialect`, `format_model_language`) with no
  options hashes or hash-key lookups; a flavor directory (String or
  Pathname) is accepted in place of a Flavor object. The pure-Ruby backend
  remains the reference oracle.
* `Arrolio::Native::Pipeline` binds a flavor and keyword options once for
  reuse across documents, alongside `spec/arrolio/native_spec.rb`.
* `arrolio.gemspec`: `extensions` + `rb_sys` dependency; `rakelib/compile.rake`
  (`RbSys::ExtensionTask`), `gem:native:any` / `gem:platform:any` tasks.
* `.github/workflows/gem-build.yml` and `release.yml` (adapted from
  parsanol-ruby): `oxidize-rb/cross-gem` matrix for Ruby 3.2–4.0 across
  linux x86_64/aarch64 (glibc+musl), darwin arm64/x86_64 and mingw ucrt
  x64/arm64 with a `pre-script` that builds static libleptris
  (`.github/scripts/build-libleptris-static.sh`), the lib-only
  `x64-mingw32` stub, per-platform installed-gem smoke tests, and the
  trusted-publishing release job.
* `build_mingw32_stub.rb`, `.github/scripts/test_installed_gem.rb` and
  fixtures.

### Added — 2026-08-01 (initial scaffold)

* Project skeleton: gemspec, Gemfile, Rakefile, README.adoc, LICENSE,
  `.rspec`, `.gitignore`.
* `Arrolio::VERSION` (`0.1.0.alpha1`).
* `Arrolio::Error` base + typed subclasses (`LayoutError`,
  `RenderError`, `ContentError`, `LayoutSpecError`).
* Top-level autoload tree declaring the module structure: `Content`,
  `LayoutSpec`, `Engine`, `Output`, `Renderer`, `Style`,
  `FontMetrics`, `TextLayout`, `Flowables`, `Table`, `List`, `SVG`,
  `FieldRun`, `Composer`. Subclass implementations land in follow-up
  commits as code is ported from `Pdfrb::Layout::*`.
