# frozen_string_literal: true

require 'spec_helper'
require 'json'

RSpec.describe 'Arrolio::Native wave-2 FO and IDML frame bindings' do
  let(:fo) do
    <<~XML
      <fo:root xmlns:fo="http://www.w3.org/1999/XSL/Format">
        <fo:layout-master-set>
          <fo:simple-page-master master-name="A4" page-width="210mm" page-height="297mm" margin="20mm">
            <fo:region-body/>
          </fo:simple-page-master>
        </fo:layout-master-set>
        <fo:page-sequence master-reference="A4">
          <fo:flow flow-name="xsl-region-body">
            <fo:block font-family="Times-Roman" font-size="11pt">Ruby FO PDF</fo:block>
          </fo:flow>
        </fo:page-sequence>
      </fo:root>
    XML
  end

  let(:idml_bytes) { File.binread(File.expand_path('../fixtures/idml/designcraft_threaded_story.idml', __dir__)) }

  before do
    skip 'native extension unavailable' unless Arrolio::Native.available?
  end

  it 'renders FO XML to PDF and report with options' do
    pdf = Arrolio::Native.render_fo_pdf(
      fo, metadata: { 'title' => 'Ruby FO' }, emit_layout_stream: true
    )
    expect(pdf.b).to start_with('%PDF-')
    report = Arrolio::Native.render_fo_pdf_report(fo, metadata: { 'title' => 'Ruby FO' })
    parsed = JSON.parse(report)
    expect(parsed['pages']).to eq(1)
    expect(parsed['profile']).to eq('pdf')
    expect(parsed['pdf_sha256']).to match(/\A[0-9a-f]{64}\z/)
  end

  it 'imports, exports and renders an IDML frame package' do
    frame_json = Arrolio::Native.idml_frame_json(idml_bytes)
    frame = JSON.parse(frame_json)
    expect(frame['schema']).to eq('arrolio.frame_document')
    expect(frame['stories'].first['paragraphs'].first['inlines'].first['text'])
      .to eq('Threaded frame one text with a note')
    expect(frame['stories'].first['notes'].length).to eq(1)

    exported = Arrolio::Native.idml_frame_export(frame_json)
    expect(exported.b).to start_with("PK\x03\x04")
    roundtrip = Arrolio::Native.idml_frame_roundtrip(frame_json)
    expect(JSON.parse(roundtrip)['stories'].first['paragraphs'].first['inlines'].first['text'])
      .to eq('Threaded frame one text with a note')

    pdf = Arrolio::Native.idml_frame_pdf(idml_bytes)
    expect(pdf.b).to start_with('%PDF-')
  end
end
