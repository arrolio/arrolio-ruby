# frozen_string_literal: true

module Arrolio
  module Flowables
    # Vertical writing flowable (tb_rl / tb_lr): stacks characters from top
    # to bottom in columns that progress right-to-left (tb_rl) or
    # left-to-right (tb_lr). Handles UAX #50 text orientation (mixed /
    # upright / sideways), vertical punctuation presentation forms,
    # tate-chu-yoko digit pairs and kinsoku column-break prohibitions.
    class VerticalTextFlowable < Flowable
      VERTICAL_PUNCTUATION = Ractor.make_shareable({
        '、' => '︑', '。' => '︒', '，' => '︐', '：' => '︓',
        '；' => '︔', '！' => '︕', '？' => '︖', '「' => '﹁',
        '」' => '﹂', '『' => '﹃', '』' => '﹄', '（' => '︵',
        '）' => '︶', '《' => '︽', '》' => '︾', '【' => '︻',
        '】' => '︼'
      }.freeze)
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
        chars = @runs.flat_map { |run| run.text.each_char.to_a }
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
        items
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
        { text: text, source: char, orientation: orientation, advance: char_pitch }
      end

      def vertical_form(char, orientation)
        return char if orientation == :rotated || @style.text_orientation == :sideways

        VERTICAL_PUNCTUATION.fetch(char, char)
      end

      def upright_char?(char)
        codepoint = char.ord
        ranges = [
          0x2E80..0x9FFF, 0xAC00..0xD7AF, 0xF900..0xFAFF,
          0xFE10..0xFE1F, 0xFE30..0xFE4F, 0xFF00..0xFFEF
        ]
        ranges.any? { |range| range.cover?(codepoint) } || char == ' '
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
        columns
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
