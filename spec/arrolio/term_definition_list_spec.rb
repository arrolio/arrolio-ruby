# frozen_string_literal: true

require 'spec_helper'

# A term definition can carry an alphabetical list (3.4.2's a)-f) list
# of load cell family criteria). The definition's blocks are converted
# in document order — paragraphs and embedded lists — instead of
# flattening the list items into plain paragraphs.
RSpec.describe 'Term definition embedded lists' do
  let(:flavor_dir) { File.expand_path('../fixtures/flavors/sample', __dir__) }
  let(:layout_spec) { Arrolio::LayoutSpec::Loader.load(File.join(flavor_dir, 'layout_spec.yml')) }
  let(:rules_path) { File.join(flavor_dir, 'flow_rules.yml') }
  let(:list_style) { layout_spec.resolve_style(:list_ordered) }

  let(:adapter_rules) do
    {
      'sections' => { 'container' => 'sections' },
      'element_mapping' => {
        'clause' => { 'content_type' => 'section' },
        'terms' => { 'content_type' => 'section' },
        'term' => { 'content_type' => 'term' },
        'p' => { 'content_type' => 'paragraph' },
        'ol' => { 'content_type' => 'list', 'kind' => 'ordered' },
        'ul' => { 'content_type' => 'list', 'kind' => 'bullet' }
      },
      'selectors' => {
        'heading' => 'fmt-title', 'paragraph' => 'p',
        'term_number' => 'fmt-name', 'term_preferred' => 'fmt-preferred',
        'term_definition' => 'fmt-definition', 'term_source' => 'fmt-termsource',
        'list_item' => 'li', 'list_item_label' => 'fmt-name',
        'id_attribute' => 'id'
      }
    }
  end

  let(:term_xml) do
    '<doc><sections><clause>' \
      '<fmt-title depth="1">3 Terminology</fmt-title>' \
      '<terms><fmt-title depth="2">Terms and definitions</fmt-title>' \
      '<term id="t1"><fmt-name>3.4.2</fmt-name>' \
      '<fmt-preferred><p>load cell family</p></fmt-preferred>' \
      '<fmt-definition><semx element="definition">' \
      '<p>group of load cells which are of:</p>' \
      '<ol type="alphabet">' \
      '<li><fmt-name>a)</fmt-name><p>the same material;</p></li>' \
      '<li><fmt-name>b)</fmt-name><p>the same design;</p></li>' \
      '</ol>' \
      '</semx></fmt-definition>' \
      '</term></terms></clause></sections></doc>'
  end

  def body_paragraph(text)
    Arrolio::Content::Paragraph.new([Arrolio::Content::InlineRun.new(text)], style_id: :body)
  end

  def term_list
    items = [['a)', 'the same material;'], ['b)', 'the same design;']].map do |marker, text|
      Arrolio::Content::List::Item.new([body_paragraph(text)], marker: marker)
    end
    Arrolio::Content::List.new(items, kind: :ordered, style_id: :list_ordered)
  end

  def build_flowables(rules)
    builder = Arrolio::GenericFlowBuilder.new(layout_spec: layout_spec, rules: rules)
    entry = Arrolio::Content::TermEntry.new(
      number: '3.4.2',
      definition: [body_paragraph('group of load cells which are of:'), term_list]
    )
    section = Arrolio::Content::Section.new(
      title: 'S', level: 1, children: [entry],
      style_id: :section_body_1, title_style_id: :heading_1
    )
    document = Arrolio::Content::Document.new(metadata: { docidentifier: 'X' }, sections: [section])
    builder.build(document)
  end

  it 'converts the definition list as a Content::List with its markers' do
    adapter = Arrolio::GenericAdapter.new(rules: adapter_rules)
    terms = adapter.convert(term_xml).sections.first.children.first
    entry = terms.children.first

    expect(entry).to be_a(Arrolio::Content::TermEntry)
    expect(entry.definition.map(&:class)).to eq([Arrolio::Content::Paragraph,
                                                 Arrolio::Content::List])

    list = entry.definition.last
    expect(list.kind).to eq(:ordered)
    expect(list.items.map(&:marker)).to eq(['a)', 'b)'])
    expect(list.items.map { |item| item.content.first.text })
      .to eq(['the same material;', 'the same design;'])
  end

  it 'keeps nested term entries out of the parent definition' do
    xml = term_xml.sub('</semx></fmt-definition>',
                       '</semx></fmt-definition>' \
                       '<term id="t2"><fmt-name>3.4.2.1</fmt-name>' \
                       '<fmt-preferred><p>nested term</p></fmt-preferred>' \
                       '<fmt-definition><p>nested definition</p></fmt-definition>' \
                       '</term>')
    terms = Arrolio::GenericAdapter.new(rules: adapter_rules).convert(xml).sections.first.children.first

    expect(terms.children.length).to eq(1)
    parent = terms.children.first
    expect(parent.definition.length).to eq(2) # paragraph + list
    expect(parent.children.length).to eq(1)
    expect(parent.children.first.number).to eq('3.4.2.1')
    expect(parent.children.first.definition.length).to eq(1)
  end

  it 'emits the list flowable with term list geometry and margins' do
    rules = YAML.safe_load_file(rules_path)
    ordered = { 'marker_indent' => 0.0, 'marker_width' => 20.0, 'body_indent' => 0.0,
                'item_spacing' => 5.6 }
    rules['list'] = { 'geometry' => { 'ordered' => ordered } }
    rules['term'] = { 'list' => { 'item_margin' => 4.0, 'last_item_margin' => 8.0 } }

    flowables = build_flowables(rules)
    list_flowable = flowables.find { |f| f.is_a?(Arrolio::Flowables::ListFlowable) }
    expect(list_flowable.items.map(&:first)).to eq(['a)', 'b)'])
    expect(list_flowable.item_spacing).to eq(5.6)
    expect(list_flowable.marker_width).to eq(20.0)
    first_item_para = list_flowable.items.first.last.first
    last_item_para = list_flowable.items.last.last.first
    expect(first_item_para.style.margin_bottom).to eq(4.0)
    expect(last_item_para.style.margin_bottom).to eq(8.0)
  end

  it 'renders ordered list markers at the body font size and bullets scaled down' do
    body = [Arrolio::Flowables::TextFlowable.new(
      [Arrolio::InlineRun.new('item', style: list_style)], style: list_style
    )]
    ordered = Arrolio::Flowables::ListFlowable.new([['a)', body]], kind: :ordered, style: list_style)
    bullet = Arrolio::Flowables::ListFlowable.new([['■', body]], kind: :bullet, style: list_style)

    ordered_box = ordered.emit(72.0, 500.0, 400.0, nil).first.first
    bullet_box = bullet.emit(72.0, 500.0, 400.0, nil).first.first
    expect(ordered_box.data[:style].font_size).to eq(list_style.font_size)
    expect(bullet_box.data[:style].font_size).to be_within(0.01).of(list_style.font_size * 0.6)
  end
end
