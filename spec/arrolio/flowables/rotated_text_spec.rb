# frozen_string_literal: true

require 'spec_helper'
require 'arrolio/harness'
require 'stringio'
require 'tmpdir'

RSpec.describe Arrolio::Flowables::RotatedText do
  let(:style) { Arrolio::Style::Definition.new(font_name: 'Times-Roman', font_size: 11) }

  describe 'rendering' do
    it 'renders rotated text that can be extracted from the PDF' do
      skip 'pdftotext (poppler) is not available' unless Arrolio::Harness::TextExtractor.pdftotext_available?

      layout = Arrolio::LayoutSpec::Loader.load(<<~YAML)
        default_page_template: body
        page_templates:
          body: { page_size: A4, margins: { all: 50 } }
        styles:
          body: { font_name: Times-Roman, font_size: 11 }
      YAML
      body = layout.resolve_style(:body)
      rotated = described_class.new('Rotated words', style: body, angle: 90)
      positioned = Arrolio::Flowables::PositionedBlock.new(
        children: [rotated], top: 700, left: 50, width: 0, height: 0, style: body
      )
      pages = Arrolio::Engine::Paged.new(layout_spec: layout, flowables: [positioned]).layout
      path = File.join(Dir.mktmpdir, 'rotated.pdf')
      File.open(path, 'wb') { |f| Arrolio::Renderer::Pdf.new.render(pages, io: f) }
      text = Arrolio::Harness::TextExtractor.new(path).pages.first.to_s
      expect(text).to include('Rotated words')
    end
  end

  describe '#emit' do
    it 'emits a placed box of kind :rotated_text' do
      rt = described_class.new('vertical text', style: style, angle: 90)
      boxes, consumed = rt.emit(72.0, 700.0, 200.0, nil)
      expect(boxes.length).to eq(1)
      expect(boxes.first.kind).to eq(:rotated_text)
      expect(consumed).to eq(0.0)
    end

    it 'carries the angle and text in the box data' do
      rt = described_class.new('vertical', style: style, angle: 270)
      boxes, = rt.emit(0, 700, 200, nil)
      data = boxes.first.data
      expect(data[:text]).to eq('vertical')
      expect(data[:angle]).to eq(270.0)
    end
  end

  describe '#height' do
    it 'returns the line height of the resolved font' do
      rt = described_class.new('x', style: style, angle: 90)
      expect(rt.height(200)).to be_positive
    end
  end
end
