# frozen_string_literal: true

module Arrolio
  # Typography helpers for OpenType vertical features, CJK ruby/emphasis
  # annotations, punctuation, spacing, vertical bidi and page numbering.
  # Pure value logic: every table is frozen/shareable and every module
  # function is stateless, so the helpers are Ractor-safe.
  module Typography
    autoload :VerticalForms, 'arrolio/typography/vertical_forms'
    autoload :Spacing, 'arrolio/typography/spacing'
    autoload :Punctuation, 'arrolio/typography/punctuation'
    autoload :Ruby, 'arrolio/typography/ruby'
    autoload :Emphasis, 'arrolio/typography/emphasis'
    autoload :VerticalBidi, 'arrolio/typography/vertical_bidi'
    autoload :PageNumbers, 'arrolio/typography/page_numbers'
    autoload :VerticalMetrics, 'arrolio/typography/vertical_metrics'
    autoload :GlyphCoverage, 'arrolio/typography/glyph_coverage'
  end
end
