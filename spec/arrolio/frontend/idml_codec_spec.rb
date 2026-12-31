# frozen_string_literal: true

require 'spec_helper'
require 'yaml'

RSpec.describe Arrolio::Frontend::Idml do
  let(:mimetype) { 'application/vnd.adobe.indesign-idml-package' }

  def build_package(entries)
    Arrolio::Frontend::Idml::Zip.write(entries)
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

  def base_entries # rubocop:disable Metrics/MethodLength
    {
      'mimetype' => mimetype,
      'META-INF/container.xml' => container_xml,
      'designmap.xml' => <<~XML,
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Document xmlns:idPkg="http://ns.adobe.com/AdobeInDesign/idml/1.0/packaging"
                  DOMVersion="13.0" Self="d" Title="Sample Document">
          <Language Self="Language/$ID/English: USA" Name="$ID/English: USA"
                    PrimaryLanguageName="$ID/English" />
          <Layer Self="layer1" Name="Text" Visible="true" Locked="false" />
          <Layer Self="layer2" Name="Notes" Visible="false" Locked="false" />
          <DocumentPreference PageWidth="595.276" PageHeight="841.89" PagesPerDocument="1" />
          <idPkg:Styles src="Resources/Styles.xml" />
          <idPkg:Fonts src="Resources/Fonts.xml" />
          <idPkg:Spread src="Spreads/Spread_1.xml" />
          <idPkg:Story src="Stories/Story_1.xml" />
        </Document>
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
                            Hyphenation="true" Underline="false" FillColor="#221E1F">
              <Properties>
                <Leading type="enumeration">Auto</Leading>
                <AppliedFont type="string">Times New Roman</AppliedFont>
              </Properties>
            </ParagraphStyle>
            <ParagraphStyle Self="ParagraphStyle/heading_1" Name="heading_1"
                            BasedOn="ParagraphStyle/body" PointSize="16"
                            Justification="LeftAlign" KeepWithNext="1">
              <Properties>
                <AppliedFont type="string">Times New Roman</AppliedFont>
              </Properties>
            </ParagraphStyle>
          </RootParagraphStyleGroup>
          <RootCharacterStyleGroup Self="cs">
            <CharacterStyle Self="CharacterStyle/emphasis" Name="emphasis"
                            BasedOn="CharacterStyle/body" FontStyle="Bold" Underline="true">
              <Properties>
                <AppliedFont type="string">Times New Roman</AppliedFont>
              </Properties>
            </CharacterStyle>
          </RootCharacterStyleGroup>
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
      'Stories/Story_1.xml' => <<~XML,
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <idPkg:Story xmlns:idPkg="http://ns.adobe.com/AdobeInDesign/idml/1.0/packaging">
          <Story Self="story1" AppliedTOCStyle="n" UserText="true">
            <ParagraphStyleRange AppliedParagraphStyle="ParagraphStyle/body">
              <CharacterStyleRange AppliedCharacterStyle="CharacterStyle/$ID/[No character style]">
                <Content>Hello</Content><Br/><Content>World</Content>
              </CharacterStyleRange>
              <CharacterStyleRange AppliedCharacterStyle="CharacterStyle/emphasis">
                <Content>!</Content>
              </CharacterStyleRange>
            </ParagraphStyleRange>
          </Story>
        </idPkg:Story>
      XML
      'Spreads/Spread_1.xml' => <<~XML
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <idPkg:Spread xmlns:idPkg="http://ns.adobe.com/AdobeInDesign/idml/1.0/packaging">
          <Spread Self="spread1" PageCount="1">
            <Page Self="page1" Name="1" GeometricBounds="0 0 841.89 595.276">
              <MarginPreference ColumnCount="2" ColumnGutter="18" Top="36" Bottom="36" Left="40" Right="40" />
            </Page>
            <TextFrame Self="frame1" ParentStory="story1" />
          </Spread>
        </idPkg:Spread>
      XML
    }
  end

  def build_zip(entries)
    build_package(entries.is_a?(Hash) ? entries.map { |name, data| [name, data] } : entries)
  end

  describe 'import' do
    it 'parses designmap, styles, fonts, stories and spreads' do # rubocop:disable RSpec/ExampleLength, RSpec/MultipleExpectations
      result = described_class.import(build_zip(base_entries))

      expect(result.diagnostics).to be_empty
      expect(result.document.metadata).to include(title: 'Sample Document', lang: 'en')
      expect(result.layout_spec.layers.map(&:id)).to eq(['layer1', 'layer2'])
      expect(result.layout_spec.layers.last.default).to be(false)
      expect(result.fonts.map(&:name)).to eq(['Times New Roman Regular'])
      expect(result.fonts.first.post_script_name).to eq('TimesNewRomanPSMT')

      body = result.layout_spec.styles.resolve(:body)
      expect(body.font_name).to eq('Times New Roman')
      expect(body.font_size).to eq(11.0)
      expect(body.align).to eq(:justify)
      expect(body.line_spacing).to be_within(0.001).of(1.2)
      expect(body.margin_top).to eq(6.0)
      expect(body.margin_bottom).to eq(8.0)
      expect(body.margin_left).to eq(12.0)
      expect(body.margin_right).to eq(4.0)
      expect(body.keep_together).to be(true)
      expect(body.keep_with_next).to be(true)
      expect(body.hyphenate).to be(true)

      heading = result.layout_spec.styles.resolve(:heading_1)
      expect(heading.font_name).to eq('Times New Roman')
      expect(heading.font_size).to eq(16.0)
      expect(heading.align).to eq(:left)
      expect(heading.margin_top).to eq(6.0)

      template = result.layout_spec.page_template(:body)
      expect(template.width).to be_within(0.01).of(595.276)
      expect(template.height).to be_within(0.01).of(841.89)
      expect(template.margins[:left]).to eq(40.0)
      expect(template.columns).to eq(2)
      expect(template.column_gap).to eq(18.0)
      expect(result.pages.first.template).to eq(:body)
      expect(result.frames.map(&:story_id)).to eq(['story1'])
    end

    it 'compiles story paragraphs, line breaks and named character-style spans' do
      result = described_class.import(build_zip(base_entries))
      paragraph = result.document.sections.first.children.first

      expect(paragraph).to be_a(Arrolio::Content::Paragraph)
      expect(paragraph.inline_runs.map(&:text)).to eq(["Hello\nWorld", '!'])
      expect(paragraph.inline_runs.first.style.font_size).to eq(11.0)
      expect(paragraph.inline_runs.last.style.font_name).to eq('Times New Roman Bold')
      expect(paragraph.inline_runs.last.style.underline).to be(true)
    end

    it 'reconstructs a heading section from heading_* paragraph styles' do
      entries = base_entries
      entries['Stories/Story_1.xml'] = <<~XML
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <idPkg:Story xmlns:idPkg="http://ns.adobe.com/AdobeInDesign/idml/1.0/packaging">
          <Story Self="story1">
            <ParagraphStyleRange AppliedParagraphStyle="ParagraphStyle/heading_1">
              <CharacterStyleRange AppliedCharacterStyle="CharacterStyle/$ID/[No character style]">
                <Content>Introduction</Content>
              </CharacterStyleRange>
            </ParagraphStyleRange>
            <ParagraphStyleRange AppliedParagraphStyle="ParagraphStyle/body">
              <CharacterStyleRange AppliedCharacterStyle="CharacterStyle/$ID/[No character style]">
                <Content>Body text</Content>
              </CharacterStyleRange>
            </ParagraphStyleRange>
          </Story>
        </idPkg:Story>
      XML
      result = described_class.import(build_zip(entries))
      section = result.document.sections.first

      expect(section.title).to eq('Introduction')
      expect(section.level).to eq(1)
      expect(section.title_style_id).to eq(:heading_1)
      expect(section.children.first.text).to eq('Body text')
    end

    it 'reports typed diagnostics for missing parts, unsupported elements, unresolved refs and malformed XML' do
      entries = base_entries
      entries.delete('Resources/Fonts.xml')
      entries['Stories/Story_1.xml'] = <<~XML
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <idPkg:Story xmlns:idPkg="http://ns.adobe.com/AdobeInDesign/idml/1.0/packaging">
          <Story Self="story1">
            <ParagraphStyleRange AppliedParagraphStyle="ParagraphStyle/missing">
              <CharacterStyleRange AppliedCharacterStyle="CharacterStyle/emphasis">
                <Content>Text</Content>
                <UnsupportedElement/>
              </CharacterStyleRange>
            </ParagraphStyleRange>
          </Story>
        </idPkg:Story>
      XML
      entries['Stories/Story_2.xml'] = '<Story Self="story2"><ParagraphStyleRange>'
      entries['designmap.xml'] = entries['designmap.xml'].sub(
        '</Document>',
        '<idPkg:Story src="Stories/Story_2.xml" /></Document>'
      )
      result = described_class.import(build_zip(entries))
      codes = result.diagnostics.map(&:code)

      expect(codes).to include('ARO-IDML-001', 'ARO-IDML-004', 'ARO-IDML-002',
                               'ARO-IDML-005')
      expect(result.diagnostics.map(&:source).all? { |s| s['stage'] == 'frontend-idml' }).to be(true)
    end

    it 'rejects non-ZIP and wrong-mimetype packages with typed errors' do
      expect { described_class.import('not a zip file') }
        .to raise_error(Arrolio::Frontend::Idml::PackageError, /not a ZIP/)
      wrong = base_entries.merge('mimetype' => 'text/plain')
      expect { described_class.import(build_zip(wrong)) }
        .to raise_error(Arrolio::Frontend::Idml::PackageError, /mimetype/)
      missing = base_entries.except('mimetype')
      expect { described_class.import(build_zip(missing)) }
        .to raise_error(Arrolio::Frontend::Idml::PackageError, /mimetype/)
    end
  end

  describe 'export and round-trip' do
    let(:layout_spec) do
      Arrolio::LayoutSpec::Loader.load(<<~YAML)
        default_page_template: body
        page_templates:
          body:
            page_size: A4
            margins: { top: 20mm, right: 20mm, bottom: 20mm, left: 20mm }
        styles:
          body:
            font_name: Times-Roman
            font_size: 11
            align: justify
            line_spacing: 1.2
            margin_bottom: 6
          strong:
            font_name: Times-Bold
            font_size: 11
          heading_1:
            parent: body
            font_name: Times-Bold
            font_size: 16
            align: left
            keep_with_next: true
      YAML
    end

    let(:body_style) { layout_spec.styles.resolve(:body) }
    let(:strong_style) { layout_spec.styles.resolve(:strong) }
    let(:document) do
      paragraph = Arrolio::Content::Paragraph.new(
        [
          Arrolio::InlineRun.new('Hello ', style: body_style),
          Arrolio::InlineRun.new('world', style: strong_style)
        ],
        style_id: :body
      )
      section = Arrolio::Content::Section.new(
        title: 'Introduction', level: 1, children: [paragraph]
      )
      Arrolio::Content::Document.new(
        metadata: { title: 'Round Trip', lang: 'en' },
        sections: [section], preface: [], bibliography: []
      )
    end

    it 'writes a deterministic minimal package with mimetype first and stored' do
      first = described_class.export(document: document, layout_spec: layout_spec)
      second = described_class.export(document: document, layout_spec: layout_spec)

      expect(first).to eq(second)
      expect(first.byteslice(0, 4)).to eq("PK\x03\x04".b)
      expect(first.byteslice(8, 2).unpack1('v')).to eq(0)
      expect(first.byteslice(30, 8)).to eq('mimetype')
      entries = Arrolio::Frontend::Idml::Zip.read(first)
      expect(entries.keys).to eq(
        ['mimetype', 'META-INF/container.xml', 'designmap.xml',
         'Resources/Fonts.xml', 'Resources/Styles.xml',
         'Spreads/Spread_1.xml', 'Stories/Story_1.xml']
      )
      expect(entries['mimetype']).to eq(mimetype)
    end

    it 're-parses exported content and layout spec to an equivalent document' do
      bytes = described_class.export(document: document, layout_spec: layout_spec)
      imported = described_class.import(bytes)

      expect(imported.diagnostics).to be_empty
      expect(imported.document).to eq(document)
      expect(imported.layout_spec).to eq(layout_spec)
      expect(imported.fonts.map(&:family)).to include('Times-Roman', 'Times-Bold')
    end

    it 'preserves layers, columns and multiple sections through export and import' do # rubocop:disable RSpec/ExampleLength
      spec_hash = {
        'default_page_template' => 'body',
        'page_templates' => {
          'body' => {
            'page_size' => 'A4',
            'margins' => { 'top' => 36, 'right' => 36, 'bottom' => 36, 'left' => 36 },
            'columns' => { 'count' => 2, 'gap' => 12 }
          }
        },
        'styles' => {
          'body' => { 'font_name' => 'Times-Roman', 'font_size' => 11 },
          'heading_1' => { 'parent' => 'body', 'font_name' => 'Times-Bold',
                           'font_size' => 16 }
        },
        'layers' => [
          { 'id' => 'text', 'name' => 'Text', 'default' => true },
          { 'id' => 'notes', 'name' => 'Notes', 'default' => false }
        ]
      }
      layout = Arrolio::LayoutSpec::Loader.load(spec_hash)
      style = layout.styles.resolve(:body)
      sections = ['One', 'Two'].map do |title|
        par = Arrolio::Content::Paragraph.new(
          [Arrolio::InlineRun.new("Body #{title}", style: style)], style_id: :body
        )
        Arrolio::Content::Section.new(title: title, level: 1, children: [par])
      end
      doc = Arrolio::Content::Document.new(
        metadata: { title: 'Multi', lang: 'en' },
        sections: sections, preface: [], bibliography: []
      )
      imported = described_class.import(
        described_class.export(document: doc, layout_spec: layout)
      )

      expect(imported.document).to eq(doc)
      expect(imported.layout_spec).to eq(layout)
      expect(imported.layout_spec.page_template(:body).columns).to eq(2)
      expect(imported.layout_spec.layers.map(&:id)).to eq(['text', 'notes'])
    end
  end
end
