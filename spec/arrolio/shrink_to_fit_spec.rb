# frozen_string_literal: true

require 'spec_helper'
require 'stringio'

RSpec.describe Arrolio::Flowables::ShrinkToFitFlowable do
  let(:measure_layout) { Arrolio::Style::Presets.load(:technical_report) }
  let(:style) { measure_layout.resolve_style(:body) }
  let(:body_text) do
 'Long paragraph text that wraps onto several lines to exceed the small container height easily. ' * 4
  end

  def text_flowable
    Arrolio::Flowables::TextFlowable.new(
      [Arrolio::InlineRun.new(body_text, style: style)], style: style
    )
  end

  it 'passes through without scaling when content fits' do
    child = text_flowable
    natural = child.height(300)
    wrap = described_class.new(child, max_height: natural + 10, style: style)
    expect(wrap.height(300)).to be_within(0.01).of(natural)
    boxes, consumed = wrap.emit(10, 700, 300, nil)
    expect(boxes.first.kind).to eq(:text)
    expect(consumed).to be_within(0.01).of(natural)
  end

  it 'scales slightly overflowing content to max_height' do
    child = text_flowable
    natural = child.height(300)
    wrap = described_class.new(child, max_height: natural * 0.8, style: style)
    expect(wrap.height(300)).to be_within(0.01).of(natural * 0.8)
    boxes, consumed = wrap.emit(10, 700, 300, nil)
    expect(boxes.first.kind).to eq(:scaled_group)
    expect(boxes.first.data[:scale]).to be_within(0.001).of(0.8)
    expect(consumed).to be_within(0.01).of(natural * 0.8)
  end

  it 'uses the minimum scale for severe overflow' do
    child = text_flowable
    natural = child.height(300)
    wrap = described_class.new(child, max_height: natural * 0.25, style: style)
    boxes, = wrap.emit(10, 700, 300, nil)
    expect(boxes.first.data[:scale]).to be_within(0.001).of(0.25)
  end

  it 'splits into a fit-to-remaining-height wrapper' do
    child = text_flowable
    natural = child.height(300)
    wrap = described_class.new(child, style: style)
    head, tail = wrap.split(300, natural * 0.5, nil)
    expect(tail).to be_nil
    expect(head.max_height).to be_within(0.01).of(natural * 0.5)
    expect(head.height(300)).to be_within(0.01).of(natural * 0.5)
  end

  it 'renders scaled content to PDF without overflow' do
    presets = Arrolio::Style::Presets.load(:technical_report)
    content = Arrolio::Content::Document.new(
      metadata: { title: 'Shrink' },
      sections: [Arrolio::Content::Section.new(
        title: 'Shrunk', level: 1,
        children: [Arrolio::Content::ShrinkToFit.new(
          children: [Arrolio::Content::Paragraph.new(
            [Arrolio::Content::InlineRun.new('Scaled paragraph body ' * 80, style_id: :inline)],
            style_id: :body
          )],
          max_height: 80.0
        )],
        style_id: :section_body, title_style_id: :heading_1
      )]
    )
    rules = Arrolio::Composer::FLOW_RULES
    builder = Arrolio::GenericFlowBuilder.new(layout_spec: presets, rules: rules)
    flowables = builder.build(content)
    pages = Arrolio::Engine::Paged.new(layout_spec: presets, flowables: flowables).layout
    expect(pages.length).to eq(1)
    groups = pages.first.each_box.select { |b| b.kind == :scaled_group }
    expect(groups).not_to be_empty
    expect(groups.first.data[:scale]).to be < 1.0
    io = StringIO.new
    Arrolio::Renderer::Pdf.new.render(pages, io: io, layout_spec: presets)
    expect(io.string.bytesize).to be > 0
  end
end
