# frozen_string_literal: true

module Arrolio
  module Flowables
    # A paragraph of flowing text. Selects a line-breaking strategy
    # based on the style's +line_break+ attribute (:greedy or
    # :knuth_plass). Both strategies produce TextLayout::Line[]
    # with the same shape, so the rest of the pipeline is agnostic.
    class TextFlowable < Flowable
      # Stacked math expressions (fractions, radicals, relational
      # operators) occupy a taller line slot, matching the reference's
      # MathML foreign-object boxes (TODO 90/96).
      MATH_LINE_FACTOR = 1.9

      attr_reader :runs, :measurer, :hanging_indent, :anchor_id
      def initialize(runs, style: Style::Definition.new, measurer: nil,
                     hanging_indent: 0.0, anchor_id: nil, role: nil,
                     structure: nil)
        super(style: style)
        @runs = Array(runs)
        @measurer = measurer || GlyphMeasurer.new(font_name: style.font_name)
        @hanging_indent = hanging_indent.to_f
        @anchor_id = anchor_id
        @role = role
        @structure = structure
      end

      def height(width, context = nil)
        return vertical_flowable.height(width, context) if vertical_writing?

        effective_width = width - @hanging_indent
        laid = laid_out(effective_width)
        line_metrics(laid).last.sum + space_before + space_after
      end

      def emit(x, y, width, context = nil)
        return vertical_flowable.emit(x, y, width, context) if vertical_writing?

        effective_width = width - @hanging_indent
        lines = laid_out(effective_width)
        ascents, heights = line_metrics(lines)
        text_height = heights.sum
        total = text_height + space_before + space_after
        return [[], total] if lines.empty?

        text_y = y - space_before
        box = Output::PlacedBox.text(
          x: x, y: text_y - text_height,
          width: width, height: text_height,
          lines: display_lines(lines), line_height: line_height,
          style: layout_style,
          hanging_indent: @hanging_indent, line_heights: heights,
          line_ascents: ascents,
          anchor_id: @anchor_id, role: structure_role,
          structure: @structure
        )
        [[box], total]
      end

      def splittable?
        !vertical_writing?
      end

      # Widows for keep-with-next predecessors: how many lines must
      # follow when the paragraph starts after a kept block — the
      # orphans count (at least 2 under the XSL-FO defaults), capped
      # by the paragraph's own line count.
      def min_keep_height(width, context = nil)
        return vertical_flowable.height(width, context) if vertical_writing?

        laid = laid_out(width - @hanging_indent)
        kept = orphans_count.clamp(1, [laid.length, 1].max)
        line_metrics(laid).last.first(kept).sum + space_before
      end

      def widows_count
        @style.widows ? @style.widows.to_i : 1
      end

      def orphans_count
        @style.orphans ? @style.orphans.to_i : 1
      end

      def do_split(width, remaining_height, _context = nil)
        lines = laid_out(width)
        heights = line_metrics(lines).last
        available = remaining_height - space_before
        head_count = 0
        used = 0.0
        heights.each do |h|
          break if used + h > available + 1e-6

          used += h
          head_count += 1
        end
        head_count = split_head_count(lines.length, head_count)

        head_lines = lines[0...head_count]
        tail_lines = lines[head_count..] || []

        head_runs = collect_runs(head_lines)
        tail_runs = collect_runs(tail_lines)

        head = head_runs.empty? ? nil : self.class.new(head_runs, style: @style, measurer: @measurer)
        tail = tail_runs.empty? ? nil : self.class.new(tail_runs, style: @style, measurer: @measurer)
        [head, tail]
      end

      # Semantic role of the emitted text block for PDF/UA structure
      # tagging (e.g. :heading1, :paragraph). Subclasses override;
      # nil lets the renderer infer the role from the box.
      def structure_role
        @role
      end

      private

      # XSL-FO orphans/widows: a break must leave at least +orphans+
      # lines before it and +widows+ lines after it; when the tail
      # would be too short the break moves earlier, and when even that
      # violates orphans the paragraph cannot split here.
      def split_head_count(line_count, head_count)
        return head_count if head_count >= line_count

        head_count = line_count - widows_count if line_count - head_count < widows_count
        head_count < orphans_count ? 0 : head_count
      end

      def laid_out(width)
        case layout_style.line_break
        when :knuth_plass
          layout_knuth_plass(width)
        else
          layout_greedy(width)
        end
      end

      def layout_greedy(width)
        TextLayout::Greedy.new(@runs, measurer: @measurer,
                                      width: width,
                                      align: layout_style.align).layout
      end

      def layout_knuth_plass(width)
        items = TextLayout::KnuthPlass::ItemBuilder.new(@runs, measurer: @measurer).build
        TextLayout::KnuthPlass::Breaker.new(
          items: items, line_widths: [width], runs: @runs,
          measurer: @measurer, align: layout_style.align
        ).layout
      end

      def vertical_writing?
        WritingMode::VERTICAL.include?(@style.writing_mode)
      end

      def rtl_writing?
        @style.writing_mode == WritingMode::RL_TB
      end

      def layout_style
        return @style unless rtl_writing? && @style.align == :left

        @style.with(align: :right)
      end

      def vertical_flowable
        VerticalTextFlowable.new(@runs, style: @style, measurer: @measurer,
                                        anchor_id: @anchor_id, role: @role,
                                        structure: @structure)
      end

      # RTL paragraph text is reversed for display via TextDirection when
      # its script is RTL; the line geometry (widths, alignment) was
      # already computed by the breaker on the logical text.
      def display_lines(lines)
        return lines unless rtl_writing?

        lines.map { |line| reverse_rtl_line(line) }
      end

      def reverse_rtl_line(line)
        placed = line.placed_runs.map do |item|
          run = item.run
          next item unless TextDirection.detect(run.text) == TextDirection::RTL

          reversed = InlineRun.new(
            TextDirection.reverse_for_rtl(run.text), style: run.style,
                                                     baseline_shift: run.baseline_shift,
                                                     font_size_scale: run.font_size_scale, href: run.href,
                                                     fraction_part: run.fraction_part, overline: run.overline,
                                                     radical: run.radical, math: run.math?
          )
          TextLayout::Line::PlacedRun.new(
            run: reversed, x_offset: item.x_offset,
            chunk_widths: [item.chunk_widths.to_a.sum]
          )
        end
        TextLayout::Line.new(placed, width: line.width,
                                     max_width: line.max_width,
                                     align: line.align,
                                     forced_break: line.forced_break?)
      end

      def line_height
        @measurer.line_height(font_size: @style.font_size,
                              line_spacing: @style.line_spacing)
      end

      # Per-line [ascents, heights] for a laid-out paragraph. Ordinary
      # lines follow the XSL-FO/FOP line box: the baseline sits
      # baseline_offset below the line top and the slot is line_height.
      # Lines carrying a stacked math operator/expression get the
      # taller stacked-math slot (TODO 90/96) with the baseline at the
      # slot bottom.
      def line_metrics(lines)
        base_offset = @measurer.baseline_offset(font_size: @style.font_size,
                                                line_height: line_height)
        ascents = []
        heights = []
        lines.each do |line|
          if stacked_math_line?(line)
            height = line_height * MATH_LINE_FACTOR
            heights << height
            ascents << (base_offset + (height - line_height))
          else
            heights << line_height
            ascents << base_offset
          end
        end
        [ascents, heights]
      end

      # A stacked-math line: relational operators (the reference stacks
      # those) or a stacked fraction / radical (the parts need the
      # taller slot).
      def stacked_math_line?(line)
        line.placed_runs.any? do |placed|
          placed.run.fraction_part ||
            placed.run.text.match?(/\u2264|\u2265|\u00d7|\u00f7|\u00b1|\u2212|\u2260|\+\d/)
        end
      end

      # Rebuilds a run list from laid-out lines. A line break
      # consumes the inter-word glue, and placed runs don't carry it,
      # so a separator is re-inserted at each line boundary —
      # otherwise re-layout glues the boundary words together
      # ("…increasing and" + "decreasing loads."). Hyphen breaks
      # already join their words; they must not gain a space.
      def collect_runs(lines)
        runs = []
        lines.each do |line|
          first = line.placed_runs.first&.run
          runs << InlineRun.new(' ', style: first.style) if separator_needed?(runs.last, first)
          line.placed_runs.each { |pr| runs << pr.run }
        end
        runs
      end

      def separator_needed?(last_run, first_run)
        return false if last_run.nil? || first_run.nil?
        return false if last_run.text.end_with?('-')
        return false if last_run.text.match?(/\s\z/) || first_run.text.match?(/\A\s/)

        true
      end
    end
  end
end
