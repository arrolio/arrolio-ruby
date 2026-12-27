---
priority: P2
impact: medium
depends_on: [70, 79]
layer: text
status: done
est: 3d
---

## Problem

Long words at line boundaries get pushed to the next line, leaving the
previous line underfull. FOP uses TeX hyphenation patterns to break
words at valid hyphenation points. Our KP breaker has no hyphenation.

## Impact

Visible on paragraphs with long technical terms:
- "characteristics" → pushes to next line
- "classification" → underfull line before
- "metrological" → gap at line end

## Approach

1. **Choose a hyphenation gem.** Options:
   - `text-hyphen` — pure Ruby, TeX patgen patterns
   - `ruby-hyphen` — C extension, faster
   - Inline TeX pattern data file (no dependency)

2. **Integrate into ItemBuilder.** When a word exceeds remaining line
   width, emit `Box + Penalty(flagged=true)` at each valid hyphenation
   point. The KP breaker treats flagged penalties as valid break
   opportunities with a demerit.

3. **Language-aware patterns.** Use the document's `language` metadata
   to select the correct pattern file (en, fr, de, etc.).

4. **Minimum word length.** Don't hyphenate words shorter than 5 chars
   (TeX default).

## Done-When

- [x] Long words break at valid hyphenation points
- [x] Hyphen character (`-`) rendered at break point
- [x] Language selection from the flavor's pattern file
- [x] No overfull lines from hyphenation (the breaker charges the hyphen width)
- [x] Specs cover hyphenation edge cases

## Resolution (2026-12-28)

`Arrolio::Hyphenation::PatternSet` (Liang over TeX patterns, inline pattern
data in the flavor — no gem dependency), bound to `hyphenate: true` styles by
`Style::Registry`; `KnuthPlass::ItemBuilder` emits syllable boxes plus a
flagged penalty carrying the hyphen width, the breaker adds that width to
the line and appends the hyphen to the placed run. Specs:
`spec/arrolio/hyphenation_spec.rb`. The pattern file is named in
`layout_spec.yml` `hyphenation.patterns` (relative to the flavor directory).

## Measurement

Affects ~20-30 body paragraphs with long technical terms.
Last measured: 2026-08-08.
