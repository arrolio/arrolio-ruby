# frozen_string_literal: true

module Arrolio
  class LayoutSpec
    # Page geometry template ("fo:simple-page-master" in XSL-FO).
    # Coordinates are PDF-default user space: origin at the
    # bottom-left of the page, +y+ grows upward. Region +y+ is the
    # bottom edge of the region.
    class PageTemplate
      LETTER = [612.0, 792.0].freeze
      A4 = [595.276, 841.89].freeze

      attr_reader :name, :page_size, :margins, :region_extents, :regions,
                  :character_grid, :columns, :column_gap, :column_width,
                  :column_rule, :column_balance, :writing_mode, :furniture

      def initialize(name:, page_size: LETTER, margins: 72, region_extents: {},
                     character_grid: nil, columns: 1, column_gap: 0.0,
                     column_width: nil, column_rule: nil, column_balance: true,
                     writing_mode: :lr_tb, furniture: nil)
        @name = name.to_sym
        @page_size = resolve_page_size(page_size)
        @writing_mode = WritingMode.parse(writing_mode).mode
        @margins = normalise_margins(margins)
        @region_extents = default_region_extents.merge(region_extents.to_h)
        @character_grid = character_grid&.freeze
        @columns = [columns.to_i, 1].max
        @column_gap = column_gap.to_f
        @column_width = column_width&.to_f
        @column_rule = column_rule&.freeze
        @column_balance = column_balance ? true : false
        @furniture = furniture&.freeze
        @regions = compute_regions.freeze
        freeze
      end

      def vertical?
        WritingMode::VERTICAL.include?(@writing_mode)
      end

      def rtl?
        @writing_mode == WritingMode::RL_TB
      end

      def multi_column?
        @columns > 1
      end

      def column_set
        ColumnSet.new(column_count: @columns, gap: @column_gap,
                      total_width: body_region.width,
                      total_height: body_region.height)
      end

      # Width of one column: explicit width when configured, otherwise
      # (body width - gaps) / count via ColumnSet.
      def resolved_column_width
        return @column_width if @column_width&.positive?

        column_set.column_width
      end

      # X coordinate of a column's left edge on the page.
      def column_x(index)
        body_region.x + default_column_x(index)
      end

      def default_column_x(index)
        return 0.0 if @columns <= 1

        index * (resolved_column_width + @column_gap)
      end

      def body_region
        @regions[:body]
      end

      def region(name)
        @regions[name.to_sym]
      end

      def width
        @page_size[0]
      end

      def height
        @page_size[1]
      end

      def ==(other)
        other.is_a?(self.class) &&
          name == other.name &&
          page_size == other.page_size &&
          margins == other.margins &&
          region_extents == other.region_extents &&
          character_grid == other.character_grid &&
          columns == other.columns &&
          column_gap == other.column_gap &&
          column_width == other.column_width &&
          column_rule == other.column_rule &&
          column_balance == other.column_balance &&
          writing_mode == other.writing_mode &&
          furniture == other.furniture
      end

      alias eql? ==

      def hash
        [self.class, name, page_size, margins, region_extents, character_grid,
         columns, column_gap, column_width, column_rule, column_balance,
         writing_mode, furniture].hash
      end

      private

      def resolve_page_size(spec)
        case spec
        when Symbol, String
          constant = spec.to_s.upcase.to_sym
          self.class.const_defined?(constant, false) ? self.class.const_get(constant) : LETTER
        when Array
          [spec[0].to_f, spec[1].to_f]
        else
          LETTER
        end
      end

      def normalise_margins(m)
        case m
        when Numeric
          { top: m.to_f, right: m.to_f, bottom: m.to_f, left: m.to_f }
        when Hash
          base = m.transform_keys { |key| key.to_s.tr('-', '_').to_sym }
          all = base[:all]
          logical = logical_margin_values(base)
          {
            top: logical[:top] || all || 72.0,
            right: logical[:right] || all || 72.0,
            bottom: logical[:bottom] || all || 72.0,
            left: logical[:left] || all || 72.0
          }
        else
          { top: 72.0, right: 72.0, bottom: 72.0, left: 72.0 }
        end
      end

      def logical_margin_values(base)
        mapping = {
          'lr_tb' => { block_start: :top, block_end: :bottom,
                       inline_start: :left, inline_end: :right },
          'rl_tb' => { block_start: :top, block_end: :bottom,
                       inline_start: :right, inline_end: :left },
          'tb_rl' => { block_start: :right, block_end: :left,
                       inline_start: :top, inline_end: :bottom },
          'tb_lr' => { block_start: :left, block_end: :right,
                       inline_start: :top, inline_end: :bottom }
        }.fetch(@writing_mode.to_s)
        physical = {
          top: base[:top], right: base[:right],
          bottom: base[:bottom], left: base[:left]
        }
        mapping.each do |logical, side|
          physical[side] = base[logical] if base.key?(logical)
        end
        physical
      end

      def default_region_extents
        { before: 0.0, after: 0.0, start: 0.0, end: 0.0 }
      end

      # XSL-FO geometry: the body region is the page content
      # rectangle (page minus page margins). The before/after/start/
      # end extents size the auxiliary regions that sit INSIDE the
      # margins — they never displace the body. Shrinking the body
      # by the extents wasted the whole header/footer strip on
      # every page.
      def compute_regions
        pw = width
        ph = height
        m = @margins
        e = @region_extents
        inner_w = pw - m[:left] - m[:right]
        inner_h = ph - m[:top] - m[:bottom]
        {
          body: Region.new(name: :body,
                           x: m[:left],
                           y: m[:bottom],
                           width: inner_w,
                           height: inner_h),
          before: Region.new(name: :before,
                             x: m[:left],
                             y: ph - m[:top],
                             width: inner_w,
                             height: e[:before]),
          after: Region.new(name: :after,
                            x: m[:left],
                            y: m[:bottom] - e[:after],
                            width: inner_w,
                            height: e[:after]),
          start: Region.new(name: :start,
                            x: m[:left],
                            y: m[:bottom] + e[:after],
                            width: e[:start],
                            height: inner_h),
          end: Region.new(name: :end,
                          x: pw - m[:right] - e[:end],
                          y: m[:bottom] + e[:after],
                          width: e[:end],
                          height: inner_h)
        }
      end
    end
  end
end
