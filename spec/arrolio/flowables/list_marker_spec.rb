# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'ListFlowable marker label typography' do
  let(:style) do
    Arrolio::Style::Definition.new(font_name: 'Times-Roman', font_size: 11,
                                   line_spacing: 1.2)
  end

  def body
    [Arrolio::Flowables::TextFlowable.new(
      [Arrolio::InlineRun.new('item text', style: style)], style: style
    )]
  end

  def marker_box(kind:, marker: '■', **options)
    list = Arrolio::Flowables::ListFlowable.new([[marker, body]], kind: kind,
                                                                  style: style, **options)
    boxes, = list.emit(72.0, 500.0, 400.0, nil)
    boxes.first
  end

  it 'scales a note-list bullet to the configured marker_scale (90%)' do
    box = marker_box(kind: :bullet, marker: '●', marker_scale: 0.9,
                     marker_line_spacing: 1.4)
    expect(box.data[:style].font_size).to be_within(0.001).of(11 * 0.9)
    expect(box.data[:line_height]).to be_within(0.001).of((11 * 0.9 * 1.4))
  end

  it 'renders ordered labels at the body size' do
    box = marker_box(kind: :ordered, marker: 'a)', marker_scale: 1.0)
    expect(box.data[:style].font_size).to be_within(0.001).of(11.0)
    expect(box.data[:line_height]).to be_within(0.001).of(13.2)
  end

  it 'defaults bullets to 60% and ordered labels to 100% without configuration' do
    bullet = marker_box(kind: :bullet, marker: '■')
    ordered = marker_box(kind: :ordered, marker: '1.')
    expect(bullet.data[:style].font_size).to be_within(0.001).of(11 * 0.6)
    expect(ordered.data[:style].font_size).to be_within(0.001).of(11.0)
  end
end
