# frozen_string_literal: true

module Arrolio
  module Typography
    # Vertical bidi / rotated-Latin run grouping: classifies characters
    # into upright Han/Kana/Hangul or rotated Latin/digit/RTL runs so
    # mixed vertical lines keep Latin words and Arabic/Hebrew words
    # together as rotated runs (UAX #50).
    module VerticalBidi
      Run = Struct.new(:text, :script, :rotated, keyword_init: true) do
        def initialize(*)
          super
          self.text = text.to_s
          self.script = script&.to_sym
          self.rotated = rotated ? true : false
          freeze
        end
      end

      module_function

      def script(char)
        base = VerticalForms.base_char(char)
        cp = base.empty? ? 0 : base.ord
        return :kana if cp.between?(0x3040, 0x30FF)
        return :han if [0x2E80..0x9FFF, 0xF900..0xFAFF,
                        0x20000..0x3FFFF].any? { |range| range.cover?(cp) }
        return :hangul if cp.between?(0xAC00, 0xD7AF)
        return :rtl if cp.between?(0x0590, 0x05FF) || cp.between?(0x0600, 0x06FF)
        return :latin if base.match?(/\A[A-Za-z0-9\u00C0-\u024F\u0370-\u03FF\u0400-\u04FF]\z/)

        :other
      end

      def upright_script?(name)
        [:han, :kana, :hangul].include?(name)
      end

      def rotated_char?(char)
        !upright_script?(script(char))
      end

      # Groups text into consecutive runs of upright and rotated
      # characters. Rotated runs include Latin, digits, RTL scripts and
      # punctuation/symbols that follow the rotated orientation.
      def group(text)
        runs = []
        VerticalForms.clusters(text.to_s).each do |cluster|
          rotated = rotated_char?(cluster)
          script = script(cluster)
          if merge_run?(runs.last, rotated, script)
            runs.last.text << cluster
          else
            runs << Run.new(text: cluster.dup, script: script, rotated: rotated)
          end
        end
        runs
      end

      def merge_run?(last_run, rotated, script)
        return false unless last_run && last_run.rotated == rotated
        return true unless rotated

        last_run.script == script || last_run.script == :other || script == :other
      end
    end
  end
end
