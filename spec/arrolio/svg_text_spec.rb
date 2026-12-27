# frozen_string_literal: true

require 'spec_helper'
require 'stringio'
require 'tmpdir'

RSpec.describe Arrolio::SvgText do
  let(:svg) do
    <<~SVG
      <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 200 100">
        <g transform="translate(10,20)" font-size="10">
          <text x="5" y="30" font-size="12">Hello <tspan x="40">World</tspan><tspan>!</tspan></text>
          <text x="0" y="60">Inherited</text>
        </g>
        <text x="0" y="95" transform="scale(2)">Scaled</text>
      </svg>
    SVG
  end

  it 'extracts positioned text chunks with transforms and inherited sizes' do
    layout = described_class.parse(svg)
    expect([layout.min_x, layout.min_y, layout.width, layout.height]).to eq([0.0, 0.0, 200.0, 100.0])
    expect(layout.items.map { |item| [item.text, item.x, item.y, item.font_size] }).to eq([
      ['Hello', 15.0, 50.0, 12.0],
      ['World!', 50.0, 50.0, 12.0],
      ['Inherited', 10.0, 80.0, 10.0],
      ['Scaled', 0.0, 190.0, 24.0]
    ])
  end

  it 'composes matrix and translate transforms outside-in' do
    layout = described_class.parse(<<~SVG)
      <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100">
        <g transform="translate(5, 5)"><text x="10" y="10" transform="matrix(2, 0, 0, 2, 0, 0)">M</text></g>
      </svg>
    SVG
    expect(layout.items.map { |item| [item.x, item.y, item.font_size] }).to eq([[25.0, 25.0, 24.0]])
  end

  it 'falls back to the root width/height and rejects documents without dimensions' do
    sized = described_class.parse(<<~SVG)
      <svg xmlns="http://www.w3.org/2000/svg" width="100" height="50"><text x="1" y="2">A</text></svg>
    SVG
    expect([sized.width, sized.height]).to eq([100.0, 50.0])
    undimensioned = described_class.parse('<svg xmlns="http://www.w3.org/2000/svg"><text>A</text></svg>')
    expect(undimensioned).to be_nil
    empty = described_class.parse('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 10 10"/>')
    expect(empty.items).to be_empty
  end

  it 'reads lengths in px and pt' do
    expect(described_class.length('12')).to eq(12.0)
    expect(described_class.length('12px')).to eq(12.0)
    expect(described_class.length('12pt')).to eq(16.0)
    expect(described_class.length('50%')).to be_nil
  end
end

RSpec.describe Arrolio::Renderer::Pdf do
  let(:svg_path) { File.join(dir, 'figure.svg') }
  let(:dir) { Dir.mktmpdir('arrolio-svg-text') }

  def page_with_image(image_ref)
    region = Arrolio::Output::Region.new(
      name: :body, x: 50, y: 50, width: 495, height: 700,
      placed_boxes: [Arrolio::Output::PlacedBox.image(x: 60, y: 300, width: 200, height: 100, image_ref: image_ref)]
    )
    Arrolio::Output::Page.new(number: 1, template_name: :body, page_size: [595.28, 841.89], regions: { body: region })
  end

  def render(pages)
    io = StringIO.new
    described_class.new.render(pages, io: io)
    io.string
  end

  before do
    File.write(svg_path, <<~SVG)
      <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 200 100">
        <text x="10" y="50" font-size="12">Peripheral devices</text>
        <text x="100" y="90" font-size="10">Keyboard to operate</text>
      </svg>
    SVG
  end

  after { FileUtils.remove_entry(dir) }

  it 'draws an invisible text layer over an SVG figure so its labels extract' do
    pdf = render([page_with_image(svg_path)])
    document = Eikogram::Pdf::Document.new(io: StringIO.new(pdf))
    text = Eikogram::Pdf::Task::ExtractText.call(document).join("\n")

    expect(text).to include('Peripheral devices')
    expect(text).to include('Keyboard to operate')
    content = document.pages.first.decoded_content
    expect(content).to include('3 Tr')
    expect(content.scan('Tr').size).to eq(1)
  end

  it 'adds no layer for raster images' do
    pdf = render([page_with_image('assets/missing.png')])
    document = Eikogram::Pdf::Document.new(io: StringIO.new(pdf))
    expect(document.pages.first.decoded_content).not_to include(' Tr')
  end
end
