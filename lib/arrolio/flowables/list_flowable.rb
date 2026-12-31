# frozen_string_literal: true

module Arrolio
  module Flowables
    # Hanging-indent list. Each item has a marker column (fixed
    # width) and a body column (wraps under body, not marker).
    class ListFlowable < Flowable
      attr_reader :items, :kind, :marker_width, :body_indent,
                  :marker_indent, :item_spacing, :marker_scale,
                  :marker_line_spacing, :id

      def initialize(items, kind: :bullet, style: Style::Definition.new,
                     marker_width: 18.0, body_indent: 6.0,
                     marker_indent: 0.0, item_spacing: 0.0,
                     marker_scale: nil, marker_line_spacing: nil, id: nil)
        super(style: style)
        @id = id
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
          marker_boxes = emit_marker(marker, marker_x, cursor, width, context)
          body_boxes = []
          item_h = emit_list_item_body(body_flowables, body_x, cursor, width,
                                       context, body_boxes)
          cursor -= item_h
          if idx < @items.length - 1 && @item_spacing.positive?
            cursor -= @item_spacing
            item_h += @item_spacing
          end
          boxes.concat(marker_boxes.map do |box|
            with_list_structure(box, item_index: idx, label: true)
          end)
          boxes.concat(body_boxes.map do |box|
            with_list_structure(box, item_index: idx, label: false)
          end)
          consumed += item_h
        end

        [boxes, consumed + space_after]
      end

      def emit_marker(marker, x, y, width, context)
        if marker.is_a?(String)
          return [] if marker.empty?

          marker_flowable(marker, x, y, width, context)
            .emit(x, y, width, context).first
        elsif marker
          marker.emit(x, y, width, context).first
        else
          []
        end
      end

      def emit_list_item_body(flowables, x, y, width, context, boxes)
        cursor = y
        item_h = 0.0
        flowables.each do |flowable|
          fh = flowable.height(body_width(width), context)
          fboxes, = flowable.emit(x, cursor, body_width(width), context)
          boxes.concat(fboxes)
          cursor -= fh
          item_h += fh
        end
        item_h
      end

      def list_structure_id
        @id || 'list'
      end

      def with_list_structure(box, item_index:, label:)
        return box unless box.kind == :text || box.kind == :vertical_text

        structure = { list_id: list_structure_id, item_index: item_index }
        structure[:role] = :list_label if label
        data = box.data.merge(structure: structure)
        data[:role] = :list_label if label
        Output::PlacedBox.new(x: box.x, y: box.y, width: box.width,
                              height: box.height, kind: box.kind, data: data,
                              link_dest: box.link_dest)
      end

      def splittable?
        true
      end

      def do_split(width, remaining_height, context = nil)
        head_items = []
        tail_items = []
        used = 0.0
        available = remaining_height - space_before
        fitting = true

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
          # Head items are a contiguous prefix of the list: once an
          # item does not fit, every later item belongs to the tail
          # (the last item's discarded space-after must not let it
          # sneak into the head past an earlier overflowing item).
          if fitting && used + item_h <= available
            head_items << item
            used += item_h
          else
            fitting = false
            tail_items << item
          end
        end

        [build_list(head_items), build_list(tail_items)]
      end

      private

      def build_list(items)
        return nil if items.empty?

        self.class.new(items, kind: @kind, style: @style,
                              marker_width: @marker_width,
                              body_indent: @body_indent,
                              marker_indent: @marker_indent,
                              item_spacing: @item_spacing,
                              marker_scale: @marker_scale,
                              marker_line_spacing: @marker_line_spacing,
                              id: @id)
      end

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
