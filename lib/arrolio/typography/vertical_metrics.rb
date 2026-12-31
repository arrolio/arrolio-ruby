# frozen_string_literal: true

module Arrolio
  module Typography
    # Pure-Ruby model of OpenType vertical metrics (vhea/vmtx/VORG).
    # Gives vertical advance heights and origins in font units, scalable
    # to points. When a font lacks vertical tables the em square
    # (units_per_em) is the fallback advance, matching the OpenType
    # default for fonts without vmtx.
    class VerticalMetrics
      attr_reader :units_per_em, :ascent, :descent, :advance_heights, :origin_ys

      def initialize(units_per_em: 1000, ascent: nil, descent: nil,
                     advance_heights: {}, origin_ys: {}, default_advance: nil)
        @units_per_em = [units_per_em.to_i, 1].max
        @ascent = ascent&.to_i
        @descent = descent&.to_i
        @advance_heights = advance_heights.to_h do |gid, value|
          [gid.to_i, value.to_i]
        end.freeze
        @origin_ys = origin_ys.to_h { |gid, value| [gid.to_i, value.to_i] }.freeze
        @default_advance = default_advance&.to_i || @units_per_em
        freeze
      end

      def self.from_fontisan(font)
        head = font.table('head')
        vhea = font.table('vhea')
        upem = head ? head.units_per_em : 1000
        ascent = safe_attr(vhea, :ascent)
        descent = safe_attr(vhea, :descent)
        default_advance = safe_attr(vhea, :advance_height_max) ||
                          safe_attr(vhea, :advance_height) ||
                          safe_attr(vhea, :vertical_advance_max)
        new(units_per_em: upem, ascent: ascent, descent: descent,
            default_advance: default_advance)
      rescue StandardError
        new
      end

      def self.safe_attr(object, name)
        return nil unless object

        value = object.public_send(name)
        value.to_i
      rescue StandardError
        nil
      end

      def advance_height(gid)
        @advance_heights.fetch(gid.to_i, @default_advance)
      end

      def advance_width(gid, font_size:)
        advance_height(gid) * font_size.to_f / @units_per_em
      end

      def origin_y(gid, font_size:)
        units = @origin_ys.fetch(gid.to_i) { @ascent || @units_per_em }
        units * font_size.to_f / @units_per_em
      end

      def has_vertical_tables?(_font = nil)
        !@advance_heights.empty? || !@origin_ys.empty? || !@ascent.nil?
      end
    end
  end
end
