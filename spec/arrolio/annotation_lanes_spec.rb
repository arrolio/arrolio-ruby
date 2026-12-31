# frozen_string_literal: true

require 'spec_helper'
require 'stringio'
require_relative '../../scripts/schema_validator'

RSpec.describe 'Annotation lanes, CHAM compilation and OCG layers' do
  let(:layout_yaml) do
    <<~YAML
      default_page_template: body
      page_templates:
        body: { page_size: A4, margins: { all: 50 } }
      styles:
        body: { font_name: Times-Roman, font_size: 10 }
      annotation_lanes:
        pron: { lane: over, size_ratio: 0.5, gap: 2 }
        commentary: { lane: margin, size_ratio: 0.75, gap: 4, collision: stack }
        collation: { lane: interlinear, size_ratio: 0.6, gap: 2 }
        emphasis: { lane: marks }
        book-title: { lane: side-line }
        note: { lane: inline_after, size_ratio: 0.7, gap: 3 }
        numbered: { lane: marker, size_ratio: 0.7, gap: 1 }
      layers:
        - id: notes
          name: Marginal Notes
          default: false
        - id: ruby-layer
          name: Ruby
          default: true
    YAML
  end

  let(:layout_spec) { Arrolio::LayoutSpec::Loader.load(layout_yaml) }
  let(:body_style) { layout_spec.resolve_style(:body) }

  def annotation(id, kind, opts = {})
    Arrolio::Content::Annotation.new(
      id: id, kind: kind,
      target: opts[:target] || { node: 'p1', offset_range: [0, 2] },
      params: opts[:params] || {}, value: opts[:value],
      layer: opts[:layer], order: opts[:order]
    )
  end

  def paragraph_flowable(text = '甲乙丙丁戊己庚辛', anchor_id: 'p1')
    Arrolio::Flowables::TextFlowable.new(
      [Arrolio::InlineRun.new(text, style: body_style)],
      style: body_style, anchor_id: anchor_id
    )
  end

  def layout(annotations, text: '甲乙丙丁戊己庚辛', anchor_id: 'p1')
    engine = Arrolio::Engine::Paged.new(
      layout_spec: layout_spec, flowables: [paragraph_flowable(text, anchor_id: anchor_id)],
      annotations: annotations
    )
    pages = engine.layout
    [engine, pages]
  end

  def base_box(page)
    page.regions[:body].placed_boxes.find { |box| box.kind == :text }
  end

  it 'places over, inline_after, interlinear, marker, marks and side-line lanes' do # rubocop:disable RSpec/ExampleLength, RSpec/MultipleExpectations
    annotations = [
      annotation('ann-over', 'pron', target: { node: 'p1', offset_range: [2, 4] }, value: 'kanji'),
      annotation('ann-inter', 'collation', value: 'variant'),
      annotation('ann-inline', 'note', value: 'small note'),
      annotation('ann-marker', 'numbered', order: 7),
      annotation('ann-marks', 'emphasis', target: { node: 'p1', offset_range: [0, 4] }),
      annotation('ann-line', 'book-title', params: { 'style' => 'wavy' })
    ]
    _engine, pages = layout(annotations)
    page = pages.first
    box = base_box(page)
    placed = page.annotations.to_h { |ann| [ann.annotation_id, ann] }

    over = placed['ann-over']
    expect(over.lane).to eq(:over)
    expect(over.y).to be > box.y + box.height
    expect(over.text).to eq('kanji')
    expect(over.x + (over.width / 2.0)).to be_within(0.2).of(
      box.x + (box.width * 3.0 / 8.0)
    )

    inter = placed['ann-inter']
    expect(inter.lane).to eq(:interlinear)
    expect(inter.y + inter.height).to be < box.y
    expect(inter.text).to eq('variant')

    inline = placed['ann-inline']
    expect(inline.lane).to eq(:inline_after)
    expect(inline.x).to be > box.x + (box.width * 2.0 / 8.0)
    expect(inline.text).to eq('small note')

    marker = placed['ann-marker']
    expect(marker.lane).to eq(:marker)
    expect(marker.marker_text).to eq('7')
    expect(marker.y).to be > box.y + box.height

    marks = placed['ann-marks']
    expect(marks.lane).to eq(:marks)
    expect(marks.marks.length).to eq(4)
    expect(marks.marks.map(&:first).uniq.length).to eq(4)

    side = placed['ann-line']
    expect(side.lane).to eq(:side_line)
    expect(side.side_style).to eq(:wavy)
    expect(side.width).to be > 0
  end

  it 'stacks margin lanes with collision avoidance on the anchor page' do
    annotations = [
      annotation('margin-1', 'commentary', value: 'first margin note', layer: 'notes'),
      annotation('margin-2', 'commentary', value: 'second margin note', layer: 'notes',
                                           target: { node: 'p1', offset_range: [4, 6] })
    ]
    _engine, pages = layout(annotations)
    page = pages.first
    first, second = page.annotations.sort_by { |ann| -ann.y }

    expect(first.lane).to eq(:margin)
    expect(second.lane).to eq(:margin)
    expect(first.layer).to eq('notes')
    expect(second.layer).to eq('notes')
    expect(first.x).to be > base_box(page).x
    expect(second.y + second.height).to be <= first.y
  end

  it 'serializes placed annotations and anchors into a schema-valid PSM' do
    annotations = [
      annotation('ann-over', 'pron', value: 'kanji', layer: 'ruby-layer'),
      annotation('ann-margin', 'commentary', value: 'note', layer: 'notes')
    ]
    engine, pages = layout(annotations)
    psm = engine.to_psm(document: { title: 'Annotations', lang: 'zh' })
    hash = Arrolio::Psm::Serializer.to_h(psm)

    expect(SchemaValidator.errors('psm', hash)).to eq([])
    expect(psm.annotations.length).to eq(2)
    expect(psm.annotations.map(&:kind)).to contain_exactly('pron', 'commentary')
    expect(psm.annotations.map(&:lane)).to contain_exactly('over', 'margin')
    expect(psm.annotations.map(&:layer)).to contain_exactly('ruby-layer', 'notes')
    anchor_ids = psm.anchors.map(&:id)
    expect(psm.annotations.map(&:anchor)).to all(satisfy { |id| anchor_ids.include?(id) })
    expect(pages.first.annotations.length).to eq(2)
  end

  it 'renders annotation lanes and emits default-off annotation layers as PDF OCGs' do
    annotations = [
      annotation('ann-over', 'pron', value: 'kanji', layer: 'ruby-layer'),
      annotation('ann-margin', 'commentary', value: 'note', layer: 'notes')
    ]
    _engine, pages = layout(annotations)
    io = StringIO.new
    Arrolio::Renderer::Pdf.new.render(pages, io: io, layout_spec: layout_spec)
    document = Eikogram::Pdf::Document.new(io: StringIO.new(io.string))
    ocp = document.catalog.value[:OCProperties]
    content = document.pages.first.decoded_content
    Eikogram::Pdf::Task::ExtractText.call(document).join("\n")

    expect(ocp).not_to be_nil
    expect(ocp[:OCGs].length).to eq(2)
    off_names = Array(ocp[:D][:OFF]).map do |ref|
      document.object(ref).value[:Name]
    end
    expect(off_names).to eq(['Marginal Notes'])
    expect(content).to include('OC')
    expect(content).to include('(kanji) Tj')
    expect(content).to include('(note) Tj')
  end

  it 'renders marks and straight/wavy side-lines' do
    annotations = [
      annotation('ann-marks', 'emphasis', target: { node: 'p1', offset_range: [0, 3] }),
      annotation('ann-straight', 'book-title', value: 'straight'),
      annotation('ann-wavy', 'book-title', params: { 'style' => 'wavy' }, value: 'wavy')
    ]
    _engine, pages = layout(annotations)
    io = StringIO.new
    Arrolio::Renderer::Pdf.new.render(pages, io: io, layout_spec: layout_spec)
    document = Eikogram::Pdf::Document.new(io: StringIO.new(io.string))
    content = document.pages.first.decoded_content

    expect(content).to include('0.75 w')
    expect(content).to include("h\n")
  end

  describe Arrolio::Frontend::Cham do
    it 'compiles CHAM annotations and inline markers into paragraph anchors' do # rubocop:disable RSpec/ExampleLength, RSpec/MultipleExpectations
      style = body_style
      paragraph = Arrolio::Content::Paragraph.new(
        [Arrolio::Content::InlineRun.new('時不利兮{1}騅{/1}不逝。', style_id: :body)],
        style_id: :body
      )
      section = Arrolio::Content::Section.new(title: 'Poem', level: 1, children: [paragraph])
      document = Arrolio::Content::Document.new(sections: [section])
      cham = "{1} pron type=hom lang=cmn [xíng][行]\n"

      compiled = described_class.compile(document, cham)
      compiled_paragraph = compiled.document.sections.first.children.first
      annotation = compiled.annotations.first

      expect(compiled.diagnostics).to be_empty
      expect(compiled_paragraph.text).to eq('時不利兮騅不逝。')
      expect(compiled_paragraph.id).not_to be_nil
      expect(annotation.kind).to eq('pron')
      expect(annotation.params).to eq('type' => 'hom', 'lang' => 'cmn')
      expect(annotation.value).to eq('行')
      expect(annotation.target).to eq(
        node: compiled_paragraph.id, offset_range: [4, 5]
      )
      expect(compiled.document.annotations).to include(annotation)

      engine = Arrolio::Engine::Paged.new(
        layout_spec: layout_spec,
        flowables: [Arrolio::Flowables::TextFlowable.new(
          [Arrolio::InlineRun.new(compiled_paragraph.text, style: style)],
          style: style, anchor_id: compiled_paragraph.id
        )],
        annotations: compiled.document.annotations
      )
      pages = engine.layout
      placed = pages.first.annotations.find { |item| item.annotation_id == annotation.id }

      expect(placed).not_to be_nil
      expect(placed.lane).to eq(:over)
      expect(placed.text).to eq('行')
    end

    it 'diagnoses CHAM annotation targets without matching inline markers' do
      document = Arrolio::Content::Document.new(sections: [])
      compiled = described_class.compile(document, "{9} pron [missing]\n")

      expect(compiled.diagnostics.map(&:code)).to include('ARO-CONTENT-001')
    end
  end
end
