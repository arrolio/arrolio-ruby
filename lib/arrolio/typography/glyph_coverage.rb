# frozen_string_literal: true

module Arrolio
  module Typography
    # Glyph coverage check over a font's supported codepoint set.
    # Missing characters produce typed ARO-RENDERER-001 diagnostics so
    # CJK/IVS gaps are never silent.
    class GlyphCoverage
      attr_reader :font_name, :supported_codepoints

      def initialize(font_name:, supported_codepoints:)
        @font_name = font_name.to_s
        @supported_codepoints = Array(supported_codepoints).map(&:to_i).to_h do |cp|
          [cp, true]
        end.freeze
        freeze
      end

      def covered?(codepoint)
        @supported_codepoints.key?(codepoint.to_i)
      end

      def missing_codepoints(text)
        codepoints = text.to_s.each_codepoint.reject do |cp|
          covered?(cp) || whitespace?(cp)
        end
        codepoints.uniq
      end

      def diagnostics(text, stage: 'renderer', path: nil)
        missing_codepoints(text).map do |cp|
          source = { 'stage' => stage, 'font' => @font_name }
          source['path'] = path if path
          ::Arrolio::Psm::Diagnostic.new(
            code: 'ARO-RENDERER-001', severity: 'warning',
            message: format('Glyph U+%04X is missing from %s', cp, @font_name),
            source: source
          )
        end
      end

      def whitespace?(codepoint)
        cp = codepoint.to_i
        [0x09, 0x0A, 0x0D, 0x20, 0xA0, 0x3000].include?(cp)
      end
    end
  end
end
