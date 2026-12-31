# frozen_string_literal: true

require 'spec_helper'
require 'json'

# rubocop:disable Layout/LineLength, Metrics/MethodLength, Metrics/AbcSize, RSpec/ExampleLength, RSpec/MultipleExpectations
RSpec.describe 'IDML full codec' do
  let(:mimetype) { 'application/vnd.adobe.indesign-idml-package' }

  def xml_attr(value)
    value.to_s.gsub('&', '&amp;').gsub('<', '&lt;').gsub('>', '&gt;')
         .gsub('"', '&quot;')
  end

  def container_xml
    <<~XML
      <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
      <container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
        <rootfiles>
          <rootfile full-path="designmap.xml" media-type="text/xml"/>
        </rootfiles>
      </container>
    XML
  end

  def image_labels_xml
    pairs = [
      ['arrolio.image_style', 'figure_image'], ['arrolio.alt', 'Diagram'],
      ['arrolio.image_id', 'img1']
    ].map do |key, value|
      %(<KeyValuePair Key="#{key}" Value="#{xml_attr(value)}" />)
    end.join
    "<Properties><Label>#{pairs}</Label></Properties>"
  end

  def rich_entries # rubocop:disable Metrics/MethodLength
    annotations = JSON.generate([
      { 'id' => 'a1', 'target' => 'p1', 'kind' => 'gloss',
        'params' => { 'note' => 'hi' }, 'headword' => 'term',
        'layer' => 'notes', 'order' => 1, 'contributor' => 'scholar' }
    ])
    layer_conditions = JSON.generate(['tech'])
    {
      'mimetype' => mimetype,
      'META-INF/container.xml' => container_xml,
      'XML/BackingStory.xml' => <<~XML,
        <?xml version="1.0" encoding="UTF-8"?>
        <idPkg:BackingStory xmlns:idPkg="http://ns.adobe.com/AdobeInDesign/idml/1.0/packaging">
          <XMLBackingStory>
            <XMLElement Self="xe1" MarkupTag="p" Value="Backing text" />
          </XMLBackingStory>
        </idPkg:BackingStory>
      XML
      'designmap.xml' => <<~XML,
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Document xmlns:idPkg="http://ns.adobe.com/AdobeInDesign/idml/1.0/packaging"
                  DOMVersion="13.0" Self="d" Title="Full Document">
          <Language Self="Language/$ID/English: USA" Name="$ID/English: USA"
                    PrimaryLanguageName="$ID/English" />
          <Layer Self="layer1" Name="Text" Visible="true" Locked="false">
            <Properties><Label><KeyValuePair Key="arrolio.conditions" Value="#{xml_attr(layer_conditions)}" /></Label></Properties>
          </Layer>
          <Layer Self="layer2" Name="Notes" Visible="false" Locked="false" />
          <Condition Self="cond1" Name="tech" Indicator="Red" Visible="true" Printable="true" />
          <DocumentPreference PageWidth="595.276" PageHeight="841.89" PagesPerDocument="1" />
          <Section Self="sec1" Name="Main" Length="2" PageStart="page1" ContinueNumbering="true" AlternateLayout="A4" />
          <Hyperlink Self="hl1" Name="Info" Source="source1" Visible="true">
            <Properties><Destination type="object">https://example.test</Destination></Properties>
          </Hyperlink>
          <Properties><Label><KeyValuePair Key="arrolio.annotations" Value="#{xml_attr(annotations)}" /></Label></Properties>
          <idPkg:MasterSpread src="MasterSpreads/MasterSpread_1.xml" />
          <idPkg:Styles src="Resources/Styles.xml" />
          <idPkg:Fonts src="Resources/Fonts.xml" />
          <idPkg:Graphic src="Resources/Graphic.xml" />
          <idPkg:Spread src="Spreads/Spread_1.xml" />
          <idPkg:Story src="Stories/Story_1.xml" />
          <idPkg:Story src="Stories/Story_2.xml" />
        </Document>
      XML
      'Resources/Graphic.xml' => <<~XML,
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <idPkg:Graphic xmlns:idPkg="http://ns.adobe.com/AdobeInDesign/idml/1.0/packaging">
          <Color Self="Color/Black" Name="Black" Model="Process" Space="CMYK" ColorValue="0 0 0 100" />
          <Color Self="Color/Paper" Name="Paper" Model="Process" Space="CMYK" ColorValue="0 0 0 0" />
          <Gradient Self="Gradient/Gradient 1" Name="Gradient 1" Type="Linear">
            <GradientStop Self="gs1" StopColor="Color/Black" Location="0" Midpoint="50" />
            <GradientStop Self="gs2" StopColor="Color/Paper" Location="100" Midpoint="50" />
          </Gradient>
        </idPkg:Graphic>
      XML
      'Resources/Styles.xml' => <<~XML,
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <idPkg:Styles xmlns:idPkg="http://ns.adobe.com/AdobeInDesign/idml/1.0/packaging">
          <RootParagraphStyleGroup Self="ps">
            <ParagraphStyle Self="ParagraphStyle/body" Name="body" FontStyle="Regular"
                            PointSize="11" Justification="FullyJustified"
                            AutoLeading="120" SpaceBefore="6" SpaceAfter="8"
                            LeftIndent="12" RightIndent="4" FirstLineIndent="18"
                            KeepAllLinesTogether="true" KeepWithNext="1"
                            Hyphenation="true" Underline="false" FillColor="#221E1F"
                            StrokeColor="Color/Black" Tracking="50"
                            Capitalization="AllCaps" StrikeThru="true">
              <Properties>
                <Leading type="enumeration">Auto</Leading>
                <AppliedFont type="string">Times New Roman</AppliedFont>
              </Properties>
            </ParagraphStyle>
            <ParagraphStyle Self="ParagraphStyle/heading_1" Name="heading_1"
                            BasedOn="ParagraphStyle/body" PointSize="16"
                            Justification="LeftAlign" KeepWithNext="1">
              <Properties><AppliedFont type="string">Times New Roman</AppliedFont></Properties>
            </ParagraphStyle>
          </RootParagraphStyleGroup>
          <RootCharacterStyleGroup Self="cs">
            <CharacterStyle Self="CharacterStyle/emphasis" Name="emphasis"
                            BasedOn="CharacterStyle/body" FontStyle="Bold Italic"
                            Underline="true">
              <Properties><AppliedFont type="string">Times New Roman</AppliedFont></Properties>
            </CharacterStyle>
          </RootCharacterStyleGroup>
          <RootObjectStyleGroup Self="os">
            <ObjectStyle Self="ObjectStyle/object_rect" Name="object_rect"
                         FillColor="#ff0000" StrokeColor="#000000" StrokeWeight="1" />
          </RootObjectStyleGroup>
          <RootTableStyleGroup Self="ts">
            <TableStyle Self="TableStyle/table" Name="table" FillColor="#eeeeee" />
          </RootTableStyleGroup>
          <RootCellStyleGroup Self="cells">
            <CellStyle Self="CellStyle/table_cell" Name="table_cell"
                       Justification="CenterAlign" FillColor="#ffffff" />
          </RootCellStyleGroup>
        </idPkg:Styles>
      XML
      'Resources/Fonts.xml' => <<~XML,
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <idPkg:Fonts xmlns:idPkg="http://ns.adobe.com/AdobeInDesign/idml/1.0/packaging">
          <FontFamily Self="f1" Name="Times New Roman">
            <Font Self="f1-r" FontFamily="Times New Roman" Name="Times New Roman Regular"
                  PostScriptName="TimesNewRomanPSMT" FontStyleName="Regular" />
          </FontFamily>
        </idPkg:Fonts>
      XML
      'MasterSpreads/MasterSpread_1.xml' => <<~XML,
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <idPkg:MasterSpread xmlns:idPkg="http://ns.adobe.com/AdobeInDesign/idml/1.0/packaging">
          <MasterSpread Self="master1" Name="A-Master" PageCount="1">
            <Page Self="mpage" Name="A" GeometricBounds="0 0 841.89 595.276" />
            <Rectangle Self="mrect" ItemLayer="layer1" FillColor="Color/Black"
                       ItemTransform="1 0 0 1 0 0" />
          </MasterSpread>
        </idPkg:MasterSpread>
      XML
      'Spreads/Spread_1.xml' => <<~XML,
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <idPkg:Spread xmlns:idPkg="http://ns.adobe.com/AdobeInDesign/idml/1.0/packaging">
          <Spread Self="spread1" PageCount="1">
            <Page Self="page1" Name="1" GeometricBounds="0 0 841.89 595.276">
              <MarginPreference ColumnCount="2" ColumnGutter="18" Top="36"
                                Bottom="36" Left="40" Right="40" />
            </Page>
            <TextFrame Self="frame1" ParentStory="story1" NextTextFrame="frame2"
                       GeometricBounds="10 20 200 300" ItemTransform="1 0 0 1 10 20">
              <TextWrapPreference TextWrapMode="BoundingBox">
                <Properties><TextWrapOffset Top="4" Left="5" Bottom="6" Right="7" /></Properties>
              </TextWrapPreference>
            </TextFrame>
            <TextFrame Self="frame2" ParentStory="story1" PreviousTextFrame="frame1"
                       GeometricBounds="0 0 100 100" ItemTransform="1 0 0 1 0 0" />
            <Rectangle Self="spread-rect" ItemLayer="layer1" FillColor="Gradient/Gradient 1"
                       StrokeColor="Color/Black" StrokeWeight="2" ItemTransform="1 0 0 1 5 6">
              <PathGeometry><GeometryPathType PathOpen="false"><PathPointArray>
                <PathPointType Anchor="0 0" LeftDirection="0 0" RightDirection="0 0" />
                <PathPointType Anchor="100 0" LeftDirection="100 0" RightDirection="100 0" />
              </PathPointArray></GeometryPathType></PathGeometry>
            </Rectangle>
            <Oval Self="oval1" ItemLayer="layer1" FillColor="Color/Paper" />
            <Polygon Self="poly1" ItemLayer="layer1" FillColor="Color/Black" />
            <GraphicLine Self="line1" ItemLayer="layer1" StrokeColor="Color/Black" />
            <Group Self="group1" ItemTransform="1 0 0 1 0 0">
              <Rectangle Self="child-rect" ItemLayer="layer1" FillColor="Color/Black" />
            </Group>
            <Image Self="page-img" Space="images/page.png" ItemTransform="1 0 0 1 0 0">
              <Link Self="page-link" LinkResourceURI="images/page.png" />
            </Image>
          </Spread>
        </idPkg:Spread>
      XML
      'Stories/Story_1.xml' => <<~XML,
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <idPkg:Story xmlns:idPkg="http://ns.adobe.com/AdobeInDesign/idml/1.0/packaging">
          <Story Self="story1" AppliedTOCStyle="n" UserText="true">
            <StoryPreference StoryOrientation="Horizontal" StoryDirection="LeftToRightDirection" />
            <ParagraphStyleRange AppliedParagraphStyle="ParagraphStyle/body">
              <CharacterStyleRange AppliedCharacterStyle="CharacterStyle/$ID/[No character style]">
                <Content>Visit </Content>
                <HyperlinkTextSource Self="source1" Name="Info">
                  <CharacterStyleRange AppliedCharacterStyle="CharacterStyle/emphasis">
                    <Content>site</Content>
                  </CharacterStyleRange>
                </HyperlinkTextSource>
                <Bookmark Self="bm1" Name="Mark" />
                <CrossReferenceSource Self="xref1" Name="See" AppliedFormat="fmt">
                  <CharacterStyleRange AppliedCharacterStyle="CharacterStyle/$ID/[No character style]">
                    <Content>See page </Content>
                  </CharacterStyleRange>
                  <CharacterStyleRange AppliedCharacterStyle="CharacterStyle/$ID/[No character style]">
                    <TextVariableInstance ResultText="3" />
                  </CharacterStyleRange>
                </CrossReferenceSource>
                <Footnote Self="fn1" Marker="1">
                  <ParagraphStyleRange AppliedParagraphStyle="ParagraphStyle/body">
                    <CharacterStyleRange AppliedCharacterStyle="CharacterStyle/$ID/[No character style]">
                      <Content>Footnote body</Content>
                    </CharacterStyleRange>
                  </ParagraphStyleRange>
                </Footnote>
                <AnchoredObject Self="anchor1">
                  <Rectangle Self="rect-story">#{image_labels_xml}<Image Self="img-story" Space="images/pic.png"><Properties><GraphicBounds Left="0" Top="0" Right="200" Bottom="100" /></Properties><Link Self="link-story" LinkResourceURI="images/pic.png" /></Image></Rectangle>
                </AnchoredObject>
                <Table Self="table1" HeaderRowCount="1" BodyRowCount="1" FooterRowCount="0"
                       ColumnCount="2" AppliedTableStyle="TableStyle/table">
                  <Row Self="r0" MinimumHeight="14" />
                  <Row Self="r1" MinimumHeight="12" />
                  <Column Self="c0" SingleColumnWidth="100" />
                  <Column Self="c1" SingleColumnWidth="150" />
                  <Cell Self="cell00" Name="0:0" ColumnSpan="2" RowSpan="1"
                        AppliedCellStyle="CellStyle/table_cell" Justification="CenterAlign">
                    <ParagraphStyleRange AppliedParagraphStyle="ParagraphStyle/body">
                      <CharacterStyleRange AppliedCharacterStyle="CharacterStyle/$ID/[No character style]"><Content>Header</Content></CharacterStyleRange>
                    </ParagraphStyleRange>
                  </Cell>
                  <Cell Self="cell10" Name="0:1" RowSpan="1" ColumnSpan="1"
                        AppliedCellStyle="CellStyle/$ID/[None]" VerticalJustification="BottomAlign">
                    <ParagraphStyleRange AppliedParagraphStyle="ParagraphStyle/body">
                      <CharacterStyleRange AppliedCharacterStyle="CharacterStyle/$ID/[No character style]"><Content>A1</Content></CharacterStyleRange>
                    </ParagraphStyleRange>
                  </Cell>
                  <Cell Self="cell11" Name="1:1" RowSpan="1" ColumnSpan="1"
                        AppliedCellStyle="CellStyle/$ID/[None]">
                    <ParagraphStyleRange AppliedParagraphStyle="ParagraphStyle/body">
                      <CharacterStyleRange AppliedCharacterStyle="CharacterStyle/$ID/[No character style]"><Content>B1</Content></CharacterStyleRange>
                    </ParagraphStyleRange>
                  </Cell>
                </Table>
              </CharacterStyleRange>
            </ParagraphStyleRange>
          </Story>
        </idPkg:Story>
      XML
      'Stories/Story_2.xml' => <<~XML
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <idPkg:Story xmlns:idPkg="http://ns.adobe.com/AdobeInDesign/idml/1.0/packaging">
          <Story Self="story2" AppliedTOCStyle="n" UserText="true">
            <ParagraphStyleRange AppliedParagraphStyle="ParagraphStyle/body">
              <CharacterStyleRange AppliedCharacterStyle="CharacterStyle/$ID/[No character style]">
                <Content>Second story</Content>
              </CharacterStyleRange>
            </ParagraphStyleRange>
          </Story>
        </idPkg:Story>
      XML
    }
  end

  def zip(entries)
    Arrolio::Frontend::Idml::Zip.write(entries.to_a)
  end

  describe 'rich package import' do
    let(:result) { Arrolio::Frontend::Idml.import(zip(rich_entries)) }

    it 'reads graphic resources, layers, conditions, sections and masters' do
      expect(result.diagnostics).to be_empty
      expect(result.swatches.map(&:name)).to eq(['Black', 'Paper'])
      expect(result.swatches.first.model).to eq('Process')
      expect(result.gradients.first.stops.length).to eq(2)
      expect(result.gradients.first.stops.first['location']).to eq(0.0)
      expect(result.conditions.map { |item| item['name'] }).to eq(['tech'])
      expect(result.layout_spec.layers.first.conditions).to eq(['tech'])
      expect(result.sections.first.name).to eq('Main')
      expect(result.sections.first.length).to eq(2)
      expect(result.master_spreads.first.id).to eq('master1')
      expect(result.master_spreads.first.pages.first['name']).to eq('A')
    end

    it 'reads object, table, cell and typography styles' do
      expect(result.object_styles[:object_rect][:fill_color]).to eq('#ff0000')
      expect(result.table_styles[:table][:fill_color]).to eq('#eeeeee')
      expect(result.cell_styles[:table_cell][:align]).to eq(:center)
      body = result.layout_spec.styles.resolve(:body)
      expect(body.font_size).to eq(11.0)
      expect(body.character_spacing).to be_within(0.001).of(0.55)
      expect(body.text_transform).to eq('uppercase')
      expect(body.text_decoration).to eq('line-through')
      expect(body.fill_color).to eq('#221e1f')
      expect(body.stroke_color).to eq('black')
      emphasis = result.layout_spec.styles.resolve(:emphasis)
      expect(emphasis.font_weight).to eq('bold')
      expect(emphasis.font_style).to eq('italic')
      expect(emphasis.font_name).to eq('Times New Roman Bold Italic')
    end

    it 'reads page items, transforms, paths, fills and groups' do
      rect = result.page_items.find { |item| item.id == 'spread-rect' }
      expect(rect.kind).to eq('Rectangle')
      expect(rect.layer).to eq('layer1')
      expect(rect.transform).to eq([1.0, 0.0, 0.0, 1.0, 5.0, 6.0])
      expect(rect.fill_color).to eq('Gradient/Gradient 1')
      expect(rect.stroke_weight).to eq(2.0)
      expect(rect.path.length).to eq(2)
      expect(rect.path.first['anchor']).to eq([0.0, 0.0])
      kinds = result.page_items.map(&:kind).uniq
      expect(kinds).to include('Rectangle', 'Oval', 'Polygon', 'GraphicLine',
                               'Group', 'Image', 'TextFrame')
      child = result.page_items.find { |item| item.id == 'child-rect' }
      expect(child.properties['group']).to eq('group1')
      page_image = result.page_items.find { |item| item.id == 'page-img' }
      expect(page_image.properties['link']).to eq('images/page.png')
      expect(result.page_items.any? { |item| item.page.nil? }).to be(true)
    end

    it 'reads frames, text wrap preferences and threaded story order' do
      expect(result.frames.map(&:story_id)).to eq(['story1', 'story1', 'story2'])
      first = result.frames.first
      expect(first.next_frame).to eq('frame2')
      expect(first.transform).to eq([1.0, 0.0, 0.0, 1.0, 10.0, 20.0])
      expect(first.text_wrap['TextWrapMode']).to eq('BoundingBox')
      expect(first.text_wrap['offset']['Top']).to eq(4.0)
      expect(result.document.sections.length).to eq(2)
      expect(result.document.sections.first.children.first.text)
        .to include('Visit site')
    end

    it 'reads tables, cells, footnotes, images, links, bookmarks and backing story' do
      section = result.document.sections.first
      paragraph = section.children.first
      expect(paragraph.inline_runs.map(&:text).join).to include('See page 3')
      expect(paragraph.inline_runs.any? { |run| run.href == 'https://example.test' }).to be(true)
      expect(paragraph.footnote_refs).to eq(['fn1'])
      expect(result.document.footnotes.first.body_text).to eq('Footnote body')
      table = section.children.find { |child| child.is_a?(Arrolio::Content::Table) }
      expect(table.header.length).to eq(1)
      expect(table.header.first.cells.first.colspan).to eq(2)
      expect(table.header.first.cells.first.align).to eq(:center)
      expect(table.body.first.cells.first.valign).to eq(:bottom)
      expect(table.column_widths).to eq([100.0, 150.0])
      image = section.children.find { |child| child.is_a?(Arrolio::Content::Image) }
      expect(image).to have_attributes(src: 'images/pic.png', width: 200.0,
                                       height: 100.0, alt: 'Diagram', id: 'img1')
      expect(result.links.first['destination']).to eq('https://example.test')
      expect(result.bookmarks.first['name']).to eq('Mark')
      expect(result.cross_references.first['name']).to eq('See')
      expect(result.xml_backing.first['elements'].first['tag']).to eq('p')
      expect(result.document.annotations.first.kind).to eq('gloss')
    end
  end

  describe 'round-trip and determinism' do
    let(:layout_spec) do
      Arrolio::LayoutSpec::Loader.build_from_hash(
        'default_page_template' => 'body',
        'page_templates' => {
          'body' => {
            'page_size' => 'A4',
            'margins' => { 'top' => 36, 'right' => 36, 'bottom' => 36, 'left' => 36 }
          }
        },
        'styles' => {
          'body' => {
            'font_name' => 'Times New Roman', 'font_size' => 11,
            'align' => 'justify', 'line_spacing' => 1.2, 'margin_bottom' => 6,
            'character_spacing' => 1.0, 'text_transform' => 'uppercase',
            'text_decoration' => 'line-through', 'fill_color' => '#221e1f'
          },
          'strong' => {
            'font_name' => 'Times New Roman Bold Italic', 'font_size' => 11,
            'font_weight' => 'bold', 'font_style' => 'italic',
            'underline' => true
          },
          'heading_1' => {
            'parent' => 'body', 'font_name' => 'Times New Roman Bold',
            'font_size' => 16, 'align' => 'left', 'keep_with_next' => true
          },
          'footnote' => { 'font_name' => 'Times New Roman', 'font_size' => 9 },
          'figure_image' => { 'font_name' => 'Times New Roman', 'font_size' => 9 },
          'table' => { 'font_name' => 'Times New Roman', 'font_size' => 10 },
          'table_cell' => { 'font_name' => 'Times New Roman', 'font_size' => 10 },
          'object_rect' => { 'font_name' => 'Times New Roman', 'font_size' => 10 }
        },
        'layers' => [
          { 'id' => 'text', 'name' => 'Text', 'default' => true,
            'conditions' => ['tech'] },
          { 'id' => 'notes', 'name' => 'Notes', 'default' => false }
        ]
      )
    end

    let(:document) do
      body = layout_spec.styles.resolve(:body)
      strong = layout_spec.styles.resolve(:strong)
      footnote_style = layout_spec.styles.resolve(:footnote)
      title_run = Arrolio::InlineRun.new('Intro',
                                         style: layout_spec.styles.resolve(:heading_1))
      paragraph = Arrolio::Content::Paragraph.new(
        [Arrolio::InlineRun.new('Hello ', style: body),
         Arrolio::InlineRun.new('world', style: strong)],
        style_id: :body, footnote_refs: ['fn1']
      )
      cell_a = Arrolio::Content::Table::Cell.new(
        [Arrolio::Content::Paragraph.new(
          [Arrolio::InlineRun.new('Header', style: body)], style_id: :body
        )],
        colspan: 2, style_id: :table_cell, align: :center
      )
      cell_b = Arrolio::Content::Table::Cell.new(
        [Arrolio::Content::Paragraph.new(
          [Arrolio::InlineRun.new('A1', style: body)], style_id: :body
        )],
        valign: :bottom, style_id: :table_cell
      )
      cell_c = Arrolio::Content::Table::Cell.new(
        [Arrolio::Content::Paragraph.new(
          [Arrolio::InlineRun.new('B1', style: body)], style_id: :body
        )], style_id: :table_cell
      )
      table = Arrolio::Content::Table.new(
        header: [Arrolio::Content::Table::Row.new([cell_a], min_height: 14.0)],
        body: [Arrolio::Content::Table::Row.new([cell_b, cell_c], min_height: 12.0)],
        column_widths: [100.0, 150.0], style_id: :table, id: 'tbl1'
      )
      image = Arrolio::Content::Image.new(
        'images/pic.png', width: 200.0, height: 100.0, alt: 'Figure',
        style_id: :figure_image, id: 'img1'
      )
      section = Arrolio::Content::Section.new(
        title: 'Intro', level: 1, title_style_id: :heading_1,
        children: [paragraph, table, image]
      )
      footnote = Arrolio::Content::Footnote.new(
        marker: '1', id: 'fn1',
        body: [Arrolio::Content::Paragraph.new(
          [Arrolio::InlineRun.new('Footnote body', style: footnote_style)],
          style_id: :footnote
        )]
      )
      annotation = Arrolio::Content::Annotation.new(
        id: 'a1', target: 'p1', kind: 'gloss',
        params: { 'note' => 'hi' }, headword: 'term', layer: 'notes',
        order: 1, contributor: 'scholar'
      )
      Arrolio::Content::Document.new(
        metadata: { title: 'Full Roundtrip', lang: 'en' },
        sections: [section], preface: [], bibliography: [],
        footnotes: [footnote], annotations: [annotation]
      )
    end

    it 'exports deterministic bytes with fixed entry order' do
      first = Arrolio::Frontend::Idml.export(document: document, layout_spec: layout_spec)
      second = Arrolio::Frontend::Idml.export(document: document, layout_spec: layout_spec)
      expect(first).to eq(second)
      entries = Arrolio::Frontend::Idml::Zip.read(first)
      expect(entries.keys).to eq(
        ['mimetype', 'META-INF/container.xml', 'designmap.xml',
         'Resources/Fonts.xml', 'Resources/Styles.xml',
         'Spreads/Spread_1.xml', 'Stories/Story_1.xml']
      )
    end

    it 'round-trips document, layout, styles and annotations deterministically' do
      bytes = Arrolio::Frontend::Idml.export(document: document, layout_spec: layout_spec)
      imported = Arrolio::Frontend::Idml.import(bytes)
      expect(imported.diagnostics).to be_empty
      expect(imported.document).to eq(document)
      expect(imported.layout_spec).to eq(layout_spec)
      expect(imported.object_styles.keys).to include(:object_rect)
      expect(imported.table_styles.keys).to include(:table)
      expect(imported.cell_styles.keys).to include(:table_cell)
      expect(imported.layout_spec.layers.first.conditions).to eq(['tech'])
    end

    it 'preserves tables with spans, footnotes, images and annotations' do
      bytes = Arrolio::Frontend::Idml.export(document: document, layout_spec: layout_spec)
      imported = Arrolio::Frontend::Idml.import(bytes)
      section = imported.document.sections.first
      table = section.children.find { |child| child.is_a?(Arrolio::Content::Table) }
      expect(table.id).to eq('tbl1')
      expect(table.header.first.cells.first.colspan).to eq(2)
      expect(table.body.first.cells.first.valign).to eq(:bottom)
      image = section.children.find { |child| child.is_a?(Arrolio::Content::Image) }
      expect(image.alt).to eq('Figure')
      expect(imported.document.footnotes.first.id).to eq('fn1')
      expect(imported.document.annotations.first.target).to eq('p1')
    end

    it 'parses real IDML fixtures without crashing when present' do
      fixtures = File.expand_path('~/src/mn/idml/spec/fixtures')
      skip 'idml fixture repository not available' unless Dir.exist?(fixtures)

      paths = Dir.glob(File.join(fixtures, '**', '*.idml')).first(4)
      skip 'no IDML fixture files' if paths.empty?

      paths.each do |path|
        result = Arrolio::Frontend::Idml.import(File.binread(path))
        expect(result.diagnostics.all? { |item| item.code.start_with?('ARO-IDML-') })
          .to be(true)
      end
    end
  end
end
# rubocop:enable Layout/LineLength, Metrics/MethodLength, Metrics/AbcSize, RSpec/ExampleLength, RSpec/MultipleExpectations
