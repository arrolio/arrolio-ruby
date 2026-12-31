# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Forced line breaks and justification' do
  let(:style) do
    Arrolio::Style::Definition.new(font_name: 'Times-Roman', font_size: 10)
  end
  let(:measurer) do
    Struct.new(:unused) do
      def width_of_run(text, font_size:, **_options)
        text.length * font_size * 0.5
      end
    end.new(unused: nil)
  end

  def greedy_lines(text, align:)
    runs = [Arrolio::InlineRun.new(text, style: style)]
    Arrolio::TextLayout::Greedy.new(runs, measurer: measurer, width: 200.0,
                                          align: align).layout
  end

  def knuth_plass_lines(text, align:)
    runs = [Arrolio::InlineRun.new(text, style: style)]
    items = Arrolio::TextLayout::KnuthPlass::ItemBuilder.new(runs, measurer: measurer).build
    Arrolio::TextLayout::KnuthPlass::Breaker.new(items: items, line_widths: [200.0],
                                                 runs: runs, measurer: measurer,
                                                 align: align).layout
  end

  it 'does not justify a line ended by a forced break (greedy)' do
    lines = greedy_lines("short line\nsecond line", align: :justify)
    expect(lines.length).to eq(2)
    expect(lines[0].forced_break?).to be(true)
    expect(lines[0].justified?).to be(false)
    expect(lines[0].justify_stretch).to eq(0.0)
    expect(lines[1].forced_break?).to be(false)
    expect(lines.map { |l| l.placed_runs.map { |pr| pr.run.text }.join }.map(&:strip))
      .to eq(['short line', 'second line'])
  end

  it 'does not justify a line ended by a forced break (Knuth-Plass)' do
    lines = knuth_plass_lines("short line\nsecond line", align: :justify)
    expect(lines.length).to eq(2)
    expect(lines[0].forced_break?).to be(true)
    expect(lines[0].justified?).to be(false)
    expect(lines[1].forced_break?).to be(false)
  end

  it 'keeps justifying wrapped lines between forced breaks' do
    text = "one two three four five six seven eight nine ten\nlast"
    lines = knuth_plass_lines(text, align: :justify)
    expect(lines.length).to be >= 2
    expect(lines.first.forced_break?).to be(false)
    expect(lines.first.justified?).to be(true)
    expect(lines.last.forced_break?).to be(false)
  end

  it 'marks only the final line when there is no forced break' do
    lines = greedy_lines('one two three', align: :justify)
    expect(lines.length).to eq(1)
    expect(lines[0].forced_break?).to be(false)
  end

  it 'includes the forced-break flag in equality' do
    runs = [Arrolio::TextLayout::Line::PlacedRun.new(
      run: Arrolio::InlineRun.new('a b', style: style), x_offset: 0.0, chunk_widths: []
    )]
    plain = Arrolio::TextLayout::Line.new(runs, width: 5.0, max_width: 100.0, align: :justify)
    forced = Arrolio::TextLayout::Line.new(runs, width: 5.0, max_width: 100.0,
                                                 align: :justify, forced_break: true)
    expect(plain).not_to eq(forced)
    expect(plain.justify_stretch).to be > 0
    expect(forced.justify_stretch).to eq(0.0)
  end
end
