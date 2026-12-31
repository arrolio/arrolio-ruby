# frozen_string_literal: true

module Arrolio
  module TextLayout
    # One laid-out line: a list of PlacedRun tuples plus the
    # line's content width, target width, and alignment.
    class Line
      # +chunk_widths+ carries the width of each emission chunk
      # (text split after whitespace), computed by the BREAKER that
      # owns glyph measurement. The renderer advances by these
      # widths — it never measures, so layout and render cannot
      # drift apart (the source of the word-overlap and
      # measure-overflow bugs).
      PlacedRun = Struct.new(:run, :x_offset, :chunk_widths, keyword_init: true) do
        def freeze
          run.freeze
          super
        end
      end

      attr_reader :placed_runs, :width, :max_width, :align

      # +forced_break+ marks a line ended by a forced break (XSL-FO
      # linefeed / <br/>): like the last line of a paragraph, it is
      # not justified — text-align: justify stretches only the lines
      # the breaker wrapped itself.
      def initialize(placed_runs, width:, max_width:, align: :left, forced_break: false)
        @placed_runs = placed_runs.freeze
        @width = width.to_f
        @max_width = max_width.to_f
        @align = align
        @forced_break = forced_break ? true : false
        freeze
      end

      def forced_break?
        @forced_break
      end

      def empty?
        @placed_runs.empty?
      end

      def x_offset
        case @align
        when :center then ((@max_width - @width) / 2.0)
        when :right then (@max_width - @width)
        else 0.0
        end
      end

      def justified?
        @align == :justify && !@forced_break
      end

      # Negative when the line is overfull (TeX shrink): the
      # renderer compresses inter-word gaps. Clamping at zero made
      # compressed lines draw at natural width, past the measure.
      def justify_stretch
        return 0.0 unless justified?

        gaps = word_gap_count
        return 0.0 if gaps.zero?

        (@max_width - @width) / gaps.to_f
      end

      def ==(other)
        other.is_a?(self.class) &&
          placed_runs == other.placed_runs &&
          width == other.width &&
          max_width == other.max_width &&
          align == other.align &&
          forced_break? == other.forced_break?
      end

      alias eql? ==

      def hash
        [self.class, placed_runs, width, max_width, align, forced_break?].hash
      end

      private

      def word_gap_count
        @placed_runs.sum { |pr| pr.run.text.count(' ') }
      end
    end
  end
end
