# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Arrolio::Hyphenation do
  describe Arrolio::Hyphenation::PatternSet do
    let(:patterns_text) do
      <<~TEX
        \\hyphenmin{2}{3}
        \\patterns{
        a1b
        c1d
        }
        \\hyphenation{knick-knack}
      TEX
    end
    let(:set) { described_class.parse(patterns_text) }

    it 'unpacks a pattern into its letters and digit values' do
      expect(described_class.unpack('.ach4t')).to eq(['.acht', [0, 0, 0, 0, 4, 0]])
      expect(described_class.unpack('a1b')).to eq(['ab', [0, 1, 0]])
    end

    it 'reads the hyphen minima from the file, overridable by the caller' do
      expect([set.left, set.right]).to eq([2, 3])
      overridden = described_class.parse(patterns_text, left: 1, right: 4)
      expect([overridden.left, overridden.right]).to eq([1, 4])
    end

    it 'returns the break offsets a pattern licenses, within the minima' do
      expect(set.positions('xxabxx')).to eq([3])
      expect(set.positions('xxabx')).to eq([])
      expect(set.positions('abcde')).to eq([])
      expect(set.positions('abcdef')).to eq([3])
    end

    it 'applies an exception word over the patterns' do
      expect(set.positions('knickknack')).to eq([5])
    end

    it 'skips short and non-alphabetic words' do
      expect(set.positions('xxab')).to eq([])
      expect(set.positions('a1b2c')).to eq([])
      expect(set.min_word_length).to eq(5)
    end

    it 'is shareable read-only content' do
      expect(Ractor.shareable?(set)).to be(true)
    end
  end

  describe 'hyphenated line breaking' do
    let(:patterns) { Arrolio::Hyphenation::PatternSet.parse("\\patterns{\na1b\n}\n", left: 2, right: 2) }
    let(:style) do
      Arrolio::Style::Definition.new(font_name: 'Times-Roman', font_size: 10,
                                     hyphenate: true, hyphenation: patterns)
    end
    let(:measurer) do
      Struct.new(:unused) do
        def width_of_run(text, font_size:, **_options)
          text.length * font_size * 0.5
        end
      end.new(unused: nil)
    end

    def break_lines(text, width, line_style)
      runs = [Arrolio::InlineRun.new(text, style: line_style)]
      items = Arrolio::TextLayout::KnuthPlass::ItemBuilder.new(runs, measurer: measurer).build
      Arrolio::TextLayout::KnuthPlass::Breaker.new(items: items, line_widths: [width],
                                                   runs: runs, measurer: measurer).layout
    end

    it 'breaks a long word at a hyphenation point and draws the hyphen' do
      lines = break_lines('xxabxx', 20.0, style)
      expect(lines.size).to eq(2)
      expect(lines[0].placed_runs.map { |placed| placed.run.text }.join).to eq('xxa-')
      expect(lines[1].placed_runs.map { |placed| placed.run.text }.join).to eq('bxx')
      expect(lines[0].width).to be <= 20.01
    end

    it 'does not hyphenate when the style does not opt in' do
      plain = Arrolio::Style::Definition.new(font_name: 'Times-Roman', font_size: 10)
      lines = break_lines('xxabxx', 20.0, plain)
      expect(lines.size).to eq(1)
      expect(lines[0].placed_runs.map { |placed| placed.run.text }.join).to eq('xxabxx')
    end

    it 'binds the pattern set to hyphenate styles in the LayoutSpec' do
      layout = Arrolio::LayoutSpec::Loader.build_from_hash(
        'default_page_template' => 'body',
        'page_templates' => { 'body' => { 'page_size' => 'A4', 'margins' => { 'all' => 50 } } },
        'hyphenation' => { 'patterns_text' => "\\patterns{\na1b\n}\n", 'left' => 2, 'right' => 2 },
        'styles' => {
          'body' => { 'font_name' => 'Times-Roman', 'font_size' => 11, 'hyphenate' => true },
          'heading' => { 'font_name' => 'Times-Roman', 'font_size' => 14 }
        }
      )
      expect(layout.resolve_style(:body).hyphenation.positions('xxabxx')).to eq([3])
      expect(layout.resolve_style(:heading).hyphenation).to be_nil
      expect(Ractor.shareable?(layout)).to be(true)
    end

    it 'reads the pattern file named by the flavor layout_spec.yml' do
      dir = Dir.mktmpdir('arrolio-hyphenation')
      FileUtils.cp_r(File.expand_path('../fixtures/flavors/sample', __dir__) + '/.', dir)
      File.write(File.join(dir, 'en.tex'), "\\patterns{\na1b\n}\n")
      spec_path = File.join(dir, 'layout_spec.yml')
      File.write(spec_path, File.read(spec_path) +
        "\nhyphenation:\n  patterns: en.tex\n  left: 2\n  right: 2\n")
      pipeline = Arrolio::ConfigDrivenPipeline.new(flavor_dir: dir)
      expect(pipeline.layout_spec.hyphenation.positions('xxabxx')).to eq([3])
    ensure
      FileUtils.remove_entry(dir) if dir
    end
  end
end
