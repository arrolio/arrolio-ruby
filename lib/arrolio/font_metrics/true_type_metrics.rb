# frozen_string_literal: true

require 'fontisan'

module Arrolio
  module FontMetrics
    # Glyph-width lookup from a TrueType/OpenType font file.
    # Reads head, hhea, hmtx, cmap, OS/2 tables via Fontisan.
    # Same interface as AfmMetrics so callers can swap freely.
    class TrueTypeMetrics
      attr_reader :font_name, :fontisan_font

      def initialize(font_name, fontisan_font)
        @font_name = font_name.to_s
        @fontisan_font = fontisan_font
        @cmap = fontisan_font.table('cmap')
        @unicode_to_gid = @cmap ? @cmap.unicode_mappings.transform_keys(&:to_i) : {}
        @head = fontisan_font.table('head')
        @hhea = fontisan_font.table('hhea')
        @os2 = fontisan_font.table('OS/2')
        @hmtx = fontisan_font.table('hmtx')
        parse_hmtx
      end

      def parse_hmtx
        return unless @hmtx && @hhea

        maxp = @fontisan_font.table('maxp')
        num_metrics = @hhea.number_of_h_metrics rescue nil
        num_glyphs = maxp&.num_glyphs
        return unless num_metrics && num_glyphs

        @hmtx.parse_with_context(num_metrics, num_glyphs)
      rescue StandardError
        nil
      end

      def self.from_file(font_name, path)
        font = Fontisan::FontLoader.load(path)
        new(font_name, font)
      end

      def units_per_em
        @head ? @head.units_per_em : 1000
      rescue StandardError
        1000
      end

      def advance_width(char)
        gid = @unicode_to_gid[char.ord]
        return 0 unless gid && @hmtx

        metric = @hmtx.metric_for(gid)
        metric ? metric[:advance_width] : 0
      rescue StandardError
        0
      end

      def width_of_string(str, font_size:)
        scale = font_size.to_f / units_per_em
        str.each_char.sum { |c| advance_width(c) * scale }
      end

      def vertical_metrics?
        !(@fontisan_font.table('vmtx').nil? || @fontisan_font.table('vhea').nil?)
      rescue StandardError
        false
      end

      def variable_font?
        !@fontisan_font.table('fvar').nil?
      rescue StandardError
        false
      end

      # Vertical advance (vmtx/vhea), falling back to the em square.
      def vertical_advance_width(char)
        gid = @unicode_to_gid[char.ord]
        vmtx = @fontisan_font.table('vmtx')
        value = gid && vmtx ? vmtx_advance(vmtx, gid) : nil
        value || units_per_em
      rescue StandardError
        units_per_em
      end

      def vertical_advance_width_of_string(str, font_size:)
        str.each_char.sum do |char|
          vertical_advance_width(char) * font_size.to_f / units_per_em
        end
      end

      # Vertical baseline origin in points from VORG when present,
      # otherwise the ascender.
      def vertical_origin_y(char, font_size: 12)
        vorg = @fontisan_font.table('VORG')
        gid = @unicode_to_gid[char.ord]
        origin = vorg && gid ? vorg_origin(vorg, gid) : nil
        origin ? origin * font_size.to_f / units_per_em : ascender(font_size: font_size)
      rescue StandardError
        ascender(font_size: font_size)
      end

      # Vertical metrics follow the XSL-FO/FOP font loader rule
      # (OpenFont#determineAscDesc): the OS/2 typographic ascender and
      # descender when they are sane (ascender > 0 and the total span
      # does not exceed the em), otherwise the hhea ascent/descent.
      def ascender(font_size: 12)
        asc, = vertical_metrics
        return font_size * 0.8 if asc.nil?

        asc * font_size.to_f / units_per_em
      rescue StandardError
        font_size * 0.8
      end

      def descender(font_size: 12)
        _, desc = vertical_metrics
        return -font_size * 0.2 if desc.nil?

        desc * font_size.to_f / units_per_em
      rescue StandardError
        -font_size * 0.2
      end

      def cap_height(font_size: 12)
        cap = @os2&.s_cap_height.to_i
        return font_size * 0.7 unless cap.positive?

        cap * font_size.to_f / units_per_em
      rescue StandardError
        font_size * 0.7
      end

      def line_height(font_size:, line_spacing: 1.2)
        # CSS/XSL convention: line-height is a multiplier of font-size,
        # NOT derived from the font ascender/descender ratio.
        font_size.to_f * line_spacing.to_f
      end

      # Ink vertical extent of one glyph as positive distances
      # above and below the baseline ([ascent, descent]) in points at
      # +font_size+; nil when the character has no outline (e.g. a
      # space) or the font carries no glyf outlines. Used for inline
      # math boxes, whose height in XSL-FO comes from the foreign
      # object's rendered bounding box rather than the font metrics.
      def char_vertical_extent(char, font_size:)
        bounds = glyph_bounding_box(char)
        return nil unless bounds

        y_min, y_max = bounds
        scale = font_size.to_f / units_per_em
        [y_max * scale, [-y_min, 0.0].max * scale]
      rescue StandardError
        nil
      end

      private

      def vmtx_advance(vmtx, gid)
        metric = vmtx.metric_for(gid)
        return nil unless metric

        metric[:advance_height] || metric[:advance_width] || metric[:advance] || metric[0]
      rescue StandardError
        nil
      end

      def vorg_origin(vorg, gid)
        vorg.vert_origin_y(gid)
      rescue StandardError
        nil
      end

      # [yMin, yMax] of the glyph outline in font units, memoized per
      # character; nil when the glyph has no outline.
      def glyph_bounding_box(char)
        @glyph_boxes ||= {}
        return @glyph_boxes[char] if @glyph_boxes.key?(char)

        @glyph_boxes[char] = resolve_glyph_bounding_box(char)
      end

      def resolve_glyph_bounding_box(char)
        gid = @unicode_to_gid[char.ord]
        return nil unless gid

        accessor = (@glyph_accessor ||= Fontisan::GlyphAccessor.new(@fontisan_font))
        glyph = accessor.glyph_for_id(gid)
        box = glyph&.bounding_box
        return nil unless box && box.length >= 4

        [box[1].to_f, box[3].to_f]
      rescue StandardError
        nil
      end

      # [ascender, descender] in font units, or [nil, nil] when the
      # font carries no usable vertical metrics.
      def vertical_metrics
        @vertical_metrics ||= resolve_vertical_metrics
      end

      def resolve_vertical_metrics
        upem = units_per_em
        os2_asc = @os2 ? @os2.s_typo_ascender.to_i : 0
        os2_desc = @os2 ? @os2.s_typo_descender.to_i : 0
        hhea_asc = @hhea ? @hhea.ascent.to_i : 0
        hhea_desc = @hhea ? @hhea.descent.to_i : 0
        return [os2_asc, os2_desc] if os2_asc.positive? && (os2_asc - os2_desc) <= upem
        return [hhea_asc, hhea_desc] if hhea_asc.positive? && (hhea_asc - hhea_desc) <= upem
        return [os2_asc, os2_desc] if os2_asc.positive?
        return [hhea_asc, hhea_desc] if hhea_asc.positive?

        [nil, nil]
      rescue StandardError
        [nil, nil]
      end
    end
  end
end
