# frozen_string_literal: true

module Arrolio
  module Flowables
    # Hanging-indent list. Each item has a marker column (fixed
    # width) and a body column (wraps under body, not marker).
    class ListFlowable < Flowable
      attr_reader :items, :kind, :marker_width, :body_indent,
                  :marker_indent, :item_spacing, :marker_scale,
                  :marker_line_spacing

      def initialize(items, kind: :bullet, style: Style::Definition.new,
                     marker_width: 18.0, body_indent: 6.0,
                     marker_indent: 0.0, item_spacing: 0.0,
                     marker_scale: nil, marker_line_spacing: nil)
        super(style: style)
        @kind = kind.to_sym
        @marker_width = marker_width.to_f
        @body_indent = body_indent.to_f
        @marker_indent = marker_indent.to_f
        @item_spacing = item_spacing.to_f
        @marker_scale = marker_scale&.to_f
        @marker_line_spacing = marker_line_spacing&.to_f
        @items = items
        freeze
      end

      # Margins are counted inside height/emit (the TextFlowable
      # convention): the engine collapses min(prev.after, curr.before)
      # so the effective gap is max(), the XSL-FO space resolution rule.
      def height(width, context = nil)
        content_height(width, context) + space_before + space_after
      end

      # What must stay with a preceding keep-with-next flowable:
      # the first item — the lead-in paragraph keeps with the
      # list's first line, not the whole list.
      def min_keep_height(width, context = nil)
        _, body_flowables = @items.first
        return space_before unless body_flowables&.any?

        space_before + body_flowables.sum { |f| f.height(body_width(width), context) }
      end

      # Fit height: the trailing inner margin of the last item is
      # discarded at a page end like the flowable's own space-after.
      def fit_height(width, context = nil)
        ink = @items.each_with_index.sum do |(_, body_flowables), idx|
          body_flowables.each_with_index.sum do |f, fi|
            last = idx == @items.length - 1 && fi == body_flowables.length - 1
            last ? f.fit_height(body_width(width), context) : f.height(body_width(width), context)
          end
        end
        space_before + ink + ([@items.length - 1, 0].max * @item_spacing)
      end

      def emit(x, y, width, context = nil)
        boxes = []
        consumed = space_before
        cursor = y - space_before
        marker_x = x + @marker_indent
        body_x = x + @marker_indent + @marker_width + @body_indent

        @items.each_with_index do |item, idx|
          marker_text, body_flowables = item
          marker = marker_text || default_marker(idx)

          if marker.is_a?(String)
            unless marker.empty?
              mboxes, = marker_flowable(marker, marker_x, cursor, width, context)
                                 .emit(marker_x, cursor, width, context)
              boxes.concat(mboxes)
            end
          elsif marker
            # marker is a Flowable (e.g. NoteFlowable passes a TextFlowable)
            mboxes, = marker.emit(marker_x, cursor, width, context)
            boxes.concat(mboxes)
          end

          item_h = 0.0
          body_flowables.each do |f|
            fh = f.height(body_width(width), context)
            fboxes, = f.emit(body_x, cursor, body_width(width), context)
            boxes.concat(fboxes)
            cursor -= fh
            item_h += fh
          end

          if idx < @items.length - 1 && @item_spacing.positive?
            cursor -= @item_spacing
            item_h += @item_spacing
          end
          consumed += item_h
        end

        [boxes, consumed + space_after]
      end

      def splittable?
        true
      end

      def do_split(width, remaining_height, context = nil)
        head_items = []
        tail_items = []
        used = 0.0
        available = remaining_height - space_before

        @items.each_with_index do |item, item_index|
          _, body_flowables = item
          last_item = item_index == @items.length - 1
          item_h = body_flowables.each_with_index.sum do |f, fi|
            if last_item && fi == body_flowables.length - 1
              f.fit_height(body_width(width), context)
            else
              f.height(body_width(width), context)
            end
          end
          if used + item_h <= available
            head_items << item
            used += item_h
          else
            tail_items << item
          end
        end

        head = if head_items.empty?
  nil
else
  self.class.new(head_items, kind: @kind, style: @style,
                             marker_width: @marker_width,
                             body_indent: @body_indent,
                             marker_indent: @marker_indent,
                             item_spacing: @item_spacing,
                             marker_scale: @marker_scale,
                             marker_line_spacing: @marker_line_spacing)
end
        tail = if tail_items.empty?
  nil
else
  self.class.new(tail_items, kind: @kind, style: @style,
                             marker_width: @marker_width,
                             body_indent: @body_indent,
                             marker_indent: @marker_indent,
                             item_spacing: @item_spacing,
                             marker_scale: @marker_scale,
                             marker_line_spacing: @marker_line_spacing)
end
        [head, tail]
      end

      private

      def content_height(width, context = nil)
        body_h = @items.sum do |item|
          _, body_flowables = item
          body_flowables.sum { |f| f.height(body_width(width), context) }
        end
        body_h + ([@items.length - 1, 0].max * @item_spacing)
      end

      def body_width(width)
        width - @marker_indent - @marker_width - @body_indent
      end

      def default_marker(idx)
        case @kind
        when :ordered then "#{idx + 1}."
        when :bullet then "\u25A0"
        else "\u2022"
        end
      end

      def marker_flowable(text, _x, _y, _w, _ctx)
        # The marker label block typography comes from the XSL-FO
        # list-item-label: bullet labels are scaled (■ 60%, note ●
        # 90% at line-height 140%); ordered and definition-list
        # markers render at the body size.
        scale = @marker_scale ||
                (%i[ordered definition].include?(@kind) ? 1.0 : 0.6)
        marker_style = @style.with(font_size: @style.font_size * scale,
                                   margin_top: 0.0, margin_bottom: 0.0)
        if @marker_line_spacing
          marker_style = marker_style.with(line_spacing: @marker_line_spacing)
        end
        TextFlowable.new([InlineRun.new(text, style: marker_style)], style: marker_style)
      end
    end
  end
end
