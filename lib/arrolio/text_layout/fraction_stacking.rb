# frozen_string_literal: true

module Arrolio
  module TextLayout
    # Stacked fractions shared by the line breakers (greedy and
    # Knuth-Plass). The item builder lays the numerator and denominator runs
    # out sequentially; this folds each denominator back over its numerator
    # (both centred on the wider one) and pulls the rest of the line left by
    # the space the fold frees. The renderer then only draws the bar.
    module FractionStacking
      private

      def stack_fraction_parts(placed)
        index = 0
        while index < placed.size
          unless placed[index].run.fraction_part == :numerator
            index += 1
            next
          end
          numerator_start = index
          index += 1 while index < placed.size && placed[index].run.fraction_part == :numerator
          denominator_start = index
          unless placed[denominator_start]&.run&.fraction_part == :denominator
            next
          end
          index += 1 while index < placed.size && placed[index].run.fraction_part == :denominator
          fold_fraction(placed, numerator_start, denominator_start, index)
        end
      end

      def fold_fraction(placed, numerator_start, denominator_start, denominator_stop)
        numerator = placed[numerator_start...denominator_start]
        denominator = placed[denominator_start...denominator_stop]
        n_x1 = numerator.first.x_offset.to_f
        n_width = placed_extent(numerator)
        d_x1 = denominator.first.x_offset.to_f
        d_width = placed_extent(denominator)
        fraction_width = [n_width, d_width].max
        shift_placed(numerator, (fraction_width - n_width) / 2.0)
        shift_placed(denominator, n_x1 + ((fraction_width - d_width) / 2.0) - d_x1)
        pull = (d_x1 + d_width) - (n_x1 + fraction_width)
        shift_placed(placed[denominator_stop..] || [], -pull) if pull.positive?
      end

      def placed_extent(runs)
        return 0.0 if runs.empty?

        runs.last.x_offset.to_f + runs.last.chunk_widths.to_a.sum.to_f - runs.first.x_offset.to_f
      end

      def shift_placed(runs, delta)
        return if delta.zero?

        runs.each { |placed| placed.x_offset = placed.x_offset.to_f + delta }
      end
    end
  end
end
