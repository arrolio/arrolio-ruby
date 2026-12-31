# frozen_string_literal: true

module Arrolio
  module TextLayout
    # First-fit greedy line breaker. FOP's default. Linear time.
    class Greedy
      include FractionStacking

      attr_reader :runs, :measurer, :width, :align

      def initialize(runs, measurer:, width:, align: :left)
        @runs = runs
        @measurer = measurer
        @width = width.to_f
        @align = align
      end

      def layout
        opps = opportunities
        return [] if opps.empty? || opps.length == 1

        lines = []
        line_start = 0
        i = 1
        while i < opps.length
          opp = opps[i]
          prev = opps[i - 1]

          if opp.forced?
            emit_line(lines, opps, line_start, i, prev.width_before, forced: true)
            # The next line starts right after the newline character:
            # the opportunity list has no entry at that character
            # offset (the next one is the space after the first word),
            # so insert the continuation's start marker here.
            opps.insert(i + 1, BreakOpportunity.new(
                                 run_index: opp.run_index,
                                 char_offset: opp.char_offset + 1,
                                 width_before: opp.width_before,
                                 type: :start
                               ))
            line_start = i + 1
            i += 2
            next
          end

          if overflows?(opps, line_start, opp) && i - line_start > 1
            break_idx = break_index(opps, line_start, i)
            if break_idx
              emit_line(lines, opps, line_start, break_idx, opps[break_idx].width_before)
              line_start = break_idx
              i = break_idx + 1
              next
            end
          end
          i += 1
        end

        emit_final_line(lines, opps, line_start) unless lines_built_complete?(opps, line_start)
        lines
      end

      private

      def opportunities
        BreakOpportunity.each_in(@runs, measurer: @measurer).to_a
      end

      # A dictionary hyphenation opportunity is only a candidate break:
      # it never triggers the overflow check itself, so a word that fits
      # the remaining measure is never split. The word boundary (space
      # or end) overflows instead and #break_index then consults the
      # hyphenation points inside that word.
      def overflows?(opps, line_start, opp)
        return false if opp.hyphenated?

        line_width(opps, line_start, opp) > @width
      end

      def line_width(opps, line_start, opp)
        opp.break_width - opps[line_start].width_before
      end

      # The opportunity that ends the line when +opp_index+ (a structural
      # break) overflows the measure: the latest opportunity whose line
      # fits — including a hyphenation point inside the overflowing word.
      # When nothing fits (a single unbreakable word wider than the
      # measure), the latest non-hyphenation opportunity is used so the
      # plain greedy progress is preserved.
      def break_index(opps, line_start, opp_index)
        (opp_index - 1).downto(line_start + 1) do |idx|
          return idx if line_width(opps, line_start, opps[idx]) <= @width
        end
        (opp_index - 1).downto(line_start + 1) do |idx|
          return idx unless opps[idx].hyphenated?
        end
        nil
      end

      def emit_line(lines, opps, start_idx, end_idx, _line_width, forced: false)
        placed = build_placed_runs(opps, start_idx, end_idx)
        width_used = opps[end_idx].break_width - opps[start_idx].width_before
        lines << Line.new(placed, width: width_used,
                                  max_width: @width, align: @align,
                                  forced_break: forced)
      end

      def emit_final_line(lines, opps, line_start)
        last = opps.last
        prev_w = line_start.positive? ? opps[line_start - 1].width_before : 0.0
        return if last.width_before <= prev_w && !lines.empty?

        emit_line(lines, opps, line_start, opps.length - 1, last.width_before)
      end

      def lines_built_complete?(opps, line_start)
        line_start >= opps.length - 1
      end

      def build_placed_runs(opps, start_idx, end_idx)
        return [] if start_idx >= end_idx

        start_opp = opps[start_idx]
        end_opp = opps[end_idx] || opps.last
        start_run = start_opp.run_index
        start_off = start_opp.char_offset
        end_run = end_opp.run_index
        end_off = end_opp.char_offset

        placed = []
        x_offset = 0.0
        (start_run..end_run).each do |run_idx|
          next unless run_idx < @runs.length

          run = @runs[run_idx]
          s_off = run_idx == start_run ? start_off : 0
          e_off = run_idx == end_run ? end_off : run.text.length
          next if s_off >= e_off

          slice = run.text[s_off, e_off - s_off]
          next if slice.nil? || slice.empty?

          # A dictionary-hyphenated break appends the hyphen glyph to
          # the prefix on this line; the next line starts at the break
          # offset and completes the word.
          slice = "#{slice}-" if end_opp.hyphenated? && run_idx == end_run

          # Keep every run attribute: a sliced run is the same run
          # (sub/superscript shift and scale, hyperlink, stacked
          # fraction part, radical vinculum).
          sub_run = InlineRun.new(slice, style: run.style,
                                         baseline_shift: run.baseline_shift,
                                         font_size_scale: run.font_size_scale,
                                         href: run.href,
                                         fraction_part: run.fraction_part,
                                         overline: run.overline,
                                         radical: run.radical,
                                         math: run.math?)
          placed << Line::PlacedRun.new(run: sub_run, x_offset: x_offset,
                                        chunk_widths: chunk_widths(run, slice))
          x_offset += sub_run.width(@measurer)
        end
        stack_fraction_parts(placed)
        placed
      end

      # Width of each emission chunk (text split after
      # whitespace) — the same chunking the renderer uses. The
      # breaker owns measurement; the renderer advances by these.
      def chunk_widths(run, slice)
        font = run.style.font_name
        size = run.style.font_size * run.font_size_scale
        slice.split(/(?<=\s)(?=\S)/).map do |chunk|
          @measurer.width_of_run(chunk, font_size: size,
                                        character_spacing: run.style.character_spacing,
                                        word_spacing: 0, font_name: font)
        end
      end
    end
  end
end
