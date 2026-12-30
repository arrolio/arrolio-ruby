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

  describe 'greedy hyphenated line breaking' do
    let(:patterns) { Arrolio::Hyphenation::PatternSet.parse("\\patterns{\na1b\n}\n", left: 2, right: 2) }
    let(:style) do
      Arrolio::Style::Definition.new(font_name: 'Times-Roman', font_size: 10,
                                     hyphenate: true, hyphenation: patterns)
    end
    let(:plain_style) { Arrolio::Style::Definition.new(font_name: 'Times-Roman', font_size: 10) }
    let(:measurer) do
      Struct.new(:unused) do
        def width_of_run(text, font_size:, **_options)
          text.length * font_size * 0.5
        end
      end.new(unused: nil)
    end

    def greedy_lines(text, width, line_style, line_measurer: nil)
      runs = [Arrolio::InlineRun.new(text, style: line_style)]
      Arrolio::TextLayout::Greedy.new(runs, measurer: line_measurer || measurer,
                                            width: width).layout
    end

    def line_text(line)
      line.placed_runs.map { |placed| placed.run.text }.join
    end

    it 'breaks an overflowing word at a hyphenation point and draws the hyphen' do
      lines = greedy_lines('xxabxx', 20.0, style)
      expect(lines.size).to eq(2)
      expect(lines.map { |line| line_text(line) }).to eq(['xxa-', 'bxx'])
      expect(lines.first.width).to be_within(0.01).of(20.0)
      expect(lines.first.placed_runs.first.chunk_widths.sum).to be_within(0.01).of(20.0)
    end

    it 'continues the word across several hyphenated lines' do
      lines = greedy_lines('xxabxxabxx', 25.0, style)
      expect(lines.map { |line| line_text(line) }).to eq(['xxa-', 'bxxa-', 'bxx'])
      expect(lines.map(&:width)).to eq([20.0, 25.0, 15.0])
    end

    it 'does not hyphenate when hyphenate is off or no patterns are bound' do
      disabled = Arrolio::Style::Definition.new(font_name: 'Times-Roman', font_size: 10,
                                                hyphenate: false, hyphenation: patterns)
      unbound = Arrolio::Style::Definition.new(font_name: 'Times-Roman', font_size: 10,
                                               hyphenate: true, hyphenation: nil)
      [plain_style, disabled, unbound].each do |line_style|
        lines = greedy_lines('xxabxx', 20.0, line_style)
        expect(lines.size).to eq(1)
        expect(line_text(lines.first)).to eq('xxabxx')
      end
    end

    it 'leaves words that fit the remaining measure unhyphenated' do
      single = greedy_lines('hello xxabxx', 80.0, style)
      expect(single.map { |line| line_text(line) }).to eq(['hello xxabxx'])

      wrapped = greedy_lines('aa xxabxx cc', 50.0, style)
      expect(wrapped.map { |line| line_text(line) }).to eq(['aa xxabxx ', 'cc'])
    end

    it 'measures the hyphen with the run font when accounting for the line width' do
      narrow = Struct.new(:unused) do
        def width_of_run(text, font_size:, **_options)
          text.each_char.sum { |ch| ch == '-' ? font_size * 0.2 : font_size * 0.5 }
        end
      end.new(unused: nil)

      fits = greedy_lines('xxabxx', 17.0, style, line_measurer: narrow)
      expect(fits.map { |line| line_text(line) }).to eq(['xxa-', 'bxx'])
      expect(fits.first.width).to be_within(0.01).of(17.0)
      expect(fits.first.placed_runs.first.chunk_widths.sum).to be_within(0.01).of(17.0)

      tight = greedy_lines('xxabxx', 16.0, style, line_measurer: narrow)
      expect(tight.map { |line| line_text(line) }).to eq(['xxabxx'])
    end

    context 'with mixed-font runs' do
      let(:base) { Arrolio::Style::Definition.new(font_name: 'Times-Roman', font_size: 10) }
      let(:bold) do
        Arrolio::Style::Definition.new(font_name: 'Times-Bold', font_size: 10,
                                       hyphenate: true, hyphenation: patterns)
      end
      let(:mixed_measurer) do
        Struct.new(:unused) do
          def width_of_run(text, font_size:, font_name: nil, **_options)
            per = font_name == 'Times-Bold' ? font_size * 0.6 : font_size * 0.5
            text.length * per
          end
        end.new(unused: nil)
      end
      let(:runs) do
        [
          Arrolio::InlineRun.new('ab ', style: base),
          Arrolio::InlineRun.new('xxabxx', style: bold)
        ]
      end

      def mixed_lines(width)
        Arrolio::TextLayout::Greedy.new(runs, measurer: mixed_measurer, width: width).layout
      end

      it 'hyphenates the bold run and measures the hyphen in its own font' do
        lines = mixed_lines(39.0)
        expect(lines.map { |line| line_text(line) }).to eq(['ab xxa-', 'bxx'])
        expect(lines.first.placed_runs.map { |placed| placed.run.style.font_name })
          .to eq(['Times-Roman', 'Times-Bold'])
        expect(lines.first.placed_runs.last.chunk_widths.sum).to be_within(0.01).of(24.0)
        expect(lines.first.width).to be_within(0.01).of(39.0)
      end

      it 'does not fit the hyphen when the wider bold hyphen exceeds the measure' do
        lines = mixed_lines(38.0)
        expect(lines.map { |line| line_text(line) }).to eq(['ab ', 'xxabxx'])
        expect(lines.last.placed_runs.first.run.style.font_name).to eq('Times-Bold')
      end
    end

    it 'leaves CJK text unchanged' do
      cjk = '漢字漢字漢字'
      [40.0, 20.0].each do |width|
        without = greedy_lines(cjk, width, plain_style)
        with = greedy_lines(cjk, width, style)
        expect(with.map { |line| line_text(line) }).to eq(without.map { |line| line_text(line) })
        expect(with.map(&:width)).to eq(without.map(&:width))
      end
      expect(greedy_lines(cjk, 40.0, style).map { |line| line_text(line) }).to eq([cjk])
    end

    it 'hyphenates through the default greedy TextFlowable path' do
      flow_measurer = Struct.new(:unused) do
        def width_of_run(text, font_size:, **_options)
          text.length * font_size * 0.5
        end

        def line_height(font_size:, line_spacing: 1.2)
          font_size * line_spacing
        end

        def baseline_offset(font_size:, line_height:)
          asc = font_size * 0.8
          desc = -font_size * 0.2
          ((line_height - (asc - desc)) / 2.0) + asc
        end
      end.new(unused: nil)
      flow = Arrolio::Flowables::TextFlowable.new(
        [Arrolio::InlineRun.new('xxabxx xxabxx', style: style)], style: style,
                                                                 measurer: flow_measurer
      )
      head, tail = flow.split(24.0, 24.0, nil)
      expect(head.runs.map(&:text).join.strip).to eq('xxa-bxx')
      expect(tail.runs.map(&:text).join).to eq('xxa-bxx')
    end
  end
end
