# frozen_string_literal: true

require 'spec_helper'
require 'stringio'
require 'json'
require 'tmpdir'

RSpec.describe 'Accessibility, PDF/UA-2, WTPDF, PDF/A-4 and contrast audit' do
  let(:flavor_dir) { File.expand_path('../fixtures/flavors/sample', __dir__) }

  let(:sample_xml) do
    <<~XML
      <?xml version="1.0" encoding="UTF-8"?>
      <metanorma xmlns="https://www.metanorma.org/ns/standoc" type="presentation">
        <bibdata type="standard">
          <title language="en" type="main">Accessibility test</title>
          <docidentifier>ACC 1</docidentifier>
          <edition>1</edition>
        </bibdata>
        <sections>
          <clause id="c1">
            <fmt-title depth="1">
              <span class="fmt-caption-label"><semx element="autonum">1</semx></span>
              <semx element="title">Introduction</semx>
            </fmt-title>
            <p id="p1">See <fmt-xref target="c2">2</fmt-xref> for details.</p>
            <form-field type="text" name="full_name" value="Alice" page="1"
                        x="72" y="700" width="200" height="20" />
          </clause>
          <clause id="c2">
            <fmt-title depth="1">
              <span class="fmt-caption-label"><semx element="autonum">2</semx></span>
              <semx element="title">Second</semx>
            </fmt-title>
            <p id="p2">Second paragraph.</p>
          </clause>
        </sections>
      </metanorma>
    XML
  end

  def render_pipeline(xml = sample_xml, conformance: nil, metadata: {})
    io = StringIO.new
    Arrolio::ConfigDrivenPipeline.render(
      xml, io: io, flavor_dir: flavor_dir, conformance: conformance,
           metadata: metadata
    )
    Eikogram::Pdf::Document.new(io: StringIO.new(io.string))
  end

  def structure_root(doc)
    doc.resolve(doc.catalog.value[:StructTreeRoot])
  end

  def struct_children(doc, element)
    Array(element.value[:K]).filter_map do |kid|
      next unless kid.is_a?(Eikogram::Pdf::Model::Reference)

      doc.resolve(kid)
    end
  end

  def all_structure_elements(doc, element = nil, found = [])
    element ||= doc.resolve(structure_root(doc).value[:K])
    found << element
    struct_children(doc, element).each do |child|
      all_structure_elements(doc, child, found) if child.value[:Type].to_s == 'StructElem'
    end
    found
  end

  def minimal_layout
    Arrolio::LayoutSpec::Loader.load(<<~YAML)
      default_page_template: body
      page_templates:
        body: { page_size: A4, margins: { all: 50 } }
      styles:
        body: { font_name: Times-Roman, font_size: 11 }
        caption: { font_name: Times-Roman, font_size: 10, align: left }
    YAML
  end

  describe 'structure tree for composite content' do
    let(:png_path) do
      path = File.join(Dir.mktmpdir('arrolio-a11y'), 'pixel.png')
      hex = '89504e470d0a1a0a0000000d49484452000000010000000108060000001f15c489' \
            '0000000d49444154789c636060600000000500010d0a2db40000000049454e44' \
            'ae426082'
      File.binwrite(path, [hex].pack('H*'))
      path
    end

    let(:layout) { minimal_layout }
    let(:style) { layout.resolve_style(:body) }
    let(:caption_style) { layout.resolve_style(:caption) }

    def table_flowable
      header_cell = Arrolio::Content::Table::Cell.new(
        [Arrolio::Content::Paragraph.new(
          [Arrolio::Content::InlineRun.new('Header A', style_id: :body)],
          style_id: :body
        )]
      )
      data_cell = Arrolio::Content::Table::Cell.new(
        [Arrolio::Content::Paragraph.new(
          [Arrolio::Content::InlineRun.new('Value A', style_id: :body)],
          style_id: :body
        )]
      )
      table = Arrolio::Content::Table.new(
        header: [Arrolio::Content::Table::Row.new([header_cell])],
        body: [Arrolio::Content::Table::Row.new([data_cell])],
        id: 'tbl1'
      )
      Arrolio::Flowables::TableFlowable.new(table, style: style,
                                                   caption_text: 'Table caption',
                                                   caption_style: caption_style)
    end

    def flowables
      heading = Arrolio::Flowables::HeadingFlowable.new(
        'Heading', level: 1, id: 'h1', style: style
      )
      paragraph = Arrolio::Flowables::TextFlowable.new(
        [Arrolio::InlineRun.new('Intro paragraph', style: style)],
        style: style, anchor_id: 'p1'
      )
      list = Arrolio::Flowables::ListFlowable.new(
        [['■ ', [Arrolio::Flowables::TextFlowable.new(
          [Arrolio::InlineRun.new('Item one', style: style)], style: style
        )]]],
        kind: :bullet, style: style, id: 'list1'
      )
      image = Arrolio::Flowables::ImageFlowable.new(
        png_path, natural_width: 48, natural_height: 48, display_width: 48,
                  alt: 'A pixel', style: style
      )
      caption = Arrolio::Flowables::TextFlowable.new(
        [Arrolio::InlineRun.new('Figure caption', style: caption_style)],
        style: caption_style, role: :caption
      )
      figure = Arrolio::Flowables::FigureFlowable.new(image, caption)
      formula = Arrolio::Flowables::FormulaFlowable.new(
        Arrolio::Content::Formula.new(
          mathml: '<math xmlns="http://www.w3.org/1998/Math/MathML"><mi>E</mi><mo>=</mo><mi>m</mi><msup><mi>c</mi><mn>2</mn></msup></math>',
          text_fallback: 'E=mc^2'
        ), style: style
      )
      [heading, paragraph, list, table_flowable, figure, formula]
    end

    def render_pdf
      pages = Arrolio::Engine::Paged.new(layout_spec: layout,
                                         flowables: flowables).layout
      io = StringIO.new
      Arrolio::Renderer::Pdf.new.render(
        pages, io: io, layout_spec: layout,
               metadata: { title: 'Accessible document', lang: 'en' }
      )
      Eikogram::Pdf::Document.new(io: StringIO.new(io.string))
    end

    it 'builds nested Table/TR/TH/TD structure with Scope, Headers and Caption' do
      doc = render_pdf
      elements = all_structure_elements(doc)
      table = elements.find { |element| element.value[:S] == :Table }
      expect(table).not_to be_nil
      children = struct_children(doc, table)
      expect(children.map { |child| child.value[:S] }).to include(:Caption, :TR)
      rows = children.select { |child| child.value[:S] == :TR }
      expect(rows.length).to eq(2)

      header_cells = struct_children(doc, rows.first)
      expect(header_cells.map { |cell| cell.value[:S] }).to eq([:TH])
      header = header_cells.first
      expect(header.value[:Scope]).to eq(:Column)

      body_cells = struct_children(doc, rows.last)
      data = body_cells.find { |cell| cell.value[:S] == :TD }
      expect(data).not_to be_nil
      headers = Array(data.value[:Headers])
      expect(headers).to eq([header.ref])
      expect(header.value[:NS]).not_to be_nil
    end

    it 'builds List/List-Item/Label structure and figure alt/caption structure' do
      doc = render_pdf
      elements = all_structure_elements(doc)
      roles = elements.map { |element| element.value[:S] }
      expect(roles).to include(:L, :LI, :Lbl, :Figure, :Caption, :H1, :P)
      list = elements.find { |element| element.value[:S] == :L }
      items = struct_children(doc, list)
      expect(items.map { |item| item.value[:S] }).to eq([:LI])
      expect(struct_children(doc, items.first).map { |child| child.value[:S] })
        .to include(:Lbl, :P)
      figure = elements.find { |element| element.value[:S] == :Figure }
      expect(figure.value[:Alt]).to eq('A pixel')
      expect(roles.count(:Caption)).to be >= 2
    end

    it 'tags Formula with ActualText and marked-content /ActualText' do
      doc = render_pdf
      elements = all_structure_elements(doc)
      formula = elements.find { |element| element.value[:S] == :Formula }
      expect(formula).not_to be_nil
      expect(formula.value[:ActualText]).to eq('E=mc^2')
      content = doc.resolve(doc.pages.first.value[:Contents]).decoded_stream
      expect(content).to include('/Formula')
      expect(content).to include('/ActualText')
    end

    it 'tags footnote bodies as FENote and wraps decorations as artifacts' do
      footnote = Arrolio::Content::Footnote.new(
        marker: '1', id: 'fn1',
        body: [Arrolio::Content::Paragraph.new(
          [Arrolio::Content::InlineRun.new('Footnote body', style_id: :body)],
          style_id: :body
        )]
      )
      region = Arrolio::Output::Region.new(
        name: :body, x: 50, y: 50, width: 495, height: 700, placed_boxes: []
      )
      page = Arrolio::Output::Page.new(
        number: 1, template_name: :body, page_size: [595.28, 841.89],
        regions: { body: region }, footnotes: [footnote]
      )
      io = StringIO.new
      Arrolio::Renderer::Pdf.new.render([page], io: io, layout_spec: layout)
      doc = Eikogram::Pdf::Document.new(io: StringIO.new(io.string))
      elements = all_structure_elements(doc)
      expect(elements.map { |element| element.value[:S] }).to include(:FENote)
      content = doc.resolve(doc.pages.first.value[:Contents]).decoded_stream
      expect(content).to include('/Artifact')
    end
  end

  describe 'conformance profiles and verification gate' do
    it 'emits page labels, preserved language and structure catalog entries' do
      doc = render_pipeline(sample_xml, conformance: :pdfua2,
                                        metadata: { title: 'Accessibility test', lang: 'de-CH' })
      catalog = doc.catalog.value
      expect(catalog[:Lang]).to eq('de-CH')
      expect(catalog[:PageLabels]).not_to be_nil
      labels = doc.resolve(catalog[:PageLabels])
      expect(labels.value[:Nums].first).to eq(0)
      expect(labels.value[:Nums].last[:S]).to eq(:D)
      expect(labels.value[:Nums].last[:P]).to eq('Accessibility test')
      expect(doc.pages.to_a.map { |page| page.value[:Tabs] }).to all(eq(:S))
      expect(catalog[:MarkInfo]).to eq({ Marked: true })
      expect(catalog[:ViewerPreferences]).to eq({ DisplayDocTitle: true })
    end

    it 'tags and labels form fields and links with structure entries' do
      doc = render_pipeline(sample_xml, conformance: :pdfua2)
      features = Arrolio::Conformance::FeatureExtractor.new(doc).to_h
      expect(features[:form_fields].length).to eq(1)
      field = features[:form_fields].first
      expect(field[:name]).to eq('full_name')
      expect(field[:tooltip]).to eq('full_name')
      expect(field[:structure_parent]).not_to be_nil
      links = features[:annotations].select { |a| a[:subtype] == 'Link' }
      expect(links).not_to be_empty
      expect(links.map { |link| link[:structure_parent] }).to all(be_a(Integer))
      expect(features[:structure_elements].map { |e| e[:role] }).to include('Form')
      expect(features[:structure_issues]).to eq([])
    end

    it 'validates PDF/UA-2, WTPDF 1.0 Accessibility and Reuse profiles' do
      %i[pdfua2 wtpdf1a wtpdf1r].each do |profile|
        doc = render_pipeline(sample_xml, conformance: profile)
        result = Arrolio::Conformance::Validator.new(profile).validate(doc)
        expect(result.failed.map { |a| [a.rule_id, a.message] }).to eq([]),
                                                                    "#{profile} failed"
        expect(result.compliant?).to be(true)
      end
    end

    it 'validates PDF/A-4f and PDF/A-4e conformance rules except unembedded standard fonts' do
      doc_f = render_pipeline(sample_xml, conformance: :pdfa4f)
      result_f = Arrolio::Conformance::Validator.new(:pdfa4f).validate(doc_f)
      expect(result_f.failed.map(&:rule_id)).not_to include('pdfaid-conformance-f',
                                                            'pdfa4f-embedded-file')
      expect(result_f.passed.map(&:rule_id)).to include('pdfaid-conformance-f',
                                                        'pdfa4f-embedded-file')
      doc_e = render_pipeline(sample_xml, conformance: :pdfa4e)
      result_e = Arrolio::Conformance::Validator.new(:pdfa4e).validate(doc_e)
      expect(result_e.failed.map(&:rule_id)).not_to include('pdfaid-conformance-e')
      expect(result_e.passed.map(&:rule_id)).to include('pdfaid-conformance-e')
    end

    it 'runs the verification gate over representative profiles' do
      gate = Arrolio::Conformance::VerificationGate.new(
        profiles: [:pdfua2, :wtpdf1a, :wtpdf1r]
      )
      report = gate.render_and_verify(
        Arrolio::Conformance::VerificationGate.representative_xml,
        flavor_dir: flavor_dir, metadata: { title: 'Gate', lang: 'en' }
      )
      expect(report.compliant).to be(true)
      expect(report.passed_profiles).to eq([:pdfua2, :wtpdf1a, :wtpdf1r])
      expect(report.to_h[:profiles].length).to eq(3)
      available = Arrolio::Conformance::VerificationGate.external_available?
      expect(available == true || available == false).to be(true)
    end
  end

  describe Arrolio::Conformance::ContrastAudit do
    def contrast_page(color, size: 12, annotation_color: '#777777')
      pass_style = Arrolio::Style::Definition.new(fill_color: '#000000', font_size: 12)
      low_style = Arrolio::Style::Definition.new(fill_color: color, font_size: size)
      good = Arrolio::Flowables::TextFlowable.new(
        [Arrolio::InlineRun.new('Good contrast', style: pass_style)], style: pass_style
      )
      low = Arrolio::Flowables::TextFlowable.new(
        [Arrolio::InlineRun.new('Low contrast', style: low_style)], style: low_style
      )
      good_boxes, = good.emit(50, 760, 300, nil)
      low_boxes, = low.emit(50, 720, 300, nil)
      annotation_style = Arrolio::Style::Definition.new(fill_color: annotation_color,
                                                        font_size: 9)
      annotation = Arrolio::Output::PlacedAnnotation.new(
        annotation_id: 'ann-1', kind: 'note', lane: :over,
        rect: { x: 60, y: 600, width: 80, height: 12 },
        text: 'Tiny note', style: annotation_style
      )
      region = Arrolio::Output::Region.new(
        name: :body, x: 50, y: 50, width: 495, height: 700,
        placed_boxes: good_boxes + low_boxes
      )
      Arrolio::Output::Page.new(
        number: 1, template_name: :body, page_size: [595.28, 841.89],
        regions: { body: region }, annotations: [annotation]
      )
    end

    it 'computes WCAG contrast ratios and large-text thresholds' do
      expect(described_class.contrast_ratio('#000000')).to be_within(0.01).of(21.0)
      expect(described_class.contrast_ratio('#777777')).to be < 4.5
      expect(described_class.contrast_ratio('#767676')).to be >= 4.5
      expect(described_class.relative_luminance('white')).to be_within(0.001).of(1.0)
      expect(described_class.relative_luminance('black')).to be_within(0.001).of(0.0)
    end

    it 'reports failed and passed contrasts separately from manual checks' do # rubocop:disable RSpec/MultipleExpectations
      page = contrast_page('#777777')
      report = described_class.new(pages: [page]).audit
      expect(report.source).to eq(:output_pages)
      expect(report.pages).to eq(1)
      expect(report.passed?).to be(false)
      expect(report.failed.map(&:element_id)).to include('ann-1')
      expect(report.failed.map(&:kind)).to include(:text, :annotation)
      expect(report.failed.map(&:required)).to all(eq(4.5))
      hash = report.to_h
      expect(hash[:machine_checks].map { |c| c[:category] }).to all(eq(:machine))
      expect(hash[:manual_checks].map { |c| c[:category] }).to all(eq(:manual))
      expect(hash[:manual_checks].map { |c| c[:status] }).to all(eq(:manual))
      expect(hash[:summary][:failed]).to be >= 2
    end

    it 'treats 18pt contrast 3:1 as large text and passes WCAG 1.4.3' do
      report = described_class.new(pages: [contrast_page('#777777', size: 18)]).audit
      large = report.results.find { |result| result.font_size.to_f.round == 18 }
      expect(large.large_text).to be(true)
      expect(large.required).to eq(3.0)
      expect(large).to be_passed
    end

    it 'audits fill colours from a rendered PDF document' do
      page = contrast_page('#777777', annotation_color: '#000000')
      layout = minimal_layout
      io = StringIO.new
      Arrolio::Renderer::Pdf.new.render([page], io: io, layout_spec: layout)
      doc = Eikogram::Pdf::Document.new(io: StringIO.new(io.string))
      report = described_class.new(pdf: doc).audit
      expect(report.source).to eq(:pdf)
      expect(report.results.map(&:kind)).to all(eq(:pdf_fill))
      expect(report.failed).not_to be_empty
      expect(report.to_h[:machine_checks]).not_to be_empty
      expect(report.to_h[:manual_checks]).not_to be_empty
    end
  end
end
