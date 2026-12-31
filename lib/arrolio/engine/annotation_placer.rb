# frozen_string_literal: true

module Arrolio
  module Engine
    # Places Content::Annotation lanes against laid-out Output::Page boxes.
    # Targets resolve by box anchor id (paragraph/heading id) and optional
    # marker-stripped character offsets. Lane geometry is derived from the
    # LayoutSpec LaneSpec when present, otherwise from the built-in lane
    # defaults.
    class AnnotationPlacer
      KIND_LANES = {
        'pron' => :over, 'pinyin' => :over, 'bpmf' => :over,
        'jyutping' => :over, 'fanqie' => :over, 'zhiyin' => :over,
        'tone' => :over, 'collation' => :interlinear,
        'variant' => :interlinear, 'skqs-variant' => :interlinear,
        'meaning' => :annotation, 'commentary' => :annotation,
        'translation' => :annotation, 'allusion' => :annotation,
        'person' => :annotation, 'place' => :annotation,
        'event' => :annotation, 'date' => :annotation,
        'speaker' => :inline_after, 'see-also' => :side_line,
        'emphasis' => :marks, 'emphasis-mark' => :marks,
        'emphasis-dots' => :marks, 'emphasis-circle' => :marks,
        'emphasis-comma' => :marks, 'emphasis-sesame' => :marks,
        'book-title' => :side_line, 'side-line' => :side_line,
        'side_line' => :side_line
      }.freeze
      LANE_ALIASES = {
        'side-line' => :side_line, 'inline-after' => :inline_after
      }.freeze
      LANE_DEFAULTS = Ractor.make_shareable({
        over: { ratio: 0.5, gap: 1.5 },
        interlinear: { ratio: 0.6, gap: 1.5 },
        inline_after: { ratio: 0.7, gap: 3.0 },
        annotation: { ratio: 0.7, gap: 3.0 },
        margin: { ratio: 0.75, gap: 4.0 },
        marker: { ratio: 0.7, gap: 1.0 },
        marks: { ratio: 1.0, gap: 2.0 },
        side_line: { ratio: 1.0, gap: 2.0 }
      }.freeze)

      def initialize(layout_spec:, pages:, annotations: [])
        @layout_spec = layout_spec
        @pages = pages
        @annotations = Array(annotations)
      end

      def place
        return {} if @annotations.empty?

        anchors = build_anchor_map
        placed = Hash.new { |hash, key| hash[key] = [] }
        margin_cursor = {}
        @annotations.each do |annotation|
          target = resolve_target(annotation, anchors)
          next unless target

          page = target[:page]
          lane, spec = resolve_lane(annotation)
          placed[page.number] << place_annotation(annotation, target, lane, spec, page,
                                                  margin_cursor)
        end
        placed
      end

      private

      def build_anchor_map
        map = {}
        @pages.each do |page|
          page.regions.each_value do |region|
            region.placed_boxes.each do |box|
              anchor_id = box_anchor_id(box)
              next if anchor_id.nil? || anchor_id.to_s.empty?

              map[anchor_id.to_s] ||= { page: page, box: box }
            end
          end
        end
        map
      end

      def box_anchor_id(box)
        return nil unless box.kind == :text || box.kind == :vertical_text

        box.data[:anchor_id]
      end

      def resolve_target(annotation, anchors)
        target = annotation.target
        node, range = target_parts(target)
        entry = anchors[node.to_s]
        return nil unless entry

        { page: entry[:page], box: entry[:box], node: node.to_s, range: range }
      end

      def target_parts(target)
        case target
        when Hash
          node = target[:node] || target['node']
          range = target[:offset_range] || target['offset_range']
          [node, range]
        else
          [target.to_s, nil]
        end
      end

      def resolve_lane(annotation)
        params = annotation.params || {}
        explicit = params['lane'] || params[:lane]
        kind_spec = @layout_spec&.lane_for(annotation.kind)
        lane_name = explicit || kind_spec&.lane || lane_for_kind(annotation.kind)
        lane = normalize_lane(lane_name)
        spec = kind_spec || @layout_spec&.lane_for(lane.to_s) ||
               @layout_spec&.lane_for(lane.to_s.tr('_', '-'))
        [lane, spec]
      end

      def lane_for_kind(kind)
        key = kind.to_s
        return key if LANE_DEFAULTS.key?(normalize_lane(key))

        KIND_LANES.fetch(key, :annotation)
      end

      def normalize_lane(lane)
        text = lane.to_s.tr('-', '_')
        LANE_ALIASES.fetch(lane.to_s, text.to_sym)
      end

      def place_annotation(annotation, target, lane, spec, page, margin_cursor)
        base = base_metrics(target, annotation)
        options = lane_options(lane, spec)
        case lane
        when :over then place_over(annotation, base, options)
        when :interlinear then place_interlinear(annotation, base, options)
        when :margin then place_margin(annotation, base, options, page, margin_cursor)
        when :marks then place_marks(annotation, base)
        when :side_line then place_side_line(annotation, base)
        when :marker then place_marker(annotation, base, options)
        else place_inline_after(annotation, base, options, lane)
        end
      end

      def lane_options(lane, spec)
        defaults = LANE_DEFAULTS.fetch(lane, LANE_DEFAULTS[:annotation])
        ratio = spec&.size_ratio || defaults[:ratio]
        gap = spec&.gap || defaults[:gap]
        { ratio: ratio.to_f, gap: gap.to_f }
      end

      def base_metrics(target, _annotation)
        box = target[:box]
        range = target[:range]
        return vertical_base_metrics(target, box, range) if vertical_box?(box)

        text = box_text(box)
        total = [text.length, 1].max
        start_fraction, end_fraction = range_fractions(range, total)
        base_width = [box.width * (end_fraction - start_fraction), 1.0].max
        base_style = box.data[:style] || Style::Definition.new
        {
          box: box, range: range, text: text, total: total,
          node: target[:node],
          left: box.x + (box.width * start_fraction),
          width: base_width, bottom: box.y, top: box.y + box.height,
          style: base_style
        }
      end

      def vertical_box?(box)
        return true if box.kind == :vertical_text

        style = box.data[:style]
        style.is_a?(Style::Definition) &&
          WritingMode::VERTICAL.include?(style.writing_mode)
      end

      def vertical_base_metrics(target, box, range)
        text = box_text(box)
        total = [text.length, 1].max
        entries = vertical_entries(box)
        selected = select_vertical_entries(entries, range)
        left = selected.map { |entry| entry[:item][:x].to_f }.min || box.x
        right = selected.map do |entry|
          entry[:item][:x].to_f + entry[:width].to_f
        end.max || (box.x + box.width)
        top = selected.map { |entry| entry[:item][:y].to_f }.max || (box.y + box.height)
        bottom = selected.map do |entry|
          entry[:item][:y].to_f - entry[:item][:advance].to_f
        end.min || box.y
        {
          box: box, range: range, text: text, total: total,
          node: target[:node], left: left, width: [right - left, 1.0].max,
          bottom: bottom, top: top,
          style: box.data[:style] || Style::Definition.new, vertical: true
        }
      end

      def vertical_entries(box)
        width = box.data[:column_width].to_f
        width = 1.0 unless width.positive?
        entries = []
        Array(box.data[:columns]).each do |column|
          Array(column[:items]).each do |item|
            entries << { item: item, x: item[:x].to_f, width: width }
          end
        end
        entries
      end

      def select_vertical_entries(entries, range)
        return entries unless range

        cursor = 0
        selected = []
        entries.each do |entry|
          length = entry[:item][:text].to_s.length
          finish = cursor + length
          selected << entry if finish > range[0].to_i && cursor < range[1].to_i
          cursor = finish
        end
        selected.empty? ? entries : selected
      end

      def vertical_rect(base)
        box = base[:box]
        { x: box.x, y: box.y, width: box.width, height: box.height }
      end

      def range_fractions(range, total)
        return [0.0, 1.0] unless range

        start_offset = range[0].to_f.clamp(0.0, total.to_f) / total
        end_offset = range[1].to_f.clamp(0.0, total.to_f) / total
        end_offset = start_offset if end_offset < start_offset
        [start_offset, end_offset]
      end

      def box_text(box)
        lines = box.data[:lines]
        if lines
          lines.flat_map do |line|
            line.placed_runs.flat_map { |placed| placed.run.text.to_s }
          end.join
        elsif box.kind == :vertical_text
          Array(box.data[:columns]).flat_map do |column|
            Array(column[:items]).map { |item| item[:text].to_s }
          end.join
        else
          ''
        end
      end

      def place_over(annotation, base, options)
        style = lane_style(base[:style], options[:ratio])
        text = annotation_text(annotation)
        if base[:vertical]
          placement = vertical_ruby_placement(annotation, base, options)
          return placed(annotation, lane: :over, x: placement.x, y: placement.y,
                                    width: placement.width, height: placement.height,
                                    text: text, style: style, base: base,
                                    orientation: :vertical)
        end

        text_width, line_height = text_metrics(text, style)
        x = base[:left] + ((base[:width] - text_width) / 2.0)
        y = base[:top] + options[:gap]
        placed(annotation, lane: :over, x: x, y: y, width: text_width,
                           height: line_height, text: text, style: style, base: base)
      end

      def vertical_ruby_placement(annotation, base, options, side: nil)
        spans = Typography::Ruby.group_spans(base[:text], [annotation],
                                             orientation: :vertical)
        span = spans.first
        if span && side
          span = Typography::Ruby::Span.new(
            start: span.start, length: span.length, base: span.base,
            reading: span.reading, side: side, params: span.params
          )
        end
        span ||= Typography::Ruby::Span.new(
          start: 0, length: [base[:text].length, 1].max,
          base: base[:text], reading: annotation_text(annotation),
          side: side || :right
        )
        Typography::Ruby.place(
          [span], base_rect: vertical_rect(base), base_length: base[:total],
                  font_size: base[:style].font_size, ratio: options[:ratio],
                  gap: options[:gap], orientation: :vertical
        ).first
      end

      def place_interlinear(annotation, base, options)
        style = lane_style(base[:style], options[:ratio])
        text = annotation_text(annotation)
        if base[:vertical]
          placement = vertical_ruby_placement(annotation, base, options,
                                              side: :left)
          return placed(annotation, lane: :interlinear,
                                    x: placement.x, y: placement.y,
                                    width: placement.width,
                                    height: placement.height,
                                    text: text, style: style, base: base,
                                    orientation: :vertical)
        end

        text_width, line_height = text_metrics(text, style)
        y = base[:bottom] - options[:gap] - line_height
        placed(annotation, lane: :interlinear, x: base[:left], y: y,
                           width: text_width, height: line_height,
                           text: text, style: style, base: base)
      end

      def place_inline_after(annotation, base, options, lane = :inline_after)
        style = lane_style(base[:style], options[:ratio])
        text = annotation_text(annotation)
        text_width, line_height = text_metrics(text, style)
        x = base[:left] + base[:width] + options[:gap]
        placed(annotation, lane: lane, x: x,
                           y: base[:bottom], width: text_width, height: line_height,
                           text: text, style: style, base: base)
      end

      def place_margin(annotation, base, options, page, margin_cursor)
        style = lane_style(base[:style], options[:ratio])
        text = annotation_text(annotation)
        text_width, line_height = text_metrics(text, style)
        cursor = margin_cursor[page.number] || margin_top_for(page)
        y = cursor - line_height
        margin_cursor[page.number] = y - options[:gap]
        right = page.width - 36.0
        x = [right - text_width, 0.0].max
        placed(annotation, lane: :margin, x: x, y: y, width: text_width,
                           height: line_height, text: text, style: style, base: base)
      end

      def margin_top_for(page)
        page.height - 36.0
      end

      def place_marks(annotation, base)
        count = mark_count(base)
        if base[:vertical]
          return place_vertical_marks(annotation, base, count)
        end

        marks = (0...count).map do |index|
          mark_x = base[:left] + (base[:width] * (index + 0.5) / count)
          [mark_x, base[:bottom] - 2.0]
        end
        placed(annotation, lane: :marks, x: base[:left],
                           y: base[:bottom] - 4.0, width: base[:width], height: 4.0,
                           marks: marks, base: base)
      end

      def place_vertical_marks(annotation, base, count)
        height = [base[:top] - base[:bottom], 1.0].max
        rect = { x: base[:left], y: base[:bottom], width: base[:width],
                 height: height }
        marks = Typography::Emphasis.mark_positions(
          rect: rect, count: count, orientation: :vertical,
          size: base[:style].font_size.to_f
        )
        placed(annotation, lane: :marks, x: base[:left], y: base[:bottom],
                           width: base[:width], height: height, marks: marks,
                           base: base, orientation: :vertical)
      end

      def mark_count(base)
        range = base[:range]
        count = range ? (range[1].to_i - range[0].to_i) : base[:text].length
        count.positive? ? count : 1
      end

      def place_side_line(annotation, base)
        side_style = Typography::Emphasis.side_line_style(
          annotation.kind, annotation.params || {}
        )
        if base[:vertical]
          return placed(annotation, lane: :side_line,
                                    x: base[:left] + base[:width] + 2.0,
                                    y: base[:bottom], width: 2.0,
                                    height: [base[:top] - base[:bottom], 1.0].max,
                                    side_style: side_style, base: base,
                                    orientation: :vertical)
        end

        placed(annotation, lane: :side_line, x: base[:left],
                           y: base[:bottom] - 3.0, width: base[:width], height: 2.0,
                           side_style: side_style, base: base)
      end

      def place_marker(annotation, base, options)
        style = lane_style(base[:style], options[:ratio])
        text = marker_text(annotation)
        text_width, line_height = text_metrics(text, style)
        placed(annotation, lane: :marker, x: base[:left],
                           y: base[:top] + options[:gap], width: text_width,
                           height: line_height, text: text, style: style,
                           marker_text: text, base: base)
      end

      def placed(annotation, lane:, x:, y:, width:, height:, base:,
                 text: nil, style: nil, marks: [], side_style: nil,
                 marker_text: nil, orientation: :upright)
        Output::PlacedAnnotation.new(
          annotation_id: annotation.id, kind: annotation.kind, lane: lane,
          layer: annotation.layer, anchor_id: base[:node], base_range: base[:range],
          rect: { x: x, y: y, width: width, height: height },
          orientation: orientation, text: text, style: style, marks: marks,
          side_style: side_style, marker_text: marker_text,
          data: { display_order: annotation.display_order }
        )
      end

      def lane_style(base_style, ratio)
        size = [(base_style.font_size.to_f * ratio).round(2), 1.0].max
        base_style.with(font_size: size)
      end

      def text_metrics(text, style)
        measurer = GlyphMeasurer.new(font_name: style.font_name)
        width = measurer.width_of_string(text.to_s, font_size: style.font_size)
        height = measurer.line_height(font_size: style.font_size,
                                      line_spacing: style.line_spacing)
        [width, height]
      end

      def annotation_text(annotation)
        value = annotation.value
        value = annotation.payload if value.nil? || value.to_s.empty?
        value = annotation.headword if value.nil? || value.to_s.empty?
        value.to_s
      end

      def marker_text(annotation)
        value = annotation.order || annotation.value || annotation.id
        value.to_s
      end
    end
  end
end
