# frozen_string_literal: true

module Arrolio
  module TextLayout
    # Vertical geometry of inline runs and laid-out lines, following
    # the XSL-FO / FOP line-box model: a line box is the union of
    # its inline content extents (ascent above and descent below the
    # baseline) plus half-leading derived from the block's line-height
    # and font vertical metrics.
    #
    # Text runs contribute their font's ascender/descender metrics.
    # Math runs came from a MathML foreign object in XSL-FO, whose
    # inline box is the formula's rendered ink bounding box: their
    # extents come from glyph outline bounds. Subscripts below a base
    # glyph that descends (p, g, y) shift down by the base's depth, the
    # MathML/TeX subscript placement rule.
    #
    # The shift constants are the single source of truth shared with
    # Renderer::Pdf, which draws the runs at the same offsets.
    module LineMetrics
      SUB_SHIFT = 0.25            # em below the baseline
      SUP_SHIFT = 0.3             # fraction of the line-height above the baseline
      FRACTION_NUM_SHIFT = 0.55   # em above the baseline
      FRACTION_DEN_SHIFT = 0.35   # em below the baseline
      OVERLINE_RISE = 0.85        # em above the baseline
      RADICAL_RISE = 0.9          # em above the baseline

      module_function

      # [downward_shift_pt, font_size_pt] for a placed run. +base_run+
      # is the preceding run on the same line (subscript base depth).
      def run_shift(run, measurer: nil, base_run: nil)
        base = run.style.font_size.to_f
        shift = 0.0
        if run.fraction_part == Content::InlineRun::FRACTION_NUMERATOR
          shift -= base * FRACTION_NUM_SHIFT
        elsif run.fraction_part == Content::InlineRun::FRACTION_DENOMINATOR
          shift += base * FRACTION_DEN_SHIFT
        end
        case run.baseline_shift
        when Content::InlineRun::BASELINE_SUB
          shift += base * SUB_SHIFT
          shift += base_depth(base_run, measurer) if base_run && measurer
        when Content::InlineRun::BASELINE_SUP
          # XSL-FO baseline-shift percentage: relative to the line-height.
          shift -= base * run.style.line_spacing.to_f * SUP_SHIFT
        end
        [shift, base * run.font_size_scale.to_f]
      end

      # Content ascent and descent (positive distances from the
      # baseline) of one placed run.
      def run_extent(run, measurer, base_run: nil)
        shift, size = run_shift(run, measurer: measurer, base_run: base_run)
        ink = run.math? ? ink_extent(run, measurer, size) : nil
        if ink
          above, below = ink
        else
          run_measurer = measurer_for(run, measurer)
          above = run_measurer.ascender(font_size: size)
          below = -run_measurer.descender(font_size: size)
        end
        if run.overline || run.radical
          above = [above, size * OVERLINE_RISE, size * RADICAL_RISE].max
        end
        [above - shift, below + shift]
      end

      # [ascent, descent] of a laid-out line relative to its baseline,
      # including half-leading. +measurer+ and +font_size+ describe
      # the paragraph's base font.
      def line_extent(line, measurer:, font_size:, line_height:)
        base_asc = measurer.ascender(font_size: font_size)
        base_desc = -measurer.descender(font_size: font_size)
        max_above = base_asc
        max_below = base_desc
        previous_run = nil
        line.placed_runs.each do |placed|
          run = placed.run
          above, below = run_extent(run, measurer, base_run: previous_run)
          max_above = above if above > max_above
          max_below = below if below > max_below
          previous_run = run
        end
        leading = (line_height.to_f - (base_asc + base_desc)) / 2.0
        [max_above + leading, max_below + leading]
      end

      # Ink depth of a base glyph below the baseline (positive), used
      # to push a subscript clear of a descending base.
      def base_depth(base_run, measurer)
        ink = ink_extent(base_run, measurer, base_run_font_size(base_run))
        ink ? ink[1] : 0.0
      end

      def base_run_font_size(run)
        run.style.font_size.to_f * run.font_size_scale.to_f
      end

      # [above, below] ink bounds of the run's characters at +size+,
      # or nil when the font metrics expose no glyph outlines.
      def ink_extent(run, measurer, size)
        run_measurer = measurer_for(run, measurer)
        above = nil
        below = nil
        run.text.to_s.each_char do |char|
          next if char.match?(/\s/)

          extent = run_measurer.char_vertical_extent(char, font_size: size)
          next unless extent

          above = extent[0] if above.nil? || extent[0] > above
          below = extent[1] if below.nil? || extent[1] > below
        end
        above.nil? ? nil : [above, below || 0.0]
      end

      def measurer_for(run, base_measurer)
        font_name = run.style.font_name
        return base_measurer if font_name.nil? || font_name == base_measurer.font_name

        GlyphMeasurer.new(font_name: font_name)
      end
    end
  end
end
