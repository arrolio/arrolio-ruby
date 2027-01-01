# frozen_string_literal: true

require 'spec_helper'
require 'json'

RSpec.describe 'Arrolio::Native XSLT pipeline' do
  let(:xml) { '<?xml version="1.0"?><doc><title>Ruby XSLT</title></doc>' }
  let(:stylesheet) do
    <<~XSL
      <?xml version="1.0"?>
      <xsl:stylesheet version="1.0" xmlns:xsl="http://www.w3.org/1999/XSL/Transform"
        xmlns:java="http://xml.apache.org/xalan/java">
        <xsl:param name="banner"/>
        <xsl:template match="/doc">
          <fo:root xmlns:fo="http://www.w3.org/1999/XSL/Format">
            <fo:layout-master-set>
              <fo:simple-page-master master-name="A4" page-width="210mm" page-height="297mm" margin="20mm">
                <fo:region-body/>
              </fo:simple-page-master>
            </fo:layout-master-set>
            <fo:page-sequence master-reference="A4">
              <fo:flow flow-name="xsl-region-body">
                <fo:block font-family="Times-Roman" font-size="11pt">
                  <xsl:value-of select="java:toUpperCase(/doc/title)"/>: <xsl:value-of select="$banner"/>
                </fo:block>
              </fo:flow>
            </fo:page-sequence>
          </fo:root>
        </xsl:template>
      </xsl:stylesheet>
    XSL
  end

  before do
    skip 'native extension unavailable' unless Arrolio::Native.available?
  end

  it 'transforms XML to FO and renders PDF with params' do
    fo = Arrolio::Native.xslt_transform(xml, stylesheet, 'banner' => 'from Ruby')
    expect(fo).to include('RUBY XSLT')
    expect(fo).to include('from Ruby')

    options = { metadata: { 'title' => 'Ruby XSLT', 'lang' => 'en' } }
    pdf = Arrolio::Native.render_xslt_pdf(xml, stylesheet, { 'banner' => 'from Ruby' }, **options)
    expect(pdf.b).to start_with('%PDF-')
    report = JSON.parse(
      Arrolio::Native.render_xslt_pdf_report(xml, stylesheet, { 'banner' => 'from Ruby' }, **options)
    )
    expect(report['pages']).to eq(1)
    expect(report['profile']).to eq('pdf')
    expect(report['pdf_sha256']).to match(/\A[0-9a-f]{64}\z/)
  end

  it 'raises a typed native error for a malformed stylesheet' do
    expect { Arrolio::Native.xslt_transform(xml, '<not-a-stylesheet>') }
      .to raise_error(RuntimeError, /XSLT/)
  end
end
