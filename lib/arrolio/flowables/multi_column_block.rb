# frozen_string_literal: true

module Arrolio
  module Flowables
    # A block containing child flowables balanced across N columns
    # (XSL-FO multi-column fo:block). Child flowables are kept intact and
    # distributed in order into balanced column heights; optional column
    # rules are emitted as line boxes between columns.
    class MultiColumnBlock < Flowable
      attr_reader :children, :count, :gap, :rule

      def initialize(children, count: 2, gap: 12.0, rule: nil,
                     style: Style::Definition.new)
        super(style: style)
        @children = Array(children)
        @count = [count.to_i, 1].max
        @gap = gap.to_f
        @rule = rule
        freeze
      end

      def column_width(width)
        return width if @count <= 1

        [((width - (@gap * (@count - 1))) / @count.to_f), 1.0].max
      end

      def height(width, context = nil)
        column_slots(width, context).map do |slots|
          slots.sum { |(_, height)| height }
        end.max || 0.0
      end

      def emit(x, y, width, context = nil)
        col_width = column_width(width)
        columns = column_slots(width, context)
        boxes = []
        max_height = 0.0
        content_height = columns.map { |slots| slots.sum { |(_, h)| h } }.max || 0.0
        columns.each_with_index do |slots, column_index|
          col_x = x + (column_index * (col_width + @gap))
          cursor = y
          used = 0.0
          slots.each do |(child, _height)|
            child_boxes, consumed = child.emit(col_x, cursor, col_width, context)
            boxes.concat(child_boxes)
            cursor -= consumed
            used += consumed
          end
          max_height = [max_height, used].max
          emit_column_rule(boxes, col_x + col_width + (@gap / 2.0), y, content_height) if
            @rule && column_index < @count - 1
        end
        [boxes, max_height]
      end

      def splittable?
        false
      end

      private

      def column_slots(width, context)
        col_width = column_width(width)
        heights = @children.map { |child| child.height(col_width, context) }
        total = heights.sum
        target = @count.positive? ? [total / @count.to_f, 1.0].max : total
        slots = Array.new(@count) { [] }
        column = 0
        used = 0.0
        @children.each_with_index do |child, index|
          height = heights[index]
          if column < (@count - 1) && used.positive? && used + height > target + 0.5
            column += 1
            used = 0.0
          end
          slots[column] << [child, height]
          used += height
        end
        slots
      end

      def emit_column_rule(boxes, x, y, height)
        width = (@rule[:width] || 0.5).to_f
        color = @rule[:color] || 'black'
        boxes << Output::PlacedBox.line(x1: x, y1: y, x2: x, y2: y - height,
                                        stroke_width: width, stroke_color: color)
      end
    end
  end
end
