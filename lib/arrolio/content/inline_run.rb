# frozen_string_literal: true

module Arrolio
  module Content
    # A single inline run of text within a paragraph. Carries the
    # +text+ to render, the +style_id+ for visual styling (bold,
    # italic, etc.), optional +href+ for hyperlinks, and optional
    # +baseline_shift+ / +font_size_scale+ for subscript/superscript
    # positioning (used by MathML msub/msup rendering).
    class InlineRun
      BASELINE_NORMAL = nil
      BASELINE_SUB = :sub
      BASELINE_SUP = :sup
      # Stacked layout (MathML mfrac / msqrt): the run is the numerator or
      # the denominator of a fraction (stacked around a rule), or carries a
      # vinculum (radical overline).
      FRACTION_NUMERATOR = :numerator
      FRACTION_DENOMINATOR = :denominator

      attr_reader :text, :style_id, :href, :baseline_shift, :font_size_scale,
                  :fraction_part, :overline, :radical, :math

      def initialize(text, style_id: :inline, href: nil,
                     baseline_shift: BASELINE_NORMAL, font_size_scale: 1.0,
                     fraction_part: nil, overline: false, radical: false,
                     math: false)
        @text = text.to_s
        @style_id = style_id.to_sym
        @href = href
        @baseline_shift = baseline_shift
        @font_size_scale = font_size_scale.to_f
        @fraction_part = fraction_part
        @overline = overline
        @radical = radical
        @math = math ? true : false
        freeze
      end

      # True for runs that came from a MathML formula: their inline
      # box in XSL-FO is a rendered foreign object whose vertical
      # extent is the formula's ink bounding box, not font metrics.
      def math?
        @math
      end

      def ==(other)
        other.is_a?(self.class) &&
          text == other.text &&
          style_id == other.style_id &&
          href == other.href &&
          baseline_shift == other.baseline_shift &&
          font_size_scale == other.font_size_scale &&
          fraction_part == other.fraction_part &&
          overline == other.overline &&
          radical == other.radical &&
          math == other.math
      end

      alias eql? ==

      def hash
        [self.class, text, style_id, href, baseline_shift, font_size_scale,
         fraction_part, overline, radical, math].hash
      end

      def fraction?
        !@fraction_part.nil?
      end

      def subscript?
        @baseline_shift == BASELINE_SUB
      end

      def superscript?
        @baseline_shift == BASELINE_SUP
      end
    end
  end
end
