# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Arrolio::Flowables::ImageFlowable do
  let(:style) do
    Arrolio::Style::Definition.new(font_name: 'Times-Roman', font_size: 11,
                                   line_spacing: 1.2)
  end

  def image(natural_width: 200.0, natural_height: 100.0, display_width: nil)
    described_class.new('figure.svg',
                        natural_width: natural_width,
                        natural_height: natural_height,
                        display_width: display_width,
                        style: style)
  end

  describe 'inline line-box geometry (XSL-FO)' do
    it 'adds half-leading above and the font descent plus half-leading below the image' do
      measurer = Arrolio::GlyphMeasurer.new(font_name: 'Times-Roman')
      asc = measurer.ascender(font_size: 11)
      desc = -measurer.descender(font_size: 11)
      leading = (measurer.line_height(font_size: 11, line_spacing: 1.2) - (asc + desc)) / 2.0
      image_h = 200.0 # 400-wide box, 2:1 aspect
      expect(image.height(400.0, nil)).to be_within(0.01).of(leading + image_h + desc + leading)
    end

    it 'places the image box half-leading below the flowable top' do
      flow = image
      measurer = Arrolio::GlyphMeasurer.new(font_name: 'Times-Roman')
      asc = measurer.ascender(font_size: 11)
      desc = -measurer.descender(font_size: 11)
      leading = (measurer.line_height(font_size: 11, line_spacing: 1.2) - (asc + desc)) / 2.0
      boxes, consumed = flow.emit(50.0, 700.0, 400.0, nil)
      box = boxes.first
      expect(box.y).to be_within(0.01).of(700.0 - leading - 200.0)
      expect(box.height).to be_within(0.01).of(200.0)
      expect(consumed).to be_within(0.01).of(flow.height(400.0, nil))
    end

    it 'caps the display width when display_width is set' do
      capped = image(display_width: 100.0)
      uncapped = image
      expect(capped.height(400.0, nil)).to be_within(0.01).of(uncapped.height(100.0, nil))
      expect(capped.height(400.0, nil)).to be < uncapped.height(400.0, nil)
    end
  end
end
