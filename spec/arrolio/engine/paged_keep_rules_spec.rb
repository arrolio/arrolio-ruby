# frozen_string_literal: true

require 'spec_helper'

# Characterisation specs pinning the reference's keep-rule behaviour
# (TODO.complete/96-pagination-drift-parity.md, "Negative results"):
#
# - WIDOWS / ORPHANS are NOT enforced: the reference ends pages with
#   a lone final line and starts paragraphs with a single line at a
#   page bottom. An orphans/widows guard measured 29pp against the
#   committed baseline and was reverted; these specs pin the current
#   engine behaviour so it cannot creep back in unmeasured.
# - TERM ENTRIES are NOT atomic: the reference splits a term
#   definition mid-entry at a page boundary and carries the SOURCE
#   line to the top of the next page. Blanket entry grouping
#   measured 30pp and was reverted.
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

  it 'allows a one-line orphan at the page bottom (orphans are not enforced)' do
    pages = described_class.new(layout_spec: layout,
                                flowables: [paragraph(11), paragraph(5)]).layout
    expect(pages.length).to eq(2)
    expect(line_counts(pages[0])).to eq([11, 1])
    expect(line_counts(pages[1])).to eq([4])
  end

  it 'allows a one-line widow at the top of the next page (widows are not enforced)' do
    pages = described_class.new(layout_spec: layout,
                                flowables: [paragraph(8), paragraph(5)]).layout
    expect(pages.length).to eq(2)
    expect(line_counts(pages[0])).to eq([8, 4])
    expect(line_counts(pages[1])).to eq([1])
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
