# frozen_string_literal: true

module Arrolio
  module TextLayout
    # A candidate line-break position within a list of InlineRuns.
    class BreakOpportunity
      attr_reader :run_index, :char_offset, :width_before, :type, :hyphen_width

      def initialize(run_index:, char_offset:, width_before:, type:, hyphen_width: 0.0)
        @run_index = run_index
        @char_offset = char_offset
        @width_before = width_before.to_f
        @type = type
        @hyphen_width = hyphen_width.to_f
        freeze
      end

      def forced?
        @type == :forced
      end

      def soft?
        @type == :soft
      end

      # A dictionary-hyphenation point inside a word: the line ends with
      # a synthetic hyphen (+hyphen_width+ wide, measured in the run's
      # font) and the rest of the word continues on the next line.
      def hyphenated?
        @type == :hyphen
      end

      # The width the line reaches when it breaks here: the text before
      # the break plus the hyphen glyph a hyphenated break appends.
      def break_width
        @width_before + @hyphen_width
      end

      def ==(other)
        other.is_a?(self.class) &&
          run_index == other.run_index &&
          char_offset == other.char_offset &&
          width_before == other.width_before &&
          type == other.type &&
          hyphen_width == other.hyphen_width
      end

      alias eql? ==

      def hash
        [self.class, run_index, char_offset, width_before, type, hyphen_width].hash
      end

      class << self
        def each_in(runs, measurer:)
          return enum_for(:each_in, runs, measurer: measurer) unless block_given?

          yield new(run_index: 0, char_offset: 0, width_before: 0.0, type: :start)

          cumulative = 0.0
          runs.each_with_index do |run, run_index|
            text = run.text
            hyphen_points = hyphenation_points(run)
            hyphen_width = hyphen_points.empty? ? 0.0 : char_width(run, '-', measurer)
            i = 0
            while i < text.length
              if hyphen_points.key?(i)
                yield new(run_index: run_index, char_offset: i,
                          width_before: cumulative, type: :hyphen,
                          hyphen_width: hyphen_width)
              end

              ch = text[i]
              if ch == "\n"
                yield new(run_index: run_index, char_offset: i,
                          width_before: cumulative, type: :forced)
                i += 1
                next
              end

              if ch == ' '
                cumulative += char_width(run, ' ', measurer)
                yield new(run_index: run_index, char_offset: i + 1,
                          width_before: cumulative, type: :soft)
                i += 1
                next
              end

              if ch == '-' || ch == '—' || ch == '­'
                cumulative += char_width(run, ch, measurer)
                yield new(run_index: run_index, char_offset: i + 1,
                          width_before: cumulative, type: :soft)
                i += 1
                next
              end

              if ch == '​'
                yield new(run_index: run_index, char_offset: i,
                          width_before: cumulative, type: :soft)
                i += 1
                next
              end

              cumulative += char_width(run, ch, measurer)
              i += 1
            end
          end

          yield new(run_index: runs.length, char_offset: 0,
                    width_before: cumulative, type: :end)
        end

        private

        # Character offsets inside +run+'s words where dictionary
        # hyphenation allows a break, when the run's style opts in
        # (+hyphenate+ with a +hyphenation+ pattern set). Words are
        # whitespace-delimited within a run, matching the Knuth-Plass
        # item builder; the pattern set itself skips non-alphabetic
        # words (CJK, digits, punctuation).
        def hyphenation_points(run)
          style = run.style
          return {} unless style.hyphenate && style.hyphenation

          points = {}
          text = run.text
          cursor = 0
          while (match = /\S+/.match(text, cursor))
            word = match[0]
            word_start = match.begin(0)
            style.hyphenation.positions(word).each do |offset|
              points[word_start + offset] = true
            end
            cursor = match.end(0)
          end
          points
        end

        def char_width(run, char, measurer)
          measurer.width_of_run(
            char,
            font_size: run.style.font_size * run.font_size_scale,
            character_spacing: run.style.character_spacing,
            word_spacing: 0,
            font_name: run.style.font_name
          )
        end
      end
    end
  end
end
