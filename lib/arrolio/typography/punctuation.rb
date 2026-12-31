# frozen_string_literal: true

module Arrolio
  module Typography
    # East Asian punctuation handling: punctuation compression
    # (標點擠壓), hanging punctuation (ぶら下げ) and line-end
    # compression. All decisions are pure lookups against frozen
    # punctuation classes.
    module Punctuation
      CLOSING = Ractor.make_shareable('。、，．：；？！）〕］｝」』】〉》｠ー…'.chars)
      OPENING = Ractor.make_shareable('（〔［｛「『【〈《｟'.chars)
      COMPRESSIBLE = Ractor.make_shareable(
        '。、，．：；？！（）〔〕［］｛｝「」『』【】〈〉《》'.chars
      )
      HANGING = Ractor.make_shareable('。、，．：；？！）〕］｝」』】〉》'.chars)

      module_function

      def closing?(char)
        CLOSING.include?(VerticalForms.base_char(char))
      end

      def opening?(char)
        OPENING.include?(VerticalForms.base_char(char))
      end

      def compressible?(char)
        COMPRESSIBLE.include?(VerticalForms.base_char(char))
      end

      def hanging?(char)
        HANGING.include?(VerticalForms.base_char(char))
      end

      # Returns the advance multiplier for a character under the
      # configured compression mode (:none, :normal, :strict, or a
      # numeric multiplier). Compressible punctuation occupies half an
      # em in normal/strict modes; hang_at_end removes the advance for
      # hanging punctuation at a line/column end.
      def advance_multiplier(char, compression: :normal, line_end: false,
                             hanging: false)
        mode = normalize_mode(compression)
        return 0.0 if line_end && hanging && hanging?(char)
        return 1.0 if mode == :none
        return mode if mode.is_a?(Float)

        if mode == :strict
          return compressible?(char) ? 0.5 : 1.0
        end
        return 0.5 if compressible?(char) && (opening?(char) || closing?(char))

        1.0
      end

      def normalize_mode(compression)
        case compression
        when nil, false, 'none', :none then :none
        when 'strict', :strict then :strict
        when 'normal', :normal, true then :normal
        when Numeric then compression.to_f
        else :normal
        end
      end

      # Squeezes adjacent closing/opening punctuation pairs (e.g. 。」)
      # to a single em when compression is enabled: the first mark
      # takes half an em and the second no additional advance.
      def squeeze_pair?(left, right, compression: :normal)
        return false if normalize_mode(compression) == :none

        closing?(left) && closing?(right)
      end

      def line_end_compress?(char, compression: :normal)
        normalize_mode(compression) != :none && closing?(char)
      end
    end
  end
end
