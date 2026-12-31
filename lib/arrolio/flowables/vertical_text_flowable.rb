# frozen_string_literal: true

module Arrolio
  module Flowables
    # Vertical writing flowable (tb_rl / tb_lr): stacks characters from top
    # to bottom in columns that progress right-to-left (tb_rl) or
    # left-to-right (tb_lr). Handles UAX #50 text orientation (mixed /
    # upright / sideways), vertical punctuation presentation forms,
    # tate-chu-yoko digit pairs and kinsoku column-break prohibitions.
    class VerticalTextFlowable < Flowable
      VERTICAL_PUNCTUATION = Typography::VerticalForms::VERT
      OPENING_PUNCTUATION = '（〔［｛「『【〈《｟'.chars.freeze
      CLOSING_PUNCTUATION = '。、，．：；？！）〕］｝」』】〉》｠ー…'.chars.freeze

      attr_reader :runs, :style, :column_height, :anchor_id

      def initialize(runs, style: Style::Definition.new, measurer: nil,
                     column_height: nil, anchor_id: nil, role: nil,
                     structure: nil)
        super(style: style)
        @runs = Array(runs)
        @measurer = measurer || GlyphMeasurer.new(font_name: style.font_name)
        @column_height = column_height&.to_f
        @anchor_id = anchor_id
        @role = role
        @structure = structure
      end

      def height(width, context = nil)
        layout = build_layout(width, context)
        return 0.0 if layout[:columns].empty?

        layout[:height] + space_before + space_after
      end

      def emit(x, y, width, context = nil)
        layout = build_layout(width, context)
        return [[], 0.0] if layout[:columns].empty?

        top = y - space_before
        positioned = position_columns(layout, x, top, width)
        data = {
          columns: positioned[:columns],
          style: @style,
          anchor_id: @anchor_id,
          writing_mode: @style.writing_mode,
          column_width: layout[:column_width],
          char_pitch: layout[:char_pitch]
        }
        data[:role] = @role if @role
        data[:structure] = @structure if @structure
        box = Output::PlacedBox.new(
          x: positioned[:x], y: positioned[:y],
          width: positioned[:width], height: positioned[:height],
          kind: :vertical_text,
          data: data
        )
        [[box], layout[:height] + space_before + space_after]
      end

      def splittable?
        false
      end

      private

      def layout_params(context)
        template = context&.layout_spec&.page_template_for(context.page_number)
        grid = template&.character_grid
        char_pitch = grid && grid[:char_pitch].to_f.positive? ? grid[:char_pitch].to_f : @style.font_size
        line_pitch = grid && grid[:line_pitch].to_f.positive? ? grid[:line_pitch].to_f : default_column_width
        height = @column_height || template&.body_region&.height || 700.0
        [char_pitch, line_pitch, height]
      end

      def default_column_width
        @measurer.line_height(font_size: @style.font_size,
                              line_spacing: @style.line_spacing)
      end

      def build_layout(_width, context)
        char_pitch, column_width, height = layout_params(context)
        items = build_items(char_pitch)
        columns = split_columns(items, height)
        used = columns.map { |items_in_col| items_in_col.sum { |item| item[:advance] } }
        { columns: columns, column_width: column_width,
          char_pitch: char_pitch, height: used.max || 0.0 }
      end

      def build_items(char_pitch)
        chars = @runs.flat_map { |run| Typography::VerticalForms.clusters(run.text) }
        items = []
        index = 0
        while index < chars.length
          char = chars[index]
          if tate_chu_yoko_start?(chars, index)
            items << tate_chu_yoko_item(chars, index, char_pitch)
            index += tate_chu_yoko_length(chars, index)
            next
          end

          orientation = orientation_for(char)
          if orientation == :rotated
            index = append_rotated_run(chars, index, items)
          else
            items << upright_item(char, orientation, char_pitch)
            index += 1
          end
        end
        apply_han_latin_spacing(items)
        items
      end

      def apply_han_latin_spacing(items)
        ratio = han_latin_ratio
        return if ratio.nil? || ratio <= 0

        gap = @style.font_size.to_f * ratio
        items.each_cons(2) do |left, right|
          next unless Typography::Spacing.gap_needed?(edge_char(left, :last),
                                                      edge_char(right, :first))

          left[:advance] = left[:advance].to_f + gap
        end
      end

      def han_latin_ratio
        value = @style.han_latin_spacing
        case value
        when nil, false, 'none', :none then nil
        when true, 'auto', :auto then Typography::Spacing::DEFAULT_RATIO
        when Numeric then value.to_f
        when String
          value.match?(/\A\d*\.?\d+\z/) ? value.to_f : nil
        else nil
        end
      end

      def edge_char(item, side)
        source = item[:source]
        return source.to_s if source && !source.to_s.empty?

        text = item[:text].to_s
        side == :last ? text[-1].to_s : text[0].to_s
      end

      def tate_chu_yoko_start?(chars, index)
        return false unless combine_upright?

        chars[index]&.match?(/[0-9]/) && chars[index + 1]&.match?(/[0-9]/)
      end

      def tate_chu_yoko_length(chars, index)
        limit = combine_upright_limit
        length = 0
        length += 1 while length < limit && chars[index + length]&.match?(/[0-9]/)
        length
      end

      def tate_chu_yoko_item(chars, index, char_pitch)
        text = chars[index, tate_chu_yoko_length(chars, index)].join
        { text: text, orientation: :tate_chu_yoko, advance: char_pitch }
      end

      def combine_upright?
        value = @style.text_combine_upright
        return false if value.nil? || value == false

        text = value.to_s
        return false if text.empty? || text == 'none' || text == 'false'

        true
      end

      def combine_upright_limit
        text = @style.text_combine_upright.to_s
        match = text.match(/digits (\d+)/)
        match ? match[1].to_i : 2
      end

      def orientation_for(char)
        return :upright if @style.text_orientation == :upright
        return :rotated if @style.text_orientation == :sideways
        return :upright if upright_char?(char)

        :rotated
      end

      def upright_item(char, orientation, char_pitch)
        text = vertical_form(char, orientation)
        advance = char_pitch * punctuation_multiplier(char)
        { text: text, source: char, orientation: orientation, advance: advance }
      end

      def punctuation_multiplier(char)
        Typography::Punctuation.advance_multiplier(
          char, compression: @style.punctuation_compression,
                hanging: @style.hanging_punctuation
        )
      end

      def vertical_form(char, orientation)
        return char if orientation == :rotated || @style.text_orientation == :sideways

        Typography::VerticalForms.substitute(char, language: @style.language)
      end

      def upright_char?(char)
        Typography::VerticalForms.upright_char?(char)
      end

      def append_rotated_run(chars, index, items)
        start = index
        while index < chars.length
          char = chars[index]
          break if tate_chu_yoko_start?(chars, index)
          break unless orientation_for(char) == :rotated

          index += 1
        end
        text = chars[start...index].join
        advance = @measurer.width_of_string(text, font_size: @style.font_size)
        advance = @style.font_size if advance.nil? || advance <= 0
        items << { text: text, orientation: :rotated, advance: advance }
        index
      end

      def split_columns(items, column_height)
        columns = []
        current = []
        used = 0.0
        items.each do |item|
          if !current.empty? && used + item[:advance] > column_height + 1e-6
            if closing_start?(item)
              current << item
              used += item[:advance]
              next
            end
            carry = pop_opening_end(current)
            used -= carry.first[:advance] if carry.first
            columns << current
            current = carry
            used = carry.sum { |entry| entry[:advance] }
          end
          current << item
          used += item[:advance]
        end
        columns << current unless current.empty?
        apply_line_end_compression(columns)
        columns
      end

      def apply_line_end_compression(columns)
        columns.each do |column|
          last = column.last
          next unless last

          char = edge_char(last, :last)
          if @style.hanging_punctuation && Typography::Punctuation.hanging?(char)
            last[:advance] = 0.0
          elsif Typography::Punctuation.line_end_compress?(
            char, compression: @style.punctuation_compression
          )
            last[:advance] = last[:advance].to_f * 0.5
          end
        end
      end

      def closing_start?(item)
        first = source_text(item)[0]
        CLOSING_PUNCTUATION.include?(first)
      end

      def pop_opening_end(column)
        last = column.last
        return [] unless last && column.length > 1
        return [] unless OPENING_PUNCTUATION.include?(source_text(last))

        [column.pop]
      end

      def source_text(item)
        (item[:source] || item[:text]).to_s
      end

      def position_columns(layout, x, top, width)
        columns = layout[:columns]
        col_width = layout[:column_width]
        mode = @style.writing_mode
        first_x = mode == :tb_rl ? x + width - col_width : x
        step = mode == :tb_rl ? -col_width : col_width
        positioned = columns.each_with_index.map do |items, col_index|
          column_top = top
          placed_items = items.map do |item|
            placed = item.merge(x: first_x + (col_index * step),
                                y: column_top,
                                size: item_size(item))
            column_top -= item[:advance]
            placed
          end
          { x: first_x + (col_index * step), top: top,
            items: placed_items, height: items.sum { |i| i[:advance] } }
        end
        xs = positioned.map { |column| column[:x] }
        height = layout[:height]
        { columns: positioned, x: xs.min, y: top - height,
          width: columns.length * col_width, height: height }
      end

      def item_size(item)
        item[:orientation] == :tate_chu_yoko ? @style.font_size * 0.7 : @style.font_size
      end
    end
  end
end
