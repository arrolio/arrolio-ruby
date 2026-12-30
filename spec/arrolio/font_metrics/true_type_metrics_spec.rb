# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Arrolio::FontMetrics::TrueTypeMetrics do
  def font_path
    Dir.glob(File.expand_path('~/.fontist/fonts/{Arial,Times New Roman}*.ttf')).first
  end

  before do
    skip 'no fontist-managed TTF installed' unless font_path
  end

  let(:path) { font_path }
  let(:metrics) { described_class.from_file('Probe', path) }

  describe '#ascender and #descender' do
    it 'follows the FOP OS/2-typo-then-hhea rule' do
      # OS/2 typographic metrics are preferred when sane (ascender > 0
      # and the total span does not exceed the em).
      expect(metrics.ascender(font_size: 11)).to be_positive
      expect(metrics.descender(font_size: 11)).to be_negative
      span = metrics.ascender(font_size: 11) - metrics.descender(font_size: 11)
      expect(span).to be <= 11.0 + 0.001
    end
  end

  describe '#char_vertical_extent' do
    it 'returns the glyph outline bounds as positive baseline distances' do
      above, below = metrics.char_vertical_extent('p', font_size: 11)
      expect(above).to be > 0
      expect(below).to be > 0 # p descends below the baseline
    end

    it 'returns nil for a character with no outline (space)' do
      expect(metrics.char_vertical_extent(' ', font_size: 11)).to be_nil
    end

    it 'scales with the font size' do
      small = metrics.char_vertical_extent('H', font_size: 10)
      large = metrics.char_vertical_extent('H', font_size: 20)
      expect(large[0]).to be_within(0.01).of(small[0] * 2)
    end
  end
end
