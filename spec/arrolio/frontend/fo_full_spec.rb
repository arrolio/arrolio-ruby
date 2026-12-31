# frozen_string_literal: true

require 'spec_helper'
require_relative '../../../scripts/schema_validator'

RSpec.describe 'XSL-FO 1.1 full front end' do
  let(:xml) do
    <<~XML
      <fo:root xmlns:fo="http://www.w3.org/1999/XSL/Format">
        <fo:layout-master-set>
          <fo:simple-page-master master-name="first" page-width="210mm" page-height="297mm" margin="20mm">
            <fo:region-body margin-top="10mm"/>
            <fo:region-before extent="12mm"/>
            <fo:region-after extent="8mm"/>
          </fo:simple-page-master>
          <fo:simple-page-master master-name="odd" page-width="210mm" page-height="297mm" margin="20mm">
            <fo:region-body margin-top="10mm"/>
            <fo:region-before extent="12mm"/>
            <fo:region-after extent="8mm"/>
          </fo:simple-page-master>
          <fo:simple-page-master master-name="even" page-width="210mm" page-height="297mm" margin="20mm">
            <fo:region-body margin-top="10mm"/>
          </fo:simple-page-master>
          <fo:simple-page-master master-name="blank" page-width="210mm" page-height="297mm" margin="25mm">
            <fo:region-body margin-top="10mm"/>
          </fo:simple-page-master>
          <fo:page-sequence-master master-name="main-sequence">
            <fo:repeatable-page-master-alternatives>
              <fo:conditional-page-master-reference page-position="first" master-reference="first"/>
              <fo:conditional-page-master-reference odd-or-even="odd" master-reference="odd"/>
              <fo:conditional-page-master-reference odd-or-even="even" master-reference="even"/>
            </fo:repeatable-page-master-alternatives>
          </fo:page-sequence-master>
        </fo:layout-master-set>
        <fo:page-sequence master-reference="main-sequence" force-page-count="end-on-even">
          <fo:static-content flow-name="xsl-region-before">
            <fo:block>Chapter <fo:retrieve-marker retrieve-class-name="chapter"/> / <fo:page-number/></fo:block>
          </fo:static-content>
          <fo:static-content flow-name="xsl-region-after">
            <fo:block>Page <fo:page-number/> of <fo:page-number-citation-last ref-id="end"/></fo:block>
          </fo:static-content>
          <fo:flow flow-name="xsl-region-body">
            <fo:block font-size="12pt">Heading
              <fo:marker marker-class-name="chapter">Chapter One</fo:marker>
            </fo:block>
            <fo:block font-size="120%" font-variant="small-caps" text-decoration="line-through"
                      padding="2pt 3pt" text-indent="5pt" widows="3" orphans="4"
                      hyphenate="true" keep-together="always" keep-with-next="always"
                      background-color="#eeeeee" border="1pt solid black">
              Relative <fo:inline font-size="+2pt">size</fo:inline>
              <fo:basic-link internal-destination="end">link</fo:basic-link>
              <fo:leader leader-pattern="use-content">..</fo:leader>
              <fo:page-number-citation ref-id="end"/>
            </fo:block>
            <fo:block column-count="2" column-gap="10pt" column-rule="0.5pt solid black">
              <fo:block>Column one text</fo:block>
              <fo:block>Column two text that wraps a little longer in the second column.</fo:block>
            </fo:block>
            <fo:float float="right" width="80pt">
              <fo:block>Floating note</fo:block>
            </fo:float>
            <fo:table>
              <fo:table-column column-width="60pt" number-columns-repeated="2"/>
              <fo:table-header>
                <fo:table-row><fo:table-cell><fo:block>H1</fo:block></fo:table-cell>
                  <fo:table-cell><fo:block>H2</fo:block></fo:table-cell></fo:table-row>
              </fo:table-header>
              <fo:table-body>
                <fo:table-row height="20pt">
                  <fo:table-cell number-columns-spanned="2" number-rows-spanned="1">
                    <fo:block>Body</fo:block>
                  </fo:table-cell>
                </fo:table-row>
              </fo:table-body>
              <fo:table-footer>
                <fo:table-row><fo:table-cell number-columns-spanned="2"><fo:block>Footer</fo:block></fo:table-cell></fo:table-row>
              </fo:table-footer>
            </fo:table>
            <fo:list-block>
              <fo:list-item>
                <fo:list-item-label><fo:block>1.</fo:block></fo:list-item-label>
                <fo:list-item-body><fo:block>Ordered item</fo:block></fo:list-item-body>
              </fo:list-item>
            </fo:list-block>
            <fo:list-block>
              <fo:list-item>
                <fo:list-item-label><fo:block>•</fo:block></fo:list-item-label>
                <fo:list-item-body><fo:block>Bullet item</fo:block></fo:list-item-body>
              </fo:list-item>
            </fo:list-block>
            <fo:block>Note<fo:footnote><fo:inline>1</fo:inline>
              <fo:footnote-body><fo:block>First footnote.</fo:block></fo:footnote-body>
            </fo:footnote></fo:block>
            <fo:block><fo:external-graphic src="images/fig.png" width="50pt" height="25pt"/></fo:block>
            <fo:block><fo:instream-foreign-object>
              <svg xmlns="http://www.w3.org/2000/svg" width="50" height="25"></svg>
            </fo:instream-foreign-object></fo:block>
            <fo:block id="end">End</fo:block>
          </fo:flow>
        </fo:page-sequence>
      </fo:root>
    XML
  end

  let(:result) { Arrolio::Frontend::Fo::Compiler.new.compile(xml) }
  let(:layout_spec) { result.layout_spec }

  it 'compiles page-sequence masters, force-page-count and sequence starting page state' do
    selector = layout_spec.page_template_selector

    expect(selector.first_template).to eq(:first)
    expect(selector.odd_template).to eq(:odd)
    expect(selector.even_template).to eq(:even)
    expect(layout_spec.header_footer_config['page_sequence_masters']).to include(
      'main-sequence' => hash_including(first: 'first', odd: 'odd', even: 'even')
    )
    expect(layout_spec.header_footer_config['page_sequences'].first).to include(
      'master_reference' => 'main-sequence', 'force_page_count' => 'end-on-even',
      'start_on' => 'even', 'sequence_master' => true
    )
    start = result.flowables.grep(Arrolio::Flowables::PageSequenceStart).first
    expect(start).not_to be_nil
    expect(start.start_on).to eq(:even)
  end

  it 'compiles markers, static running content and generated page citations' do
    hf = layout_spec.header_footer_config
    expect(hf['header_template']).to eq('Chapter {{marker:chapter}} / %d')
    expect(hf['footer_template']).to eq('Page %d of %p')
    expect(hf['markers']).to eq('chapter' => 'Chapter One')
    text = result.flowables.grep(Arrolio::Flowables::TextFlowable)
    styled = text.find { |flow| flow.runs.any? { |run| run.text.include?('Relative') } }
    expect(styled.runs.map(&:text).join).to include('..')
    citation = styled.runs.find { |run| run.text == '%d' }
    expect(citation.href).to eq('#end')
    link = styled.runs.find { |run| run.text == 'link' }
    expect(link.href).to eq('#end')
  end

  it 'compiles relative font sizes and expanded style properties' do # rubocop:disable RSpec/MultipleExpectations
    text = result.flowables.grep(Arrolio::Flowables::TextFlowable)
    heading = text.find { |flow| flow.runs.any? { |run| run.text.include?('Heading') } }
    styled = text.find { |flow| flow.runs.any? { |run| run.text.include?('Relative') } }
    inline_run = styled.runs.find { |run| run.text == 'size' }

    expect(heading.style.font_size).to eq(12.0)
    expect(styled.style.font_size).to be_within(0.01).of(14.4)
    expect(inline_run.style.font_size).to be_within(0.01).of(16.4)
    expect(styled.style.font_variant).to eq('small-caps')
    expect(styled.style.text_decoration).to eq('line-through')
    expect(styled.style.padding_top).to eq(2.0)
    expect(styled.style.padding_right).to eq(3.0)
    expect(styled.style.text_indent).to eq(5.0)
    expect(styled.style.widows).to eq(3)
    expect(styled.style.orphans).to eq(4)
    expect(styled.style.hyphenate).to be(true)
    expect(styled.style.keep_together).to be(true)
    expect(styled.style.keep_with_next).to be(true)
    expect(styled.style.background_color).to eq('#eeeeee')
    expect(styled.style.border).to eq('1pt solid black')
  end

  it 'compiles floats and multi-column blocks' do
    float = result.flowables.grep(Arrolio::Flowables::FloatFlowable).first
    columns = result.flowables.grep(Arrolio::Flowables::MultiColumnBlock).first

    expect(float.side).to eq(:right)
    expect(float.float_width).to eq(80.0)
    expect(float.child.runs.map(&:text).join).to include('Floating note')
    expect(columns.count).to eq(2)
    expect(columns.gap).to eq(10.0)
    expect(columns.rule).to include(width: 0.5, color: 'black', style: 'solid')
    expect(columns.children.map { |flow| flow.runs.map(&:text).join }).to include(
      'Column one text', 'Column two text that wraps a little longer in the second column.'
    )
  end

  it 'compiles tables with repeated columns, spans and footer rows' do
    table = result.flowables.grep(Arrolio::Flowables::TableFlowable).first.table
    expect(table.column_widths).to eq([60.0, 60.0])
    expect(table.header.first.cells.map(&:text)).to eq(['H1', 'H2'])
    expect(table.body.first.cells.first.colspan).to eq(2)
    expect(table.body.last.cells.first.text).to eq('Footer')
  end

  it 'compiles ordered and bullet lists, footnotes and images' do
    lists = result.flowables.grep(Arrolio::Flowables::ListFlowable)
    expect(lists.map(&:kind)).to eq([:ordered, :bullet])
    footnote = result.flowables.grep(Arrolio::Flowables::FootnoteMarkerFlowable).first
    expect(footnote.footnote.body_text).to eq('First footnote.')
    expect(result.flowables.grep(Arrolio::Flowables::ImageFlowable).length).to eq(2)
  end

  it 'produces zero unsupported diagnostics on the full feature fixture and valid PSM' do
    expect(result.diagnostics).to eq([])
    engine = Arrolio::Engine::Paged.new(layout_spec: layout_spec, flowables: result.flowables)
    engine.layout
    psm = engine.to_psm
    expect(psm.pages.length).to be >= 1
    expect(SchemaValidator.errors('psm', Arrolio::Psm::Serializer.to_h(psm))).to eq([])
  end

  it 'is deterministic across compiles' do
    second = Arrolio::Frontend::Fo::Compiler.new.compile(xml)
    expect(second.layout_spec).to eq(layout_spec)
    expect(second.flowables.length).to eq(result.flowables.length)
    expect(second.diagnostics.map(&:code)).to eq(result.diagnostics.map(&:code))
  end
end
