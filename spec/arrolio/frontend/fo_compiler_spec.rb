# frozen_string_literal: true

require 'spec_helper'
require_relative '../../../scripts/schema_validator'

RSpec.describe Arrolio::Frontend::Fo::Compiler do
  let(:xml) do
    <<~XML
      <fo:root xmlns:fo="http://www.w3.org/1999/XSL/Format">
        <fo:layout-master-set>
          <fo:simple-page-master master-name="A4" page-width="210mm"
                                 page-height="297mm" margin="20mm">
            <fo:region-body margin-top="10mm"/>
            <fo:region-before extent="12mm"/>
            <fo:region-after extent="8mm"/>
          </fo:simple-page-master>
        </fo:layout-master-set>
        <fo:page-sequence master-reference="A4">
          <fo:static-content flow-name="xsl-region-before">
            <fo:block text-align="center">Title <fo:page-number/></fo:block>
          </fo:static-content>
          <fo:static-content flow-name="xsl-region-after">
            <fo:block>Page <fo:page-number/></fo:block>
          </fo:static-content>
          <fo:flow flow-name="xsl-region-body">
            <fo:block font-family="Times-Roman" font-size="10pt"
                      text-align="justify" space-before="6pt">
              Hello <fo:inline font-size="8pt">world</fo:inline>.
            </fo:block>
            <fo:block font-weight="bold" font-style="italic"
                      text-decoration="underline" keep-together="always"
                      keep-with-next="always" writing-mode="tb-rl"
                      background-color="#eeeeee" border="1pt solid black">
              Styled <fo:basic-link external-destination="https://example.com">link</fo:basic-link>
              <fo:leader leader-pattern="dots"/>
            </fo:block>
            <fo:block wrap-option="no-wrap">Unsupported property here.</fo:block>
            <fo:table>
              <fo:table-column column-width="100pt"/>
              <fo:table-column column-width="200pt"/>
              <fo:table-header>
                <fo:table-row>
                  <fo:table-cell><fo:block>H1</fo:block></fo:table-cell>
                  <fo:table-cell><fo:block>H2</fo:block></fo:table-cell>
                </fo:table-row>
              </fo:table-header>
              <fo:table-body>
                <fo:table-row height="20pt">
                  <fo:table-cell number-columns-spanned="2"><fo:block>Body</fo:block></fo:table-cell>
                </fo:table-row>
              </fo:table-body>
            </fo:table>
            <fo:list-block>
              <fo:list-item>
                <fo:list-item-label><fo:block>•</fo:block></fo:list-item-label>
                <fo:list-item-body><fo:block>Item one</fo:block></fo:list-item-body>
              </fo:list-item>
            </fo:list-block>
            <fo:block>Note<fo:footnote><fo:inline>1</fo:inline>
              <fo:footnote-body><fo:block>Footnote text.</fo:block></fo:footnote-body>
            </fo:footnote> end.</fo:block>
            <fo:block><fo:external-graphic src="images/fig.png" width="100pt" height="50pt"/></fo:block>
            <fo:block><fo:instream-foreign-object>
              <svg xmlns="http://www.w3.org/2000/svg" width="100" height="50"></svg>
            </fo:instream-foreign-object></fo:block>
            <fo:bookmark/>
          </fo:flow>
        </fo:page-sequence>
      </fo:root>
    XML
  end

  let(:result) { described_class.new.compile(xml) }
  let(:mm) { Arrolio::LayoutSpec::Loader::MM_TO_PT }

  it 'compiles page masters, margins, regions, page sizes and static content' do # rubocop:disable RSpec/MultipleExpectations
    template = result.layout_spec.page_template(:A4)

    expect(template.width).to be_within(0.01).of(210 * mm)
    expect(template.height).to be_within(0.01).of(297 * mm)
    expect(template.margins[:top]).to be_within(0.01).of(30 * mm)
    expect(template.margins[:left]).to be_within(0.01).of(20 * mm)
    expect(template.region_extents[:before]).to be_within(0.01).of(12 * mm)
    expect(template.region_extents[:after]).to be_within(0.01).of(8 * mm)
    expect(result.layout_spec.default_page_template).to eq(:A4)
    expect(result.layout_spec.header_footer_config['header_template']).to eq('Title %d')
    expect(result.layout_spec.header_footer_config['footer_template']).to eq('Page %d')
  end

  it 'compiles blocks, inlines, links, leaders and expanded properties' do # rubocop:disable RSpec/MultipleExpectations
    hello = result.flowables.first
    styled = result.flowables[1]

    expect(hello).to be_a(Arrolio::Flowables::TextFlowable)
    expect(hello.style.font_name).to eq('Times-Roman')
    expect(hello.style.font_size).to eq(10.0)
    expect(hello.style.align).to eq(:justify)
    expect(hello.style.margin_top).to eq(6.0)
    expect(hello.runs.map(&:text)).to eq(['Hello ', 'world', '.'])
    expect(hello.runs[1].style.font_size).to eq(8.0)
    expect(hello.runs[1].style.font_name).to eq('Times-Roman')

    expect(styled.style.font_weight).to eq('bold')
    expect(styled.style.font_style).to eq('italic')
    expect(styled.style.underline).to be(true)
    expect(styled.style.keep_together).to be(true)
    expect(styled.style.keep_with_next).to be(true)
    expect(styled.style.writing_mode).to eq(:tb_rl)
    expect(styled.style.background_color).to eq('#eeeeee')
    expect(styled.style.border).to eq('1pt solid black')
    expect(styled.runs.any? { |run| run.text == 'link' && run.href == 'https://example.com' }).to be(true)
    expect(styled.runs.map(&:text).join).to include('........')
  end

  it 'compiles tables, lists, footnotes and images into flowables' do # rubocop:disable RSpec/MultipleExpectations
    table = result.flowables.grep(Arrolio::Flowables::TableFlowable).first
    list = result.flowables.grep(Arrolio::Flowables::ListFlowable).first
    note_marker = result.flowables.grep(Arrolio::Flowables::FootnoteMarkerFlowable).first
    images = result.flowables.grep(Arrolio::Flowables::ImageFlowable)

    expect(table.table.column_widths).to eq([100.0, 200.0])
    expect(table.table.header.first.cells.map(&:text)).to eq(['H1', 'H2'])
    expect(table.table.body.first.min_height).to eq(20.0)
    expect(table.table.body.first.cells.first.colspan).to eq(2)
    expect(list.items.first.first).to eq('•')
    expect(list.items.first.last.map { |flow| flow.runs.map(&:text).join }).to eq(['Item one'])
    expect(note_marker.footnote.marker).to eq('1')
    expect(note_marker.footnote.body_text).to eq('Footnote text.')
    expect(images.length).to eq(2)
    expect(images.first.src).to eq('images/fig.png')
    expect(File.exist?(images.last.src)).to be(true)
  end

  it 'records typed diagnostics for unsupported properties and elements' do
    expect(result.diagnostics.map(&:code)).to eq(['ARO-FO-002', 'ARO-FO-001'])
    expect(result.diagnostics.first.message).to include('wrap-option')
    expect(result.diagnostics.first.source['stage']).to eq('frontend-fo')
    expect(result.diagnostics.last.message).to include('fo:bookmark')
    expect(result.diagnostics.first.source['path']).to include('/fo:flow/fo:block')
  end

  it 'lays out the compiled flowables into a schema-valid PSM' do
    layout_result = described_class.new.compile(<<~XML)
      <fo:root xmlns:fo="http://www.w3.org/1999/XSL/Format">
        <fo:layout-master-set>
          <fo:simple-page-master master-name="A4" page-width="210mm"
                                 page-height="297mm" margin="20mm">
            <fo:region-body margin-top="10mm"/>
          </fo:simple-page-master>
        </fo:layout-master-set>
        <fo:page-sequence master-reference="A4">
          <fo:flow flow-name="xsl-region-body">
            <fo:block font-family="Times-Roman" font-size="10pt">Hello world.</fo:block>
          </fo:flow>
        </fo:page-sequence>
      </fo:root>
    XML
    engine = Arrolio::Engine::Paged.new(layout_spec: layout_result.layout_spec,
                                        flowables: layout_result.flowables)
    engine.layout
    document = engine.to_psm
    hash = Arrolio::Psm::Serializer.to_h(document)

    expect(document.pages.length).to be >= 1
    expect(SchemaValidator.errors('psm', hash)).to eq([])
  end

  it 'is deterministic across compiles' do
    second = described_class.new.compile(xml)

    expect(second.layout_spec).to eq(result.layout_spec)
    expect(second.flowables.length).to eq(result.flowables.length)
    expect(second.diagnostics.map(&:code)).to eq(result.diagnostics.map(&:code))
  end

  it 'diagnoses vendor extension elements and attributes as ARO-FO-003' do
    extended = <<~XML
      <fo:root xmlns:fo="http://www.w3.org/1999/XSL/Format" xmlns:fox="urn:fop">
        <fo:layout-master-set>
          <fo:simple-page-master master-name="A4" page-width="210mm" page-height="297mm">
            <fo:region-body/>
          </fo:simple-page-master>
        </fo:layout-master-set>
        <fo:page-sequence master-reference="A4">
          <fo:flow flow-name="xsl-region-body">
            <fo:block fox:shrink-to-fit="true">Body</fo:block>
            <fox:destination internal-destination="x"/>
          </fo:flow>
        </fo:page-sequence>
      </fo:root>
    XML
    compiled = described_class.new.compile(extended)

    expect(compiled.diagnostics.map(&:code)).to eq(['ARO-FO-003', 'ARO-FO-003'])
    expect(compiled.diagnostics.map(&:message).join(' ')).to include('shrink-to-fit')
    expect(compiled.diagnostics.map(&:message).join(' ')).to include('fox:destination')
  end

  it 'rejects a document whose root is not fo:root' do
    expect { described_class.new.compile('<html/>') }
      .to raise_error(Arrolio::LayoutError, /fo:root/)
  end
end
