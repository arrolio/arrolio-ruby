# frozen_string_literal: true

require 'spec_helper'

# Characterisation specs pinning the engine's keep-rule behaviour:
#
# - ORPHANS / WIDOWS follow the XSL-FO defaults (2 / 2): a break
#   leaves at least two lines before it and two lines after it; a
#   paragraph that cannot satisfy both moves whole to the next page.
# - TERM ENTRIES are NOT atomic: the reference splits a term
#   definition mid-entry at a page boundary and carries the SOURCE
#   line to the top of the next page.
RSpec.describe Arrolio::Engine::Paged do
  # Deterministic metrics: at font_size 10 a 30-character word is
  # 150pt wide against a 180pt measure, so one word = one line;
  # line height = 10 * 1.5 = 15pt exactly.
  let(:measurer) do
    Struct.new(:dummy, keyword_init: true) do
      def width_of_run(text, font_size:, **_)
        text.length * font_size * 0.5
      end

      def line_height(font_size:, line_spacing: 1.5)
        font_size * line_spacing
      end

      def baseline_offset(font_size:, line_height:)
        asc = font_size * 0.8
        desc = -font_size * 0.2
        ((line_height - (asc - desc)) / 2.0) + asc
      end
    end.new(dummy: nil)
  end

  # 200x200pt page with 10pt margins: the body region is 180pt wide
  # x 180pt tall = 12 lines of 15pt.
  let(:layout) do
    Arrolio::LayoutSpec::Loader.load(<<~YAML)
      default_page_template: body
      page_templates:
        body: { page_size: [200, 200], margins: { all: 10 } }
      styles:
        body: { font_name: Times-Roman, font_size: 10, line_spacing: 1.5 }
    YAML
  end

  let(:style) { layout.resolve_style(:body) }

  def paragraph(lines)
    text = (0...lines).map { |index| format('%030d', index) }.join(' ')
    Arrolio::Flowables::TextFlowable.new(
      [Arrolio::InlineRun.new(text, style: style)], style: style, measurer: measurer
    )
  end

  def line_counts(page)
    page.regions[:body].placed_boxes.map { |box| box.data[:lines].length }
  end

  it 'moves a paragraph whole when only one line fits (orphans default 2)' do
    pages = described_class.new(layout_spec: layout,
                                flowables: [paragraph(11), paragraph(5)]).layout
    expect(pages.length).to eq(2)
    expect(line_counts(pages[0])).to eq([11])
    expect(line_counts(pages[1])).to eq([5])
  end

  it 'pulls a line back when the tail would be a one-line widow (widows default 2)' do
    pages = described_class.new(layout_spec: layout,
                                flowables: [paragraph(8), paragraph(5)]).layout
    expect(pages.length).to eq(2)
    expect(line_counts(pages[0])).to eq([8, 3])
    expect(line_counts(pages[1])).to eq([2])
  end

  it 'does not keep a term entry atomic: the definition splits and the SOURCE line is carried' do
    definition = paragraph(4)
    entry = [paragraph(1), paragraph(1), definition, paragraph(1)]
    pages = described_class.new(layout_spec: layout,
                                flowables: [paragraph(8), *entry]).layout
    expect(pages.length).to eq(2)
    # number + preferred stay on page 1 and the definition splits
    # after two lines; page 2 opens with the carried definition tail
    # followed by the SOURCE line (the entry is not kept together).
    expect(line_counts(pages[0])).to eq([8, 1, 1, 2])
    expect(line_counts(pages[1])).to eq([2, 1])
  end
end
