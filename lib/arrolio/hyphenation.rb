# frozen_string_literal: true

module Arrolio
  # Dictionary hyphenation (Liang's algorithm over TeX patterns): the
  # pattern set a flavor supplies — configuration, no Ruby — and the
  # break positions it yields for a word (see Hyphenation::PatternSet).
  module Hyphenation
    autoload :PatternSet, 'arrolio/hyphenation/pattern_set'
  end
end
