# frozen_string_literal: true

module Arrolio
  module Hyphenation
    # A loaded set of TeX hyphenation patterns (Liang's algorithm) with the
    # minimum letters kept before and after a break. The patterns come from
    # a flavor's pattern file (the standard `hyphen.tex` `\patterns{...}`
    # block, optionally with a `\hyphenation{...}` exception list) so the
    # gem carries no language data:
    #
    #   patterns = Arrolio::Hyphenation::PatternSet.parse(File.read('hyphen.tex'))
    #   patterns.positions('characteristics')  # => character offsets
    #
    # A break at offset i splits the word before its i-th character and the
    # line ends with a hyphen. Deep-frozen: shareable read-only content.
    class PatternSet
      DEFAULT_LEFT = 2
      DEFAULT_RIGHT = 3
      DEFAULT_MIN_WORD = 5
      LETTERS = /\A[[:alpha:]]+\z/
      PATTERN_BLOCK = /\\patterns\s*\{(.*?)\}/m
      EXCEPTION_BLOCK = /\\hyphenation\s*\{(.*?)\}/m
      HYPHENMIN = /\\hyphenmin\s*\{(\d+)\}\s*\{(\d+)\}/
      LEFT_MIN = /\\lefthyphenmin\s*=?\s*(\d+)/
      RIGHT_MIN = /\\righthyphenmin\s*=?\s*(\d+)/

      attr_reader :left, :right, :min_word_length, :size

      # +source+ is the pattern file text (or a bare pattern list, one per
      # line). +left+/+right+ override the file's `\hyphenmin`.
      def self.parse(source, left: nil, right: nil, min_word_length: DEFAULT_MIN_WORD)
        text = source.to_s
        patterns = {}
        exceptions = {}
        PATTERN_BLOCK.match(text) do |block|
          block[1].each_line do |line|
            pattern = line.strip
            next if pattern.empty? || pattern.start_with?('\\')

            key, values = unpack(pattern)
            patterns[key] = values
          end
        end
        EXCEPTION_BLOCK.match(text) do |block|
          block[1].scan(/[[:alpha:]]+(?:-[[:alpha:]]+)*/).each do |word|
            exceptions[word.delete('-').downcase] = exception_offsets(word)
          end
        end
        file_left, file_right = file_minima(text)
        new(patterns: patterns, exceptions: exceptions,
            left: left || file_left, right: right || file_right,
            min_word_length: min_word_length)
      end

      # `.ach4t` → `['.acht', [0, 0, 0, 4, 0, 0]]`: the letters-only key
      # and the digit value between/before/after every letter.
      def self.unpack(pattern)
        key = String.new
        values = [0]
        pattern.each_char do |char|
          if char.between?('1', '9')
            values[-1] = char.to_i
          else
            key << char
            values << 0
          end
        end
        [key, values]
      end

      def self.exception_offsets(word)
        offsets = []
        word.each_char.reduce(0) do |position, char|
          if char == '-'
            offsets << position
            position
          else
            position + 1
          end
        end
        offsets
      end

      def self.file_minima(text)
        left = LEFT_MIN.match(text)
        right = RIGHT_MIN.match(text)
        min = HYPHENMIN.match(text)
        [
          left ? left[1].to_i : (min ? min[1].to_i : DEFAULT_LEFT),
          right ? right[1].to_i : (min ? min[2].to_i : DEFAULT_RIGHT)
        ]
      end

      def initialize(patterns:, exceptions: {}, left: DEFAULT_LEFT, right: DEFAULT_RIGHT,
                     min_word_length: DEFAULT_MIN_WORD)
        @patterns = patterns.freeze
        @exceptions = exceptions.freeze
        @left = left.to_i
        @right = right.to_i
        @min_word_length = min_word_length.to_i
        @size = @patterns.size
        @max_pattern = @patterns.keys.map(&:length).max || 0
        Ractor.make_shareable(self)
      end

      # Character offsets of +word+ where a line may break with a hyphen,
      # ascending. Only plain alphabetic words are hyphenated; an exception
      # word (listed with hyphens in the pattern file) wins over the patterns.
      def positions(word)
        return [] unless word.match?(LETTERS)
        return [] if word.length < @min_word_length

        if (offsets = @exceptions[word.downcase])
          return offsets.select { |offset| valid?(offset, word.length) }
        end

        # points are indexed on the dot-embedded ".word.": a break before
        # the word's i-th character reads points[i + 1].
        points = score(word.downcase)
        (1...word.length).select { |i| points[i + 1].odd? && valid?(i, word.length) }
      end

      private

      def valid?(offset, length)
        offset >= @left && (length - offset) >= @right
      end

      # Liang: dot-embed the word, take the maximum digit of every pattern
      # that matches at every position, and read the odd ranks as breaks.
      def score(word)
        text = ".#{word}."
        points = Array.new(text.length, 0)
        (0...text.length).each do |start|
          max_length = [@max_pattern, text.length - start].min
          (1..max_length).each do |length|
            values = @patterns[text[start, length]]
            next unless values

            values.each_with_index { |value, i| points[start + i] = [points[start + i], value].max }
          end
        end
        points
      end
    end
  end
end
