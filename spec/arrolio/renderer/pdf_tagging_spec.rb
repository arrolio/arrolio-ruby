# frozen_string_literal: true

require 'spec_helper'
require 'stringio'

RSpec.describe 'Renderer::Pdf tagged output' do
  let(:flavor_dir) { File.expand_path('../../fixtures/flavors/sample', __dir__) }

  let(:xml) do
    <<~XML
      <?xml version="1.0" encoding="UTF-8"?>
      <metanorma xmlns="https://www.metanorma.org/ns/standoc" type="presentation">
        <bibdata type="standard">
          <title language="en" type="main">Tagged test</title>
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
            <p id="p1">See <fmt-xref target="c2">2</fmt-xref> for details.</p>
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

  let(:plain_xml) do
    xml.sub(%r{<p id="p1">.*?</p>}, '<p id="p1">Plain paragraph.</p>')
  end

  def render_pdf(source, metadata: {})
    io = StringIO.new
    Arrolio::ConfigDrivenPipeline.render(source, io: io, flavor_dir: flavor_dir,
                                                 metadata: metadata)
    io.string
  end

  def reopen(bytes)
    Eikogram::Pdf::Document.new(io: StringIO.new(bytes))
  end

  def structure_root(doc)
    doc.resolve(doc.catalog.value[:StructTreeRoot])
  end

  def document_element(doc)
    doc.resolve(structure_root(doc).value[:K])
  end

  def page_content(doc, page)
    doc.resolve(page.value[:Contents]).decoded_stream
  end

  def structure_kids(doc)
    document_element(doc).value[:K].map { |ref| doc.resolve(ref) }
  end

  def minimal_layout
    Arrolio::LayoutSpec::Loader.load(<<~YAML)
      default_page_template: body
      page_templates:
        body: { page_size: A4, margins: { all: 50 } }
      styles:
        body: { font_name: Times-Roman, font_size: 11 }
    YAML
  end

  describe 'structure tree' do
    it 'attaches StructTreeRoot, MarkInfo, Lang and ViewerPreferences' do
      doc = reopen(render_pdf(plain_xml, metadata: { lang: 'de-CH' }))
      catalog = doc.catalog.value
      expect(structure_root(doc).value[:Type]).to eq(:StructTreeRoot)
      expect(catalog[:MarkInfo]).to eq({ Marked: true })
      expect(catalog[:Lang]).to eq('de-CH')
      expect(catalog[:ViewerPreferences]).to eq({ DisplayDocTitle: true })
    end

    it 'defaults the document language to en' do
      doc = reopen(render_pdf(plain_xml))
      expect(doc.catalog.value[:Lang]).to eq('en')
    end

    it 'roots the tree under a Document element in the PDF 2.0 namespace' do
      doc = reopen(render_pdf(plain_xml))
      document_elem = document_element(doc)
      expect(document_elem.value[:S]).to eq(:Document)
      namespace = doc.resolve(document_elem.value[:NS])
      expect(namespace.value[:NS]).to eq('http://iso.org/pdf2/ssn')
      namespaces = structure_root(doc).value[:Namespaces]
      expect(namespaces).to eq([document_elem.value[:NS]])
    end

    it 'creates heading and paragraph structure elements pointing at their pages' do
      doc = reopen(render_pdf(plain_xml))
      kids = structure_kids(doc)
      expect(kids.map { |kid| kid.value[:S] }).to include(:H1, :P)
      expect(kids.count { |kid| kid.value[:S] == :H1 }).to eq(2)
      expect(kids.all? { |kid| kid.value[:Pg].is_a?(Eikogram::Pdf::Model::Reference) })
        .to be(true)
    end

    it 'writes the ParentTree and StructParents per page' do
      doc = reopen(render_pdf(plain_xml))
      root = structure_root(doc)
      parent_tree = doc.resolve(root.value[:ParentTree])
      expect(parent_tree.value[:Nums]).not_to be_empty
      expect(root.value[:ParentTreeNextKey]).to eq(doc.pages.count)
      doc.pages.each_with_index do |page, index|
        expect(page.value[:StructParents]).to eq(index)
      end
    end

    it 'emits marked content for text blocks and artifacts for pagination' do
      doc = reopen(render_pdf(plain_xml))
      pages = doc.pages.to_a
      expect(page_content(doc, pages.first)).to include('/MCID')
      expect(page_content(doc, pages.first)).to include('BDC')
      header_content = page_content(doc, pages[1])
      expect(header_content).to include('/Artifact')
      expect(header_content).to include('/Type /Pagination')
    end

    it 'tags heading flowables by their heading level' do
      layout = minimal_layout
      style = layout.resolve_style(:body)
      flowables = [
        Arrolio::Flowables::HeadingFlowable.new('Heading', level: 2, style: style),
        Arrolio::Flowables::TextFlowable.new(
          [Arrolio::InlineRun.new('Paragraph', style: style)], style: style
        )
      ]
      pages = Arrolio::Engine::Paged.new(layout_spec: layout,
                                         flowables: flowables).layout
      io = StringIO.new
      Arrolio::Renderer::Pdf.new.render(pages, io: io)
      doc = reopen(io.string)
      expect(structure_kids(doc).map { |kid| kid.value[:S] }).to eq([:H2, :P])
    end
  end

  describe 'figures' do
    let(:png_hex) do
      '89504e470d0a1a0a0000000d49484452000000010000000108060000001f15c489' \
        '0000000d49444154789c636060600000000500010d0a2db40000000049454e44' \
        'ae426082'
    end

    it 'tags image boxes as Figure marked content with /Alt' do
      path = File.join(Dir.mktmpdir('arrolio-tag'), 'pixel.png')
      File.binwrite(path, [png_hex].pack('H*'))
      region = Arrolio::Output::Region.new(
        name: :body, x: 50, y: 50, width: 495, height: 700,
        placed_boxes: [
          Arrolio::Output::PlacedBox.image(x: 60, y: 300, width: 48, height: 48,
                                           image_ref: path, alt: 'A pixel')
        ]
      )
      page = Arrolio::Output::Page.new(
        number: 1, template_name: :body, page_size: [595.28, 841.89],
        regions: { body: region }
      )
      io = StringIO.new
      Arrolio::Renderer::Pdf.new.render([page], io: io)
      doc = reopen(io.string)
      figure = structure_kids(doc).first
      expect(figure.value[:S]).to eq(:Figure)
      expect(figure.value[:Alt]).to eq('A pixel')
      expect(page_content(doc, doc.pages.first)).to include('/Figure')
    end
  end

  describe 'outline' do
    it 'renders /Outlines from the layout heading entries' do
      doc = reopen(render_pdf(plain_xml))
      items = doc.outline.to_a
      expect(items.map { |item| item.value[:Title] })
        .to eq(['1 Introduction', '2 Second'])
      root = doc.resolve(doc.catalog.value[:Outlines])
      expect(items.first.value[:Parent]).to eq(root.ref)
      expect(items.last.value[:Parent]).to eq(root.ref)
      expect(items.first.value[:Next]).to eq(items.last.ref)
    end

    it 'targets the heading structure element with a structure destination' do
      doc = reopen(render_pdf(plain_xml))
      dest = doc.outline.to_a.first.value[:Dest]
      expect(dest[:D].first).to eq(doc.pages[1].ref)
      target = doc.resolve(dest[:SD].first)
      expect(target.value[:S]).to eq(:H1)
    end
  end

  describe 'XMP metadata' do
    let(:metadata) do
      { title: 'Tagged test', author: 'Jane Doe',
        created_at: Time.utc(2026, 12, 25, 9, 30, 0),
        modified_at: Time.utc(2026, 12, 26, 10, 0, 0) }
    end

    it 'writes the XMP packet as the catalog /Metadata stream' do
      doc = reopen(render_pdf(plain_xml, metadata: metadata))
      stream = doc.resolve(doc.catalog.value[:Metadata])
      expect(stream.value[:Type]).to eq(:Metadata)
      expect(stream.value[:Subtype]).to eq(:XML)
      xmp = stream.decoded_stream
      expect(xmp).to include('<dc:title>')
      expect(xmp).to include('<xmp:CreateDate>2026-12-25T09:30:00+00:00</xmp:CreateDate>')
      expect(xmp).to include('<xmp:ModifyDate>2026-12-26T10:00:00+00:00</xmp:ModifyDate>')
    end

    it 'omits dates when the metadata has none and renders identical bytes' do
      first = render_pdf(plain_xml, metadata: { title: 'Tagged test' })
      second = render_pdf(plain_xml, metadata: { title: 'Tagged test' })
      expect(first).to eq(second)
      doc = reopen(first)
      xmp = doc.resolve(doc.catalog.value[:Metadata]).decoded_stream
      expect(xmp).not_to include('<xmp:CreateDate>')
      expect(xmp).not_to include('<xmp:ModifyDate>')
    end

    it 'renders identical bytes when dates come from metadata' do
      first = render_pdf(plain_xml, metadata: metadata)
      second = render_pdf(plain_xml, metadata: metadata)
      expect(first).to eq(second)
    end
  end

  describe 'internal links' do
    it 'resolves an xref target to a /GoTo destination on the anchor page' do
      doc = reopen(render_pdf(xml))
      links = doc.annotations.each_link.to_a
      expect(links.length).to eq(1)
      annot = links.first
      expect(annot.value[:Subtype]).to eq(:Link)
      expect(annot.value[:F]).to eq(4)
      action = doc.resolve(annot.value[:A])
      expect(action.value[:S]).to eq(:GoTo)
      expect(action.value[:D]).to eq([doc.pages[2].ref, :Fit])
    end

    it 'associates the link annotation with the enclosing paragraph element' do
      doc = reopen(render_pdf(xml))
      annot = doc.annotations.each_link.first
      key = annot.value[:StructParent]
      expect(key).to eq(doc.pages.count)
      root = structure_root(doc)
      nums = doc.resolve(root.value[:ParentTree]).value[:Nums]
      elem = doc.resolve(nums[nums.index(key) + 1])
      expect(elem.value[:S]).to eq(:P)
      objr = elem.value[:K].last
      expect(objr[:Type]).to eq(:OBJR)
      expect(objr[:Obj]).to eq(annot.ref)
      expect(doc.pages[1].value[:Tabs]).to eq(:S)
    end

    it 'resolves a forward #anchor href to the anchor box page' do
      layout = minimal_layout
      body = layout.resolve_style(:body)
      link_run = Arrolio::InlineRun.new('anchor', style: body, href: '#c2')
      target_run = Arrolio::InlineRun.new('target', style: body)
      flowables = [
        Arrolio::Flowables::TextFlowable.new([link_run], style: body),
        Arrolio::Flowables::PageBreak.new,
        Arrolio::Flowables::TextFlowable.new(
          [target_run], style: body, anchor_id: 'c2'
        )
      ]
      engine = Arrolio::Engine::Paged.new(layout_spec: layout, flowables: flowables)
      pages = engine.layout
      io = StringIO.new
      Arrolio::Renderer::Pdf.new.render(pages, io: io, context: engine.context)
      doc = reopen(io.string)
      action = doc.resolve(doc.annotations.each_link.first.value[:A])
      expect(action.value[:S]).to eq(:GoTo)
      expect(action.value[:D].first).to eq(doc.pages[1].ref)
    end

    it 'resolves a box link_dest to the anchor box page' do
      layout = minimal_layout
      body = layout.resolve_style(:body)
      line = Arrolio::TextLayout::Line.new([], width: 0.0, max_width: 100.0)
      anchor_box = Arrolio::Output::PlacedBox.text(
        x: 60, y: 600, width: 100, height: 12, lines: [line], line_height: 12,
        style: body, anchor_id: 'c2'
      )
      link_box = Arrolio::Output::PlacedBox.text(
        x: 60, y: 560, width: 100, height: 12, lines: [line], line_height: 12,
        style: body, link_dest: '#c2'
      )
      region = Arrolio::Output::Region.new(
        name: :body, x: 50, y: 50, width: 495, height: 700,
        placed_boxes: [anchor_box, link_box]
      )
      page = Arrolio::Output::Page.new(
        number: 1, template_name: :body, page_size: [595.28, 841.89],
        regions: { body: region }
      )
      io = StringIO.new
      Arrolio::Renderer::Pdf.new.render([page], io: io)
      doc = reopen(io.string)
      action = doc.resolve(doc.annotations.each_link.first.value[:A])
      expect(action.value[:S]).to eq(:GoTo)
      expect(action.value[:D].first).to eq(doc.pages.first.ref)
    end
  end

  describe 'round-trip' do
    it 're-reads the rendered PDF through the eikogram reader' do
      doc = reopen(render_pdf(xml, metadata: { title: 'Round trip' }))
      expect(doc.pages.count).to be >= 1
      expect(doc.catalog.value[:Type]).to eq(:Catalog)
      expect(doc.metadata.title).to eq('Round trip')
      expect(doc.outline.to_a).not_to be_empty
      expect(structure_root(doc).value[:Type]).to eq(:StructTreeRoot)
      expect(page_content(doc, doc.pages.first)).to include('EMC')
    end
  end
end
