# frozen_string_literal: true

require 'spec_helper'
require 'tmpdir'
require 'zlib'

RSpec.describe Arrolio::Harness::PixelDiff do
  let(:layout) do
    Arrolio::LayoutSpec::Loader.load(<<~YAML)
      default_page_template: body
      page_templates:
        body: { page_size: A4, margins: { all: 50 } }
      styles:
        body: { font_name: Times-Roman, font_size: 11 }
    YAML
  end

  def render_pdf(text, page_size: :A4)
    spec = if page_size == :A4
             layout
           else
             Arrolio::LayoutSpec::Loader.load(<<~YAML)
               default_page_template: body
               page_templates:
                 body: { page_size: #{page_size}, margins: { all: 50 } }
               styles:
                 body: { font_name: Times-Roman, font_size: 11 }
             YAML
           end
    style = spec.resolve_style(:body)
    flowables = if text
                  [Arrolio::Flowables::TextFlowable.new(
                    [Arrolio::InlineRun.new(text, style: style)], style: style
                  )]
                else
                  []
                end
    pages = Arrolio::Engine::Paged.new(layout_spec: spec, flowables: flowables).layout
    path = File.join(Dir.mktmpdir, 'doc.pdf')
    File.open(path, 'wb') { |f| Arrolio::Renderer::Pdf.new.render(pages, io: f) }
    path
  end

  before do
    skip 'pdftoppm (poppler) is not available' unless system('which pdftoppm > /dev/null 2>&1')
  end

  it 'reports 1.0 for identical PDFs' do
    pdf = render_pdf('Hello pixel')
    result = described_class.new(pdf, pdf).call
    expect(result.ours_pages).to eq(1)
    expect(result.overall_similarity).to be_within(0.0001).of(1.0)
  end

  it 'reports a lower score for differing content' do
    a = render_pdf('Hello pixel')
    b = render_pdf('Goodbye pixel')
    result = described_class.new(a, b).call
    expect(result.overall_similarity).to be > 0.8
    expect(result.overall_similarity).to be < 1.0
  end

  it 'penalizes differing page dimensions' do
    a = render_pdf('Hello pixel')
    b = render_pdf('Hello pixel', page_size: :A5)
    result = described_class.new(a, b).call
    expect(result.overall_similarity).to be < 0.95
  end

  it 'writes decodable diff PNGs' do
    a = render_pdf('Hello pixel')
    b = render_pdf('Goodbye pixel')
    diff = described_class.new(a, b)
    diff.call
    Dir.mktmpdir do |dir|
      paths = diff.write_diff_pngs(dir)
      expect(paths.length).to eq(1)
      bytes = File.binread(paths.first)
      expect(bytes.byteslice(0, 8)).to eq("\x89PNG\r\n\x1A\n".b)
      width, height = bytes.byteslice(16, 8).unpack('NN')
      expect(width).to be_positive
      expect(height).to be_positive
    end
  end
end
