# frozen_string_literal: true

module Arrolio
  module Typography
    # Emphasis marks (著重號/bokuto), old-style reading marks (句讀)
    # and proper-name/book-title side-lines (專名號/書名號).
    module Emphasis
      MARK_CHARS = Ractor.make_shareable({
        'dot' => '·', 'filled-dot' => '•', 'circle' => '○',
        'open-circle' => '◯', 'sesame' => '﹅', 'triangle' => '△'
      }.freeze)
      READING_MARKS = Ractor.make_shareable({
        'ju' => '、', 'comma' => '、', 'dou' => '。', 'period' => '。',
        'circle' => '○', 'dot' => '·'
      }.freeze)
      SIDE_LINES = Ractor.make_shareable({
        'proper-name' => :straight, 'proper_name' => :straight,
        'book-title' => :wavy, 'book_title' => :wavy
      }.freeze)

      module_function

      def mark_style(value)
        text = value.to_s.strip.downcase
        return 'dot' if text.empty?

        MARK_CHARS.key?(text) ? text : text.split(/\s+/).first
      end

      def mark_char(style)
        MARK_CHARS.fetch(mark_style(style), MARK_CHARS['dot'])
      end

      def reading_mark(name)
        READING_MARKS.fetch(name.to_s.strip.downcase, READING_MARKS['ju'])
      end

      def reading_marks(text, name)
        mark = reading_mark(name)
        Array.new(text.to_s.length, mark)
      end

      # Straight for proper names, wavy for book titles (unless the
      # annotation explicitly requests a style).
      def side_line_style(kind, params = {})
        explicit = (params || {})['style'] || (params || {})[:style]
        return explicit.to_s == 'wavy' ? :wavy : :straight if explicit

        SIDE_LINES.fetch(kind.to_s, :straight)
      end

      # Geometry for emphasis dots along a base rectangle. Horizontal:
      # below the base, one per character. Vertical: on the right side
      # of the column (著重號 beside the glyph).
      def mark_positions(rect:, count:, orientation: :horizontal, side: :under,
                         size: 12.0)
        count = [count.to_i, 1].max
        x = Ruby.rect_x(rect)
        y = Ruby.rect_y(rect)
        width = Ruby.rect_width(rect)
        height = Ruby.rect_height(rect)
        if orientation.to_sym == :vertical
          step = height / count.to_f
          Array.new(count) do |index|
            [x + width + (size * 0.25), y + height - ((index + 0.5) * step)]
          end
        else
          step = width / count.to_f
          mark_y = side == :over ? y + height + (size * 0.25) : y - (size * 0.25)
          Array.new(count) { |index| [x + ((index + 0.5) * step), mark_y] }
        end
      end
    end
  end
end
