# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'odd/even page templates' do
  def load_spec(odd: nil, even: nil)
    Arrolio::LayoutSpec::Loader.load(<<~YAML)
      default_page_template: body
      #{"odd_page_template: #{odd}" if odd}
      #{"even_page_template: #{even}" if even}
      page_templates:
        body: { page_size: A4, margins: { top: 50, bottom: 50, left: 50, right: 50 } }
        body_even: { page_size: A4, margins: { top: 50, bottom: 50, left: 70, right: 30 } }
      styles:
        body: { font_name: Times-Roman, font_size: 11 }
    YAML
  end

  def paragraph(text, layout)
    style = layout.resolve_style(:body)
    Arrolio::Flowables::TextFlowable.new([Arrolio::InlineRun.new(text, style: style)], style: style)
  end

  def layout_pages(layout, flowables)
    Arrolio::Engine::Paged.new(layout_spec: layout, flowables: flowables).layout
  end

  it 'selects the template by page parity when the spec configures odd/even templates' do
    layout = load_spec(odd: :body, even: :body_even)
    expect(layout.alternating_page_templates?).to be(true)
    expect(layout.page_template_for(1).name).to eq(:body)
    expect(layout.page_template_for(2).body_region.x).to eq(70.0)
    expect(layout.page_template_for(3).body_region.x).to eq(50.0)
    expect(Ractor.shareable?(layout)).to be(true)
  end

  it 'keeps the default template on every page without odd/even configuration' do
    layout = load_spec
    expect(layout.alternating_page_templates?).to be(false)
    expect(layout.page_template_for(2).name).to eq(:body)
    expect(layout.page_template_for(7).name).to eq(:body)
  end

  it 'rejects an odd/even template name that is not defined' do
    expect { load_spec(even: :missing) }.to raise_error(Arrolio::LayoutSpecError, /missing/)
  end

  it 'lays pages out on alternating templates with mirrored margins' do
    layout = load_spec(odd: :body, even: :body_even)
    pages = layout_pages(layout, [paragraph('one', layout), Arrolio::Flowables::PageBreak.new,
                                  paragraph('two', layout), Arrolio::Flowables::PageBreak.new,
                                  paragraph('three', layout)])
    expect(pages.map(&:template_name)).to eq(%i[body body_even body])
    expect(pages.map { |page| page.regions[:body].x }).to eq([50.0, 70.0, 50.0])
  end

  it 'inserts a blank page so a sequence starts on the requested parity' do
    layout = load_spec
    sequence = Arrolio::Flowables::PageSequenceStart.new(role: :body, header_template: 'Chapter', start_on: :even)
    pages = layout_pages(layout, [paragraph('one', layout), Arrolio::Flowables::PageBreak.new,
                                  paragraph('two', layout), sequence, paragraph('three', layout)])

    expect(pages.size).to eq(4)
    expect(pages.map(&:number)).to eq([1, 2, 3, 4])
    expect(pages[2].regions[:body].placed_boxes).to be_empty
    expect(pages[2].header_text).to be_nil
    expect(pages[3].header_text).to eq('Chapter')
    expect(pages[3].regions[:body].placed_boxes).not_to be_empty
  end

  it 'starts a sequence on the current page when the parity already matches' do
    layout = load_spec
    sequence = Arrolio::Flowables::PageSequenceStart.new(role: :body, header_template: 'Chapter', start_on: :odd)
    pages = layout_pages(layout, [paragraph('one', layout), Arrolio::Flowables::PageBreak.new,
                                  paragraph('two', layout), sequence, paragraph('three', layout)])

    expect(pages.size).to eq(3)
    expect(pages[2].header_text).to eq('Chapter')
  end

  it 'reads start_on from the flow rules page_sequences' do
    document = Arrolio::Content::Document.new
    builder = Arrolio::GenericFlowBuilder.new(
      layout_spec: load_spec,
      rules: { 'page_sequences' => [{ 'role' => 'body', 'start_on' => 'even' }] },
      asset_resolver: Arrolio::AssetResolver.new(base_dirs: [])
    )
    sequence = builder.sequence_start(document, builder.page_sequences.first)
    expect(sequence.start_on).to eq(:even)
  end
end
