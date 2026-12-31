# frozen_string_literal: true

module Arrolio
  module Typography
    # Han-Latin spacing (中西文間隔): inserts a quarter-em gap at
    # boundaries between Han/Kana/Hangul and Latin letters/digits.
    module Spacing
      DEFAULT_RATIO = 0.25

      module_function

      def han?(char)
        base = VerticalForms.base_char(char)
        return false if base.empty?

        cp = base.ord
        [0x2E80..0x9FFF, 0xAC00..0xD7AF, 0xF900..0xFAFF,
         0x20000..0x3FFFF].any? { |range| range.cover?(cp) }
      end

      def latin?(char)
        base = VerticalForms.base_char(char)
        base.match?(/\A[A-Za-z0-9\u00C0-\u024F\u0370-\u03FF\u0400-\u04FF]\z/)
      end

      def gap_needed?(left, right)
        (han?(left) && latin?(right)) || (latin?(left) && han?(right))
      end

      # Returns an array of gap widths (points) after each cluster; the
      # last entry is always 0.0.
      def gaps(text, font_size:, ratio: DEFAULT_RATIO)
        list = VerticalForms.clusters(text)
        amount = font_size.to_f * ratio.to_f
        list.each_with_index.map do |cluster, index|
          following = list[index + 1]
          following && gap_needed?(cluster, following) ? amount : 0.0
        end
      end

      # Expands a cluster advance list with Han-Latin gaps.
      def expand_advances(clusters, advances, font_size:, ratio: DEFAULT_RATIO)
        gaps(clusters.join, font_size: font_size, ratio: ratio)
          .each_with_index.map { |gap, index| advances[index].to_f + gap }
      end
    end
  end
end
