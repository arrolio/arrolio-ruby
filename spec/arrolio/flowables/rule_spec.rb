# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Arrolio::Flowables::Rule do
  let(:layout_spec) do
    Arrolio::LayoutSpec::Loader.load(
      File.expand_path('../../fixtures/flavors/sample/layout_spec.yml', __dir__)
    )
  end

  describe '#emit' do
    it 'emits a horizontal line at the page-relative position' do
      context = Arrolio::FlowContext.new(layout_spec: layout_spec)
      page_height = layout_spec.page_template_for(1).height
      rule = described_class.new(top: 100, left: 50, width: 200,
                                 stroke_width: 1.5, stroke_color: 'black')
      boxes, consumed = rule.emit(0, 700, 451, context)
      expect(consumed).to eq(0.0)
      box = boxes.first
      expect(box.kind).to eq(:line)
      expect(box.data[:x1]).to eq(50.0)
      expect(box.data[:x2]).to eq(250.0)
      expect(box.data[:y1]).to be_within(0.001).of(page_height - 100)
      expect(box.data[:y2]).to eq(box.data[:y1])
      expect(box.data[:stroke_width]).to eq(1.5)
      expect(box.data[:stroke_color]).to eq('black')
    end
  end

  describe '#height' do
    it 'consumes no flow height' do
      rule = described_class.new(top: 10, left: 0, width: 100)
      expect(rule.height(451, nil)).to eq(0.0)
    end
  end
end
