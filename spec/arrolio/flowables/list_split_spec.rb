# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Arrolio::Flowables::ListFlowable do
  let(:list_style) do
    Arrolio::Style::Definition.new(font_name: 'Times-Roman', font_size: 11,
                                   line_spacing: 1.2, margin_top: 8.0,
                                   margin_bottom: 6.0)
  end
  let(:item_style) do
    Arrolio::Style::Definition.new(font_name: 'Times-Roman', font_size: 11,
                                   line_spacing: 1.2, margin_top: 0.0,
                                   margin_bottom: 6.0)
  end

  def para(text)
    Arrolio::Flowables::TextFlowable.new(
      [Arrolio::InlineRun.new(text, style: item_style)], style: item_style
    )
  end

  def build_list(markers)
    items = markers.map { |m| [m, [para("text #{m}")]] }
    described_class.new(items, kind: :ordered, style: list_style,
                               marker_width: 20.0, body_indent: 6.0)
  end

  describe '#do_split' do
    let(:list) { build_list(['a)', 'b)', 'c)']) }
    let(:width) { 450.0 }
    let(:body_width) { width - 20.0 - 6.0 }
    let(:item_h) { para('text').height(body_width) }

    it 'keeps the head a contiguous prefix when a later item would fit via fit_height' do
      # Fits exactly one item: the middle item overflows, and the last
      # item's discarded trailing margin must not pull it into the head.
      remaining = list.space_before + item_h + (item_h - 1.0)
      head, tail = list.split(width, remaining)
      expect(head.items.map(&:first)).to eq(['a)'])
      expect(tail.items.map(&:first)).to eq(['b)', 'c)'])
      expect(head.items.length + tail.items.length).to eq(list.items.length)
    end

    it 'splits between the second and third items when both fit' do
      remaining = list.space_before + (item_h * 2) + 1.0
      head, tail = list.split(width, remaining)
      expect(head.items.map(&:first)).to eq(['a)', 'b)'])
      expect(tail.items.map(&:first)).to eq(['c)'])
    end

    it 'returns no head when the first item does not fit' do
      head, tail = list.split(width, list.space_before + 1.0)
      expect(head).to be_nil
      expect(tail.items.map(&:first)).to eq(['a)', 'b)', 'c)'])
    end

    it 'returns no tail when everything fits' do
      head, tail = list.split(width, list.height(width) + 1.0)
      expect(head).to eq(list)
      expect(tail).to be_nil
    end
  end
end
