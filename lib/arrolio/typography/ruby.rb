# frozen_string_literal: true

module Arrolio
  module Typography
    # Group ruby, tone marks, zhuyin/bopomofo and pinyin helpers plus
    # geometry for over/beside lane placement in horizontal and vertical
    # text. Spans carry offset ranges in the base text so they can be
    # split at line/column breaks and re-placed per fragment.
    module Ruby
      PINYIN_VOWELS = Ractor.make_shareable({
        'a' => ['ā', 'á', 'ǎ', 'à'],
        'e' => ['ē', 'é', 'ě', 'è'],
        'i' => ['ī', 'í', 'ǐ', 'ì'],
        'o' => ['ō', 'ó', 'ǒ', 'ò'],
        'u' => ['ū', 'ú', 'ǔ', 'ù'],
        'ü' => ['ǖ', 'ǘ', 'ǚ', 'ǜ']
      }.freeze)
      PINYIN_ORDER = 'aoeiuü'
      BOPOMOFO_TONES = Ractor.make_shareable({
        1 => '', 2 => 'ˊ', 3 => 'ˇ', 4 => 'ˋ', 5 => '˙'
      }.freeze)

      # A ruby span over base offsets +start+..+start+length+.
      # rubocop:disable-next Lint/StructNewOverride
      Span = Struct.new(:start, :length, :base, :reading, :side, :continuation,
                        :params, keyword_init: true) do
        def initialize(*)
          super
          self.start = start.to_i
          self.length = length.to_i
          self.base = base.to_s
          self.reading = reading.to_s
          self.side = side&.to_sym
          self.continuation = continuation ? true : false
          self.params = (params || {}).freeze
          freeze
        end
      end

      # A single placed ruby reading box.
      Placement = Struct.new(:text, :x, :y, :width, :height, :font_size,
                             :orientation, :side, keyword_init: true) do
        def initialize(*)
          super
          self.text = text.to_s
          self.x = x.to_f
          self.y = y.to_f
          self.width = width.to_f
          self.height = height.to_f
          self.font_size = font_size.to_f
          self.orientation = orientation&.to_sym
          self.side = side&.to_sym
          freeze
        end
      end

      module_function

      # Adds a numeric pinyin tone (1-4, 5 neutral) to a syllable by
      # placing the diacritic on the correct vowel (a/o/e, otherwise
      # the last i/u/ü).
      def pinyin_tone(syllable, tone)
        number = tone.to_i
        return syllable.to_s unless (1..4).cover?(number)

        text = syllable.to_s
        index = pinyin_vowel_index(text)
        return text unless index

        vowel = text[index]
        marked = PINYIN_VOWELS.fetch(vowel)[number - 1]
        text[0...index] + marked + text[(index + 1)..]
      end

      def pinyin_vowel_index(text)
        chars = text.chars
        ['a', 'o', 'e'].each do |vowel|
          idx = chars.index(vowel)
          return idx if idx
        end
        idx = nil
        chars.each_with_index { |char, i| idx = i if ['i', 'u', 'ü'].include?(char) }
        idx
      end

      # Zhuyin/bopomofo tone mark: tone 5 (neutral) is written as a dot
      # before the syllable; tones 2/3/4 use the trailing mark.
      def bopomofo_tone(syllable, tone)
        number = tone.to_i
        mark = BOPOMOFO_TONES.fetch(number, '')
        return "˙#{syllable}" if number == 5

        "#{syllable}#{mark}"
      end

      # Builds group-ruby spans from base text and annotations. Adjacent
      # annotations with the same reading and group: true merge into a
      # single span; nested/overlapping ranges are skipped once covered.
      def group_spans(base_text, annotations, orientation: :horizontal,
                      default_side: nil)
        entries = annotations.filter_map do |annotation|
          annotation_entry(annotation, base_text, orientation, default_side)
        end
        accepted = []
        entries.sort_by { |entry| [entry[:start], -entry[:length]] }.each do |entry|
          next if overlaps_accepted?(accepted, entry)

          if group_mergeable?(accepted.last, entry)
            merge_group!(accepted.last, entry)
          else
            accepted << entry
          end
        end
        accepted.map { |entry| build_span(entry) }
      end

      def annotation_entry(annotation, base_text, orientation, default_side)
        start, length = annotation_range(annotation, base_text)
        reading = annotation_reading(annotation)
        params = annotation.params || {}
        side = (params['side'] || params[:side] || default_side ||
                default_ruby_side(orientation)).to_sym
        return nil if reading.empty?

        {
          start: start, length: length,
          base: base_text.to_s[start, length].to_s,
          reading: reading, side: side,
          group: params['group'] || params[:group],
          continuation: false, params: params
        }
      end

      def annotation_range(annotation, base_text)
        target = annotation.target
        range = target.is_a?(Hash) ? (target[:offset_range] || target['offset_range']) : nil
        total = base_text.to_s.length
        return [0, total] unless range

        start = range[0].to_i.clamp(0, total)
        finish = range[1].to_i.clamp(start, total)
        [start, [finish - start, 1].max]
      end

      def annotation_reading(annotation)
        value = annotation.value
        value = annotation.payload if value.nil? || value.to_s.empty?
        value = annotation.headword if value.nil? || value.to_s.empty?
        value.to_s
      end

      def default_ruby_side(orientation)
        orientation.to_sym == :vertical ? :right : :over
      end

      def overlaps_accepted?(accepted, entry)
        finish = entry[:start] + entry[:length]
        accepted.any? do |span|
          span[:start] < finish && (span[:start] + span[:length]) > entry[:start]
        end
      end

      def group_mergeable?(last_span, entry)
        return false unless last_span && entry[:group]
        return false unless last_span[:group] && last_span[:reading] == entry[:reading]
        return false unless last_span[:start] + last_span[:length] == entry[:start]

        last_span[:side] == entry[:side]
      end

      def merge_group!(last_span, entry)
        last_span[:length] += entry[:length]
        last_span[:base] = last_span[:base] + entry[:base]
      end

      def build_span(entry)
        Span.new(
          start: entry[:start], length: entry[:length], base: entry[:base],
          reading: entry[:reading], side: entry[:side],
          continuation: entry[:continuation], params: entry[:params]
        )
      end

      # Splits spans at line/column break offsets; fragments after the
      # first carry continuation: true and receive a proportional share
      # of the reading text.
      def split_at_line_breaks(spans, breaks)
        offsets = Array(breaks).map(&:to_i).sort
        spans.flat_map { |span| split_span(span, offsets) }
      end

      def split_span(span, offsets)
        finish = span.start + span.length
        cuts = offsets.select { |offset| offset > span.start && offset < finish }
        return [span] if cuts.empty?

        boundaries = [span.start, *cuts, finish]
        pieces = boundaries.each_cons(2).map { |a, b| [a, b - a] }
        readings = distribute_reading(span.reading, pieces.map(&:last))
        pieces.each_with_index.map do |(start, length), index|
          Span.new(
            start: start, length: length,
            base: span.base[(start - span.start), length].to_s,
            reading: readings[index], side: span.side,
            continuation: index.positive?, params: span.params
          )
        end
      end

      def distribute_reading(reading, counts)
        chars = VerticalForms.clusters(reading)
        total = counts.sum
        return [] if total.zero?

        cursor = 0
        counts.each_with_index.map do |count, index|
          take = if index == counts.length - 1
                   [chars.length - cursor, 0].max
                 else
                   (chars.length * count / total.to_f).floor
                 end
          piece = chars[cursor, take].to_a.join
          cursor += take
          piece
        end
      end

      # Computes reading boxes for spans over a base rectangle in PDF
      # user space (origin bottom-left). Horizontal: over/under the base
      # rect, centered on the span. Vertical: right/left side of the
      # column, centered vertically on the span.
      def place(spans, base_rect:, base_length:, font_size:, ratio: 0.5,
                gap: 1.5, orientation: :horizontal, measurer: nil)
        base_length = [base_length.to_i, 1].max
        spans.map do |span|
          place_one(span, base_rect, base_length, font_size.to_f,
                    ratio.to_f, gap.to_f, orientation.to_sym, measurer)
        end
      end

      def place_one(span, base_rect, base_length, font_size, ratio, gap,
                    orientation, measurer)
        ruby_size = [font_size * ratio, 1.0].max
        if orientation == :vertical
          place_vertical(span, base_rect, base_length, ruby_size, gap, measurer)
        else
          place_horizontal(span, base_rect, base_length, ruby_size, gap, measurer)
        end
      end

      def place_horizontal(span, rect, base_length, ruby_size, gap, measurer)
        width = reading_width(span.reading, ruby_size, measurer)
        span_width = rect_width(rect) * span.length / base_length.to_f
        x = rect_x(rect) + (rect_width(rect) * span.start / base_length.to_f) +
            ((span_width - width) / 2.0)
        height = ruby_size * 1.15
        y = if span.side == :under
              rect_y(rect) - gap - height
            else
              rect_y(rect) + rect_height(rect) + gap
            end
        Placement.new(text: span.reading, x: x, y: y, width: width,
                      height: height, font_size: ruby_size,
                      orientation: :horizontal, side: span.side)
      end

      def place_vertical(span, rect, base_length, ruby_size, gap, measurer)
        clusters = VerticalForms.clusters(span.reading)
        height = [clusters.length, 1].max * ruby_size * 1.05
        width = reading_width(span.reading, ruby_size, measurer).clamp(ruby_size, Float::INFINITY)
        center_fraction = (span.start + (span.length / 2.0)) / base_length.to_f
        center_y = rect_y(rect) + rect_height(rect) - (rect_height(rect) * center_fraction)
        y = center_y - (height / 2.0)
        x = if span.side == :left
              rect_x(rect) - gap - width
            else
              rect_x(rect) + rect_width(rect) + gap
            end
        Placement.new(text: span.reading, x: x, y: y, width: width,
                      height: height, font_size: ruby_size,
                      orientation: :vertical, side: span.side)
      end

      def reading_width(text, font_size, measurer)
        if measurer
          width = measurer.width_of_string(text.to_s, font_size: font_size)
          return width if width&.positive?
        end
        [VerticalForms.clusters(text).length, 1].max * font_size
      end

      # Keys may be strings (serialized annotations) or symbols.
      def rect_x(rect)
        (rect[:x] || rect['x']).to_f
      end

      def rect_y(rect)
        (rect[:y] || rect['y']).to_f
      end

      def rect_width(rect)
        (rect[:width] || rect['width']).to_f
      end

      def rect_height(rect)
        (rect[:height] || rect['height']).to_f
      end
    end
  end
end
