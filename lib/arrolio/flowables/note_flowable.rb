# frozen_string_literal: true

module Arrolio
  module Flowables
    # Note / example callout. Two label layouts:
    #
    # - :hanging (notes) — italic label in the marker column, body
    #   wraps on the same first line (hanging indent). Implemented on
    #   ListFlowable's hanging-indent infrastructure.
    # - :block (examples) — the label is a heading on its own line
    #   at the column edge ("Example:"), body flows below it indented
    #   by +body_indent+. Emitted sequentially: the label line's
    #   height is part of the flow, so page breaking sees the whole
    #   block.
    class NoteFlowable < ListFlowable
      BLOCK_LABEL_GAP = 6.0

      attr_reader :label_mode

      def initialize(label_text, body_flowables, style: Style::Definition.new,
                     marker_width: 22.0, body_indent: 6.0, label_style: nil,
                     label_mode: :hanging)
        @label_mode = label_mode.to_sym
        @label_text = label_text
        @label_style = label_style
        effective_label_style = label_style || style.with(font_size: style.font_size)
        if @label_mode == :block
          @block_label = if label_text.nil? || label_text.empty?
                           nil
                         else
                           TextFlowable.new(
                             [InlineRun.new("#{label_text}:", style: effective_label_style)],
                             style: effective_label_style
                           )
                         end
          @block_body = Array(body_flowables)
          @block_indent = body_indent.to_f
          super([[nil, []]], kind: :note, style: style)
        else
          marker_run = InlineRun.new(label_text.to_s.empty? ? '' : "#{label_text} ",
                                     style: effective_label_style)
          marker_flow = TextFlowable.new([marker_run], style: effective_label_style)
          super([[marker_flow, Array(body_flowables)]],
                kind: :note, style: style,
                marker_width: marker_width, body_indent: body_indent)
        end
      end

      def height(width, context = nil)
        return block_height(width, context) if @label_mode == :block

        super
      end

      def emit(x, y, width, context = nil)
        return block_emit(x, y, width, context) if @label_mode == :block

        super
      end

      # Hanging notes split between their body flowables and inside a
      # trailing list (the reference's termnote list continues on the
      # next page with the remaining items); the continuation carries
      # no label.
      #
      # Examples (:block) DO split across pages in the reference
      # (5.5.1 Example 2 breaks after its third paragraph, the last
      # paragraph continues at the top of the next page): the label
      # stays with the first body paragraph, the remaining paragraphs
      # carry over without repeating the label.
      def do_split(width, remaining_height, context = nil)
        total = height(width, context)
        return [self, nil] if total <= remaining_height
        return split_hanging(width, remaining_height, context) unless @label_mode == :block

        inner_w = width - @block_indent
        available = remaining_height - space_before
        used = block_label_height(width, context)
        head_body = []
        @block_body.each_with_index do |flow, index|
          last = index == @block_body.length - 1
          fh = last ? flow.fit_height(inner_w, context) : flow.height(inner_w, context)
          break if used + fh > available

          head_body << flow
          used += fh
        end
        return [nil, self] if head_body.empty?

        rest = @block_body[head_body.length..] || []
        head = build_block(@label_text, head_body)
        tail = rest.empty? ? nil : build_block(nil, rest)
        [head, tail]
      end

      def split_hanging(width, remaining_height, context = nil)
        body = @items.first[1]
        inner = width - @marker_indent - @marker_width - @body_indent
        available = remaining_height - space_before
        head_body = []
        tail_body = []
        body.each do |flow|
          if tail_body.empty?
            if flow.fit_height(inner, context) <= available
              head_body << flow
              available -= flow.height(inner, context)
              next
            end
            part, rest = flow.split(inner, available, context)
            head_body << part if part
            tail_body << rest if rest
          else
            tail_body << flow
          end
        end
        return [nil, self] if head_body.empty?
        return [build_hanging(@label_text, head_body), nil] if tail_body.empty?

        [build_hanging(@label_text, head_body), build_hanging(nil, tail_body)]
      end

      def build_hanging(label_text, body)
        self.class.new(label_text, body,
                       style: @style, marker_width: @marker_width,
                       body_indent: @body_indent, label_style: @label_style,
                       label_mode: :hanging)
      end

      # Fit height: the last body flowable's trailing margin and the
      # example container's own space-after are discarded at a page end.
      def fit_height(width, context = nil)
        return super unless @label_mode == :block

        body = @block_body.each_with_index.sum do |f, index|
          last = index == @block_body.length - 1
          last ? f.fit_height(width - @block_indent, context) : f.height(width - @block_indent, context)
        end
        space_before + block_label_height(width, context) + body
      end

      private

      def build_block(label_text, body)
        self.class.new(label_text, body,
                       style: @style, body_indent: @block_indent,
                       label_style: @label_style, label_mode: :block)
      end

      def block_label_height(width, context = nil)
        return 0.0 unless @block_label

        @block_label.height(width, context) + BLOCK_LABEL_GAP
      end

      def block_height(width, context = nil)
        block_label_height(width, context) +
          @block_body.sum { |f| f.height(width - @block_indent, context) } +
          space_before + space_after
      end

      def block_emit(x, y, width, context = nil)
        boxes = []
        consumed = space_before
        cursor = y - space_before

        if @block_label
          label_boxes, label_h = @block_label.emit(x, cursor, width, context)
          boxes.concat(label_boxes)
          cursor -= label_h + BLOCK_LABEL_GAP
          consumed += label_h + BLOCK_LABEL_GAP
        end

        @block_body.each do |flow|
          fboxes, fh = flow.emit(x + @block_indent, cursor, width - @block_indent, context)
          boxes.concat(fboxes)
          cursor -= fh
          consumed += fh
        end
        [boxes, consumed + space_after]
      end
    end
  end
end
