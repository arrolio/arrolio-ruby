# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'first page template' do
  def load_spec(first: nil, odd: nil, even: nil)
    Arrolio::LayoutSpec::Loader.load(<<~YAML)
      default_page_template: body
      #{"first_page_template: #{first}" if first}
      #{"odd_page_template: #{odd}" if odd}
      #{"even_page_template: #{even}" if even}
      page_templates:
        body: { page_size: A4, margins: { top: 50, bottom: 50, left: 50, right: 50 } }
        body_even: { page_size: A4, margins: { top: 50, bottom: 50, left: 70, right: 30 } }
        first: { page_size: A4, margins: { top: 90, bottom: 30, left: 50, right: 50 } }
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

  it 'uses the first page template on page 1 only' do
    layout = load_spec(first: :first)

    expect(layout.first_page_template?).to be(true)
    expect(layout.page_template_for(1).name).to eq(:first)
    expect(layout.page_template_for(2).name).to eq(:body)
    expect(layout.page_template_for(3).name).to eq(:body)
  end

  it 'lets the first page template win over the odd template on page 1' do
    layout = load_spec(first: :first, odd: :body, even: :body_even)

    expect(layout.page_template_for(1).name).to eq(:first)
    expect(layout.page_template_for(2).name).to eq(:body_even)
    expect(layout.page_template_for(3).name).to eq(:body)
  end

  it 'reports first? and alternating? independently' do
    expect(load_spec(first: :first).alternating_page_templates?).to be(false)
    expect(load_spec.alternating_page_templates?).to be(false)
    expect(load_spec.first_page_template?).to be(false)
  end

  it 'rejects a first page template name that is not defined' do
    expect { load_spec(first: :missing) }
      .to raise_error(Arrolio::LayoutSpecError, /missing/)
  end

  it 'lays page 1 out on the first template geometry' do
    layout = load_spec(first: :first)
    pages = layout_pages(layout, [paragraph('one', layout), Arrolio::Flowables::PageBreak.new,
                                  paragraph('two', layout)])

    expect(pages.map(&:template_name)).to eq(%i[first body])
    expect(pages.map { |page| page.regions[:body].y }).to eq([30.0, 50.0])
  end

  it 'is part of LayoutSpec equality and stays shareable' do
    a = load_spec(first: :first)
    b = load_spec(first: :first)
    c = load_spec

    expect(a).to eq(b)
    expect(a).not_to eq(c)
    expect(Ractor.shareable?(a)).to be(true)
  end
end
