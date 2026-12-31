# frozen_string_literal: true

require 'spec_helper'
require 'stringio'

RSpec.describe 'Renderer::Pdf conformance profiles' do
  let(:flavor_dir) { File.expand_path('../../fixtures/flavors/sample', __dir__) }
  let(:xml) do
    <<~XML
      <?xml version="1.0" encoding="UTF-8"?>
      <metanorma xmlns="https://www.metanorma.org/ns/standoc" type="presentation">
        <bibdata type="standard">
          <title language="en" type="main">Conformance test</title>
          <docidentifier>TEST 1</docidentifier>
          <edition>1</edition>
        </bibdata>
        <sections>
          <clause id="c1">
            <fmt-title depth="1">
              <span class="fmt-caption-label"><semx element="autonum">1</semx></span>
              <span class="fmt-caption-delim"><tab/></span>
              <semx element="title">Introduction</semx>
            </fmt-title>
            <p id="p1">Hello <fmt-xref target="c2">2</fmt-xref>.</p>
          </clause>
          <clause id="c2">
            <fmt-title depth="1">
              <span class="fmt-caption-label"><semx element="autonum">2</semx></span>
              <span class="fmt-caption-delim"><tab/></span>
              <semx element="title">Second</semx>
            </fmt-title>
            <p id="p2">Second paragraph.</p>
          </clause>
        </sections>
      </metanorma>
    XML
  end

  def render(conformance)
    io = StringIO.new
    Arrolio::ConfigDrivenPipeline.render(
      xml, io: io, flavor_dir: flavor_dir, conformance: conformance
    )
    io.string
  end

  def open_pdf(bytes)
    Eikogram::Pdf::Document.new(io: StringIO.new(bytes))
  end

  it 'rejects an unknown conformance profile' do
    expect { render(:bogus) }.to raise_error(Arrolio::RenderError, /unknown conformance profile/)
  end

  it 'leaves the unclaimed document unchanged' do
    bytes = render(nil)
    expect(bytes).not_to include('pdfaid')
    expect(bytes).not_to include('pdfuaid')
    expect(open_pdf(bytes).trailer[:Info]).not_to be_nil
  end

  it 'emits PDF/A-4 identification, output intent and PDF 2.0 version' do
    doc = open_pdf(render(:pdfa4))
    expect(doc.version).to eq('2.0')
    expect(doc.catalog.value[:OutputIntents]).not_to be_nil
    expect(doc.output_intents.count).to eq(1)
    expect(doc.trailer[:Info]).to be_nil
    xmp = doc.resolve(doc.catalog.value[:Metadata]).stream
    expect(xmp).to include('<pdfaid:part>4</pdfaid:part>')
    expect(xmp).to include('<pdfaid:rev>2020</pdfaid:rev>')
    expect(xmp).not_to include('pdfaid:conformance')
  end

  it 'emits the PDF/A-4f conformance and embedded file' do
    doc = open_pdf(render(:pdfa4f))
    xmp = doc.resolve(doc.catalog.value[:Metadata]).stream
    expect(xmp).to include('<pdfaid:conformance>F</pdfaid:conformance>')
    expect(doc.files['arrolio.txt']).not_to be_nil
  end

  it 'emits the PDF/A-4e conformance' do
    doc = open_pdf(render(:pdfa4e))
    xmp = doc.resolve(doc.catalog.value[:Metadata]).stream
    expect(xmp).to include('<pdfaid:conformance>E</pdfaid:conformance>')
  end

  it 'emits PDF/UA-2 identification and catalog accessibility entries' do
    doc = open_pdf(render(:pdfua2))
    xmp = doc.resolve(doc.catalog.value[:Metadata]).stream
    expect(xmp).to include('<pdfuaid:part>2</pdfuaid:part>')
    expect(xmp).to include('<pdfuaid:rev>2024</pdfuaid:rev>')
    expect(doc.catalog.value[:Lang]).not_to be_nil
    expect(doc.catalog.value[:MarkInfo]).to eq({ Marked: true })
    expect(doc.catalog.value[:ViewerPreferences]).to eq({ DisplayDocTitle: true })
    expect(doc.pages.to_a.any? { |p| p.value[:Tabs] == :S }).to be(true)
  end

  it 'emits the WTPDF reuse declaration' do
    doc = open_pdf(render(:wtpdf1r))
    xmp = doc.resolve(doc.catalog.value[:Metadata]).stream
    expect(xmp).to include('http://pdfa.org/declarations/wtpdf#reuse1.0')
    expect(xmp).not_to include('pdfuaid')
  end

  it 'emits the WTPDF accessibility declaration with PDF/UA-2 identification' do
    doc = open_pdf(render(:wtpdf1a))
    xmp = doc.resolve(doc.catalog.value[:Metadata]).stream
    expect(xmp).to include('http://pdfa.org/declarations/wtpdf#accessibility1.0')
    expect(xmp).to include('<pdfuaid:part>2</pdfuaid:part>')
  end
end
