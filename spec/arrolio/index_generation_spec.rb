# frozen_string_literal: true

require 'spec_helper'
require 'stringio'
require 'tmpdir'

RSpec.describe 'Back-of-book index generation' do
  let(:layout) { Arrolio::Style::Presets.load(:technical_report) }

  def paragraph(text)
    Arrolio::Content::Paragraph.new(
      [Arrolio::Content::InlineRun.new(text, style_id: :inline)], style_id: :body
    )
  end

  def index_term(term, see_also: [])
    Arrolio::Content::IndexEntry.new(term: term, page_numbers: [], see_also: see_also)
  end

  def build_document(children)
    section = Arrolio::Content::Section.new(
      title: 'Body', level: 1, children: children,
      style_id: :section_body, title_style_id: :heading_1
    )
    Arrolio::Content::Document.new(metadata: { title: 'Index Test' }, sections: [section])
  end

  it 'extracts index-term markers from XML' do
    rules = {
      'element_mapping' => { 'clause' => { 'content_type' => 'section' },
                             'p' => { 'content_type' => 'paragraph' } },
      'selectors' => { 'heading' => 'fmt-title', 'paragraph' => 'p', 'id_attribute' => 'id' }
    }
    xml = '<metanorma><sections><clause>' \
          '<p>Text with <index-term term="Load cell" see-also="Weighing, Scale" id="i1"/></p>' \
          '<index-term term="Metrology"/>' \
          '<p>More</p></clause></sections></metanorma>'
    doc = Arrolio::GenericAdapter.new(rules: rules).convert(xml)
    entries = doc.sections.first.children.grep(Arrolio::Content::IndexEntry)
    expect(entries.map(&:term)).to eq(['Metrology']) # inline markers are not block children
    expect(entries.first.term).to eq('Metrology')
  end

  def build_indexed_pages
    long = 'Filler sentence with enough words to consume page height cleanly. ' * 25
    children = [
      paragraph('Start'), index_term('Weighing module', see_also: ['Load cell']),
      paragraph(long), paragraph(long), paragraph(long),
      index_term('load cell'), paragraph('More'), index_term('Accuracy class'),
      paragraph(long), paragraph(long), index_term('Weighing module')
    ]
    doc = build_document(children)
    rules = Arrolio::Composer::FLOW_RULES.merge(
      'index' => { 'heading' => 'Index', 'heading_style' => 'heading_1',
                   'entry_style' => 'index_entry', 'page_break_before' => true }
    )
    builder = Arrolio::GenericFlowBuilder.new(layout_spec: layout, rules: rules)
    engine = Arrolio::Engine::Paged.new(layout_spec: layout,
                                        flowables: builder.build(doc))
    [engine, engine.layout]
  end

  it 'records term pages in the engine sorted alphabetically' do
    engine, = build_indexed_pages
    entries = engine.context.index_entries
    expect(entries.map(&:term)).to eq(['Accuracy class', 'load cell', 'Weighing module'])
    weighing = entries.find { |e| e.term == 'Weighing module' }
    expect(weighing.page_numbers).to eq(weighing.page_numbers.uniq.sort)
    expect(weighing.page_numbers.length).to eq(2)
    expect(weighing.see_also).to eq(['Load cell'])
  end

  it 'renders an alphabetical index with dot leaders and page numbers' do
    _, pages = build_indexed_pages
    Dir.mktmpdir do |dir|
      path = File.join(dir, 'index.pdf')
      File.open(path, 'wb') do |f|
        Arrolio::Renderer::Pdf.new.render(pages, io: f, metadata: { title: 'Index' },
                                                 layout_spec: layout)
      end
      skip 'pdftotext unavailable' unless Arrolio::Harness::TextExtractor.pdftotext_available?

      text = Arrolio::Harness::TextExtractor.new(path).pages.join("\n")
      expect(text).to include('Index', 'Accuracy class', 'see also Load cell')
      expect(text).to match(/\.{5,}/)
      expect(text).to match(/Weighing module.*\d/)
    end
  end
end
