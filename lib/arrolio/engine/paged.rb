# frozen_string_literal: true

module Arrolio
  module Engine
    # Two-pass page-flow driver.
    class Paged
      attr_reader :layout_spec, :flowables, :pages, :context

      def initialize(layout_spec:, flowables:, annotations: [])
        @layout_spec = layout_spec
        @flowables = flowables
        @annotations = Array(annotations)
        @pages = []
      end

      # Emits the typed Paged Stream Model for the last layout pass.
      def to_psm(document: {})
        Psm::Emitter.emit(@pages, document: document, layout_spec: @layout_spec)
      end

      def layout
        @pages = []
        @page_count_opened = 0
        @footnote_page_map = {}
        @prev_space_after = 0.0
        context = FlowContext.new(layout_spec: @layout_spec, page_number: 1)
        pending = @flowables.dup
        page_state = open_page(context)

        until pending.empty?
          flowable = pending.shift

          if flowable.is_a?(Flowables::PageSequenceStart)
            @current_role = flowable.role
            @current_header = flowable.header_template
            @current_footer = flowable.footer_template
            @current_header_align = flowable.header_align
            @current_footer_align = flowable.footer_align
            unless page_state.fresh && page_state.body_boxes.empty?
              page_state = open_page(context)
            end
            page_state = start_on_page(flowable.start_on, page_state, context)
            page_state.role = @current_role
            page_state.header = @current_header
            page_state.footer = @current_footer
            page_state.header_align = @current_header_align
            page_state.footer_align = @current_footer_align
            page_state.title_template = flowable.title_template
            @title_template = nil
            @prev_space_after = 0.0
            next
          end

          if flowable.is_a?(Flowables::PageBreak)
            page_state = open_page(context)
            @prev_space_after = 0.0
            next
          end

          if flowable.is_a?(Flowables::FootnoteMarkerFlowable)
            key = flowable.footnote.id || flowable.footnote.marker
            @footnote_page_map[key] ||= page_state.page_number
            reserve_footnote(page_state, flowable)
            next
          end

          if flowable.is_a?(Flowables::IndexTermFlowable)
            page_state = place_index_term(page_state, flowable, context)
            next
          end

          page_state = open_page(context) if flowable.page_break_before? && @pages.any? && !page_state.fresh
          if page_state.frame.full?
            page_state = advance_column_or_open_page(page_state, context)
          end

          page_state.frame.width
          page_state = whole_move_page(flowable, page_state, context)

          page_state = keep_with_next_page(flowable, pending, page_state, context)

          if flowable.is_a?(Flowables::HeadingFlowable)
            context.record_heading(number: flowable.number,
                                   title: flowable.title,
                                   level: flowable.level,
                                   page_number: page_state.page_number,
                                   id: flowable.id)
          end

          page_state.fresh = false
          page_state = place(page_state, flowable, context, pending)
        end

        @context = context
        context.page_count = @pages.length
        finalize_pages(context)
        @pages
      end

      private

      # Returns the page state that content was last placed on — a
      # whole-flowable move to a fresh page must propagate, or the
      # caller keeps filling the old page and content falls out of
      # document order.
      def place(page_state, flowable, context, pending, moved_page: false)
        frame = page_state.frame
        width = frame.width

        if flowable.fit_height(width, context) <= frame.remaining_height
          emit(page_state, flowable, context)
          @prev_space_after = flowable.space_after.to_f
          return page_state
        end

        unless flowable.splittable?
          emit(page_state, flowable, context)
          @prev_space_after = flowable.space_after.to_f
          return page_state
        end

        # The incoming flowable's space-before collapses with the
        # previous space-after (see #emit): its emitted consumption is
        # reduced by +overlap+, so the height budget for the split is
        # the remaining height plus that overlap.
        overlap = MarginCollapse.overlap(@prev_space_after, flowable.space_before)
        head, tail = flowable.split(width, frame.remaining_height + overlap, context)
        if head
          emit(page_state, head, context)
          @prev_space_after = head.space_after.to_f
          pending.unshift(tail) if tail
          return page_state
        end
        if moved_page
          # Already on a fresh page and still no fitting head — the
          # first unsplittable chunk exceeds a full page. Draw it
          # (overflowing) rather than dropping content or looping.
          emit(page_state, flowable, context)
          @prev_space_after = flowable.space_after.to_f
          return page_state
        end

        # The flowable's first chunk does not fit the remainder;
        # retry in the next column / fresh page where it can split properly.
        @prev_space_after = 0.0
        place(advance_column_or_open_page(page_state, context),
              flowable, context, pending, moved_page: true)
      end

      # FOP lays footnote bodies in a page-bottom area: the page's
      # usable body height shrinks by the footnote block, so later
      # flowables split or move as if the page were shorter. The
      # reservation is cumulative as markers are seen on the page;
      # the zone gap and the separator gap are charged once per page.
      def reserve_footnote(page_state, marker)
        return if page_state.footnotes.include?(marker.footnote)

        width = page_state.frame.width
        zone_gap = if page_state.footnotes.empty?
                     Flowables::FootnoteMarkerFlowable::ZONE_GAP +
                       Flowables::FootnoteMarkerFlowable.separator_gap(@layout_spec)
                   else
                     0.0
                   end
        page_state.footnotes << marker.footnote
        amount = zone_gap + marker.height(width)
        page_state.frames.each { |frame| frame.reserve!(amount) }
      end

      def emit(page_state, flowable, context)
        frame = page_state.frame
        x = frame.x
        y_top = frame.cursor_y

        overlap = MarginCollapse.overlap(@prev_space_after, flowable.space_before)
        # XSL-FO discards the space-before of the first block on a page
        # when the page break was not forced: absorb the whole
        # space-before into the origin so the block's ink starts at the
        # page top and the margin is not charged again in the frame.
        if page_state.discard_space_before && page_state.body_boxes.empty?
          overlap = flowable.space_before.to_f
        end
        adjusted_y = y_top + overlap

        boxes, consumed = flowable.emit(x, adjusted_y, frame.width, context)
        page_state.body_boxes.concat(boxes)
        frame.consume!(consumed - overlap)
        page_state.placed_flowables << flowable unless @rebalancing
      end

      def open_page(context, discard_space_before: false)
        @page_count_opened = (@page_count_opened || 0) + 1
        page_number = @page_count_opened
        template = @layout_spec.page_template_for(page_number)
        template.body_region

        frames = build_page_frames(template)
        context.page_number = page_number

        state = OpenPage.new(
          template: template,
          page_number: page_number,
          frame: frames.first,
          frames: frames,
          frame_index: 0,
          placed_flowables: [],
          body_boxes: [],
          fresh: true,
          role: @current_role || :body,
          header: @current_header,
          footer: @current_footer,
          header_align: header_align_for(page_number),
          footer_align: @current_footer_align || :center,
          footnotes: [],
          discard_space_before: discard_space_before
        )
        @pages << state
        state
      end

      # XSL-FO force-page-count parity: a sequence that must start on an
      # odd or even page gets blank pages (no header, footer or title)
      # inserted before its first page.
      def start_on_page(start_on, page_state, context)
        return page_state unless start_on

        until start_on == :even ? page_state.page_number.even? : page_state.page_number.odd?
          page_state.header = nil
          page_state.footer = nil
          page_state.title_template = nil
          page_state = open_page(context)
        end
        page_state
      end

      # keep-together: an atomic flowable taller than the page
      # remainder (but not the whole page) moves intact.
      def whole_move_page(flowable, page_state, context)
        width = page_state.frame.width
        natural = flowable.height(width, context)
        return page_state if !flowable.keep_together? ||
                             flowable.fit_height(width, context) <= page_state.frame.remaining_height ||
                             natural > page_state.frame.height

        @prev_space_after = 0.0
        advance_column_or_open_page(page_state, context)
      end

      # XSL-FO keep-with-next: the keep CHAIN — consecutive
      # keep-with-next flowables plus the next flowable's minimum
      # height — moves to a fresh page when it would not fit (an
      # orphaned heading above a moved figure; a term number
      # without its definition's first paragraph).
      def keep_with_next_page(flowable, pending, page_state, context)
        return page_state unless flowable.keep_with_next? && pending.first

        width = page_state.frame.width
        chain_h = flowable.height(width, context)
        return page_state if chain_h > page_state.frame.remaining_height

        pending.each do |next_flowable|
          chain_h += if next_flowable.keep_with_next?
                       next_flowable.height(width, context)
                     else
                       next_flowable.min_keep_height(width, context)
                     end
          if chain_h > page_state.frame.remaining_height
            @prev_space_after = 0.0
            return advance_column_or_open_page(page_state, context)
          end
          break unless next_flowable.keep_with_next?
        end
        page_state
      end

      # Pick header alignment based on page parity. Even pages
      # have left-aligned headers; odd pages have right-aligned
      # headers (matches the XSL-FO convention used by every
      # flavor: insertHeaderEven left, insertHeaderOdd right).
      def header_align_for(page_number)
        explicit = @current_header_align
        return explicit if explicit
        return :left if page_number.even?

        :right
      end

      def build_page_frames(template)
        body = template.body_region
        if template.multi_column?
          width = template.resolved_column_width
          (0...template.columns).map do |index|
            Frame.new(x: template.column_x(index), y: body.y,
                      width: width, height: body.height)
          end
        else
          [Frame.new(x: body.x, y: body.y, width: body.width, height: body.height)]
        end
      end

      def advance_column?(page_state)
        return false if page_state.frames.nil?
        return false if page_state.frame_index >= page_state.frames.length - 1

        page_state.frame_index += 1
        page_state.frame = page_state.frames[page_state.frame_index]
        @prev_space_after = 0.0
        true
      end

      def advance_column_or_open_page(page_state, context)
        return page_state if advance_column?(page_state)

        open_page(context, discard_space_before: true)
      end

      def place_index_term(page_state, flowable, context)
        if page_state.frame.full?
          page_state = advance_column_or_open_page(page_state, context)
          @prev_space_after = 0.0
        end
        context.record_index_term(term: flowable.term,
                                  page_number: page_state.page_number,
                                  see_also: flowable.see_also)
        page_state
      end

      def rebalance_last_page(state, context)
        template = state.template
        return unless template.multi_column? && template.column_balance
        return if state.placed_flowables.empty? || !state.footnotes.empty?

        frames = build_page_frames(template)
        width = template.resolved_column_width
        queue = state.placed_flowables.dup
        heights = queue.map { |f| [f.height(width, context), 0.0].max }
        total = heights.sum
        target = [total / frames.length.to_f, 1.0].max
        state.body_boxes = []
        @rebalancing = true
        context.page_number = state.page_number
        frames.each_with_index do |frame, frame_index|
          last_column = frame_index == frames.length - 1
          prev_after = 0.0
          until queue.empty?
            flowable = queue.first
            height = flowable.height(width, context)
            used = frame.consumed
            break if !last_column && used.positive? && used + height > target + 0.5

            if height <= frame.remaining_height + 0.001
              queue.shift
              prev_after = emit_balanced(frame, state, flowable, context, prev_after)
            else
              overlap = MarginCollapse.overlap(prev_after, flowable.space_before)
              head, tail = flowable.split(width, frame.remaining_height + overlap, context)
              if head
                queue.shift
                prev_after = emit_balanced(frame, state, head, context, prev_after)
                queue.unshift(tail) if tail
                break if tail
              else
                break unless last_column

                queue.shift
                prev_after = emit_balanced(frame, state, flowable, context, prev_after)
              end
            end
            break if frame.full?
          end
        end
        until queue.empty?
          flowable = queue.shift
          state.body_boxes.concat(flowable.emit(frames.last.x, frames.last.y + frames.last.height,
                                                width, context).first)
        end
      ensure
        @rebalancing = false
      end

      def emit_balanced(frame, state, flowable, context, prev_after)
        overlap = MarginCollapse.overlap(prev_after, flowable.space_before)
        adjusted_y = frame.cursor_y + overlap
        boxes, consumed = flowable.emit(frame.x, adjusted_y, frame.width, context)
        state.body_boxes.concat(boxes)
        frame.consume!(consumed - overlap)
        flowable.space_after.to_f
      end

      def finalize_pages(context = nil)
        total = @pages.length
        last_state = @pages.last
        rebalance_last_page(last_state, context) if context && last_state
        built = @pages.map do |state|
          template = state.template
          body = template.body_region
          region = Output::Region.new(
            name: :body,
            x: body.x, y: body.y, width: body.width, height: body.height,
            placed_boxes: state.body_boxes
          )
          Output::Page.new(
            number: state.page_number,
            template_name: template.name,
            template_role: state.role,
            page_size: template.page_size,
            regions: { body: region },
            header_text: format_text(state.header, state.page_number, total),
            footer_text: format_text(state.footer, state.page_number, total),
            header_align: state.header_align,
            footer_align: state.footer_align,
            footnotes: state.footnotes,
            title_text: state.title_template
          )
        end
        @pages.replace(built)
        apply_annotations
      end

      def apply_annotations
        return if @annotations.empty?

        placed = AnnotationPlacer.new(layout_spec: @layout_spec, pages: @pages,
                                      annotations: @annotations).place
        return if placed.empty?

        @pages.replace(@pages.map do |page|
          annotations = placed[page.number]
          next page if annotations.nil? || annotations.empty?

          Output::Page.new(
            number: page.number, template_name: page.template_name,
            template_role: page.template_role, page_size: page.page_size,
            regions: page.regions, static_regions: page.static_regions,
            header_text: page.header_text, footer_text: page.footer_text,
            header_align: page.header_align, footer_align: page.footer_align,
            footnotes: page.footnotes, title_text: page.title_text,
            annotations: annotations
          )
        end)
      end

      def format_text(template_text, current, total)
        return nil if template_text.nil?

        text = template_text.to_s.gsub('%d', current.to_s)
        total.nil? ? text : text.gsub('%p', total.to_s)
      end
    end

    OpenPage = Struct.new(:template, :page_number, :frame, :frames,
                          :frame_index, :placed_flowables, :body_boxes,
                          :fresh, :role, :header, :footer,
                          :header_align, :footer_align, :footnotes,
                          :title_template, :discard_space_before,
                          keyword_init: true)
  end
end
