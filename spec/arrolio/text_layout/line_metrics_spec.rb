# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Arrolio::TextLayout::LineMetrics do
  let(:style) do
    Arrolio::Style::Definition.new(font_name: 'Times-Roman', font_size: 11,
                                   line_spacing: 1.2)
  end

  # Deterministic measurer with font-like vertical metrics and optional
  # ink bounds (ratios of the font size, per character).
  let(:measurer) do
    Struct.new(:font_name, :ink, keyword_init: true) do
      def ascender(font_size:) = font_size * 0.7
      def descender(font_size:) = -font_size * 0.2
      def line_height(font_size:, line_spacing: 1.2) = font_size * line_spacing

      def char_vertical_extent(char, font_size:)
        ratios = ink && ink[char]
        ratios && ratios.map { |ratio| ratio * font_size }
      end
    end.new(font_name: 'Times-Roman', ink: nil)
  end

  def placed(text, **options)
    Arrolio::TextLayout::Line::PlacedRun.new(
      run: Arrolio::InlineRun.new(text, style: style, **options),
      x_offset: 0.0, chunk_widths: []
    )
  end

  def line_of(*placed_runs)
    Arrolio::TextLayout::Line.new(placed_runs, width: 100.0, max_width: 100.0)
  end

  describe '.run_shift' do
    it 'shifts a subscript down by 0.25em' do
      run = Arrolio::InlineRun.new('LC', style: style, baseline_shift: :sub,
                                         font_size_scale: 0.7)
      shift, size = described_class.run_shift(run)
      expect(shift).to be_within(0.001).of(11 * 0.25)
      expect(size).to be_within(0.001).of(11 * 0.7)
    end

    it 'pushes a subscript clear of a descending base glyph' do
      ink_measurer = measurer.dup
      ink_measurer.ink = { 'p' => [0.5, 0.2] }
      base = Arrolio::InlineRun.new('p', style: style, math: true)
      sub = Arrolio::InlineRun.new('LC', style: style, baseline_shift: :sub,
                                         font_size_scale: 0.7, math: true)
      shift, = described_class.run_shift(sub, measurer: ink_measurer,
                                              base_run: base)
      expect(shift).to be_within(0.001).of((11 * 0.25) + (11 * 0.2))
    end

    it 'shifts a superscript up by 30% of the line-height' do
      run = Arrolio::InlineRun.new('1', style: style, baseline_shift: :sup,
                                        font_size_scale: 0.7)
      shift, = described_class.run_shift(run)
      expect(shift).to be_within(0.001).of(-(11 * 1.2 * 0.3))
    end

    it 'raises fractions 0.55em and lowers denominators 0.35em' do
      num = Arrolio::InlineRun.new('1', style: style,
                                        fraction_part: Arrolio::Content::InlineRun::FRACTION_NUMERATOR)
      den = Arrolio::InlineRun.new('2', style: style,
                                        fraction_part: Arrolio::Content::InlineRun::FRACTION_DENOMINATOR)
      expect(described_class.run_shift(num).first).to be_within(0.001).of(-(11 * 0.55))
      expect(described_class.run_shift(den).first).to be_within(0.001).of(11 * 0.35)
    end
  end

  describe '.run_extent' do
    it 'uses font metrics for text runs' do
      run = Arrolio::InlineRun.new('abc', style: style)
      above, below = described_class.run_extent(run, measurer)
      expect(above).to be_within(0.001).of(11 * 0.7)
      expect(below).to be_within(0.001).of(11 * 0.2)
    end

    it 'uses ink bounds for math runs when the font exposes them' do
      ink_measurer = measurer.dup
      ink_measurer.ink = { 'p' => [0.6, 0.2] }
      run = Arrolio::InlineRun.new('p', style: style, math: true)
      above, below = described_class.run_extent(run, ink_measurer)
      expect(above).to be_within(0.001).of(11 * 0.6)
      expect(below).to be_within(0.001).of(11 * 0.2)
    end

    it 'applies the shift to the ink extents' do
      ink_measurer = measurer.dup
      ink_measurer.ink = { 'L' => [0.5, 0.1] }
      run = Arrolio::InlineRun.new('L', style: style, baseline_shift: :sub,
                                        font_size_scale: 0.7, math: true)
      above, below = described_class.run_extent(run, ink_measurer)
      size = 11 * 0.7
      shift = 11 * 0.25
      expect(above).to be_within(0.001).of((size * 0.5) - shift)
      expect(below).to be_within(0.001).of((size * 0.1) + shift)
    end
  end

  describe '.line_extent' do
    it 'adds half-leading to the union of inline extents' do
      ink_measurer = measurer.dup
      ink_measurer.ink = { 'L' => [0.5, 0.1], 'C' => [0.5, 0.1] }
      base = placed('n', math: true)
      sub = placed('LC', math: true, baseline_shift: :sub, font_size_scale: 0.7)
      ascent, descent = described_class.line_extent(
        line_of(base, sub), measurer: ink_measurer, font_size: 11,
                            line_height: 13.2
      )
      leading = (13.2 - ((11 * 0.7) + (11 * 0.2))) / 2.0
      sub_shift = 11 * 0.25
      sub_below = ((0.7 * 11) * 0.1) + sub_shift
      expect(ascent).to be_within(0.001).of((11 * 0.7) + leading)
      expect(descent).to be_within(0.001).of(sub_below + leading)
    end

    it 'includes a superscript within the font ascent' do
      run = placed('1', baseline_shift: :sup, font_size_scale: 0.7)
      ascent, = described_class.line_extent(
        line_of(run), measurer: measurer, font_size: 11, line_height: 13.2
      )
      leading = (13.2 - ((11 * 0.7) + (11 * 0.2))) / 2.0
      sup_top = (0.7 * 11 * 0.7) + (11 * 1.2 * 0.3)
      expect(ascent).to be_within(0.001).of([11 * 0.7, sup_top].max + leading)
    end
  end
end
