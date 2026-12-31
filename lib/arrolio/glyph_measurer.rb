# frozen_string_literal: true

module Arrolio
  # High-level facade over FontMetrics. Used by TextLayout,
  # TableLayout, ImageFlowable, etc. — anything that needs to ask
  # "how wide is this string at this size in this font?".
  #
  # Metrics come from the current Ractor's Context registry (Ractor
  # safety: metric caches are CONTEXT information, never shared); pass
  # +metrics:+ to inject an explicit registry instead.
  #
  # Encapsulates the relationship between character_spacing (Tc),
  # word_spacing (Tw), and the underlying glyph widths — matches
  # what the renderer actually emits.
  class GlyphMeasurer
    attr_reader :font_name, :metrics, :metrics_registry

    def initialize(font_name:, style: :regular, metrics: nil)
      @font_name = font_name.to_s
      @style = style
      @metrics_registry = metrics || ::Arrolio::Context.current.metrics
      @metrics = @metrics_registry[@font_name]
    end

    def available?
      !@metrics.nil?
    end

    def metrics_for(font_name)
      return @metrics if font_name.nil? || font_name.to_s == @font_name

      @metrics_registry[font_name.to_s]
    end

    # +font_name+ lets a paragraph-level measurer price a run that
    # carries a different font (e.g. a bold run inside a regular
    # paragraph). Falls back to the instance font when nil.
    def width_of_string(str, font_size:, font_name: nil)
      metrics = metrics_for(font_name)
      return estimate(str, font_size) if metrics.nil?

      metrics.width_of_string(str, font_size: font_size)
    end

    # Width of a run including character_spacing (Tc — extra space
    # added after every glyph) and word_spacing (Tw — extra space
    # added after every space glyph). Matches PDF rendering rules.
    def width_of_run(str, font_size:, character_spacing: 0, word_spacing: 0,
                     font_name: nil)
      base = width_of_string(str, font_size: font_size, font_name: font_name)
      char_count = str.length
      word_count = str.count('  ')
      extra = (character_spacing.to_f * [char_count - 1, 0].max) +
        (word_spacing.to_f * word_count)
      base + extra
    end

    def advance_width(char, font_size:)
      return estimate(char, font_size) unless available?

      @metrics.advance_width(char) * font_size.to_f / @metrics.units_per_em
    end

    def ascender(font_size:) = @metrics&.ascender(font_size: font_size) || (font_size * 0.8)
    def descender(font_size:) = @metrics&.descender(font_size: font_size) || -(font_size * 0.2)
    def cap_height(font_size:) = @metrics&.cap_height(font_size: font_size) || (font_size * 0.7)

    # [above, below] ink extents of one character in points at
    # +font_size+ (positive distances from the baseline), or nil when
    # the font metrics carry no glyph outlines.
    def char_vertical_extent(char, font_size:, font_name: nil)
      metrics = metrics_for(font_name)
      return nil unless metrics

      metrics.char_vertical_extent(char, font_size: font_size)
    end

    def vertical_advance_width(char, font_size:, font_name: nil)
      metrics = metrics_for(font_name)
      return font_size.to_f unless metrics

      if metrics.is_a?(FontMetrics::TrueTypeMetrics)
        metrics.vertical_advance_width(char) * font_size.to_f / metrics.units_per_em
      else
        font_size.to_f
      end
    end

    def vertical_origin_y(char, font_size:, font_name: nil)
      metrics = metrics_for(font_name)
      return ascender(font_size: font_size) unless metrics

      if metrics.is_a?(FontMetrics::TrueTypeMetrics)
        metrics.vertical_origin_y(char, font_size: font_size)
      else
        ascender(font_size: font_size)
      end
    end

    def line_height(font_size:, line_spacing: 1.2)
      return font_size.to_f * line_spacing.to_f unless available?

      @metrics.line_height(font_size: font_size, line_spacing: line_spacing)
    end

    # Distance from the top of a line box to the baseline: the
    # XSL-FO/FOP line-box model — half-leading plus the font
    # ascender, where half-leading = (line_height - (ascender -
    # descender)) / 2.
    def baseline_offset(font_size:, line_height:)
      asc = ascender(font_size: font_size)
      desc = descender(font_size: font_size)
      ((line_height.to_f - (asc - desc)) / 2.0) + asc
    end

    def space_width(font_size:)
      advance_width(' ', font_size: font_size)
    end

    private

    # Fallback when no metrics are loaded for the font. Same
    # formula the original Layout::TextBox used — keeps the layout
    # engine usable for unknown fonts, at the cost of accuracy.
    def estimate(str, font_size)
      str.length * font_size.to_f * 0.5
    end
  end
end
