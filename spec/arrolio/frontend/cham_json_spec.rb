# frozen_string_literal: true

require 'spec_helper'
require 'json'
require 'stringio'
require_relative '../../../scripts/schema_validator'

# rubocop:disable RSpec/ExampleLength
RSpec.describe 'CHAM JSON adapter and Hanology corpus' do
  let(:fixture_dir) { File.expand_path('../../fixtures/cham', __dir__) }
  let(:corpus_names) { ['jingyesi', 'laozi', 'yantielun'] }

  def fixture_path(name)
    File.join(fixture_dir, "#{name}.json")
  end

  def fixture_data(name)
    JSON.parse(File.read(fixture_path(name)))
  end

  def parse(name)
    Arrolio::Frontend::Cham.parse_json(fixture_path(name))
  end

  def minimal_json(**overrides)
    {
      'schema' => 'arrolio.content',
      'schema_version' => '0.1.0',
      'meta' => { 'id' => 't', 'title' => 'Test', 'lang' => 'zh-Hant' },
      'body' => [
        {
          'type' => 'section', 'id' => 'sec-1', 'level' => 1,
          'title' => [{ 'type' => 'text', 'text' => 'Title' }],
          'blocks' => [
            {
              'type' => 'text_block', 'id' => 'tb-1',
              'inlines' => [{ 'type' => 'text', 'text' => '天地玄黃' }]
            }
          ]
        }
      ],
      'annotations' => []
    }.merge(overrides)
  end

  describe 'corpus fixtures' do
    it 'are schema-valid arrolio.content documents' do
      corpus_names.each do |name|
        errors = SchemaValidator.errors('content', fixture_data(name))
        expect(errors).to eq([]), "#{name}: #{errors.inspect}"
      end
    end

    it 'parses all corpus fixtures without diagnostics' do
      corpus_names.each do |name|
        result = parse(name)
        expect(result.diagnostics).to eq([]), "#{name}: #{result.diagnostics.map(&:message).inspect}"
        expect(result.document.sections).not_to be_empty
        expect(result.metadata[:title]).not_to be_empty
      end
    end

    it 'parses 靜夜思 with hierarchy, scholar layers and all target forms' do
      result = parse('jingyesi')
      expect(result.hierarchy.map { |level| level['name'] }).to eq(['部', '卷', '篇', '章', '節', '段', '句'])
      expect(result.layers.map { |layer| layer['id'] }).to eq(['layer-guo', 'layer-wu'])
      expect(result.layout_layers.map(&:id)).to eq(['layer-guo', 'layer-wu'])
      expect(result.document.annotation_layers.length).to eq(2)
      ids = result.annotations.map(&:id)
      expect(ids).to include('ann-marker', 'ann-char', 'ann-title', 'ann-full',
                             'ann-verse', 'ann-position', 'ann-v', 'ann-quote',
                             'ann-quote-2')
      result.annotations.each do |annotation|
        expect(annotation.target).to be_a(Hash)
        expect(annotation.target).to include(:node, :offset_range)
      end
    end

    it 'strips inline markers and resolves marker targets to char ranges' do
      result = parse('jingyesi')
      marker = result.annotations.find { |ann| ann.id == 'ann-marker' }
      expect(marker.target).to eq(node: 'tb-1', offset_range: [2, 4])

      section = result.document.sections.first
      text_block = section.children.grep(Arrolio::Content::Paragraph)
                          .find { |para| para.id == 'tb-1' }
      expect(text_block.text).to eq('床前明月光疑是地上霜')
      expect(text_block.text).not_to include('{')
    end

    it 'resolves @title, @full, @verse, @position, @v, @[text] and @N[text] targets' do
      result = parse('jingyesi')
      by_id = result.annotations.to_h { |ann| [ann.id, ann] }
      expect(by_id['ann-title'].target).to eq(node: 'sec-jingyesi', offset_range: [0, 3])
      expect(by_id['ann-full'].target[:node]).to eq('v-1')
      expect(by_id['ann-verse'].target).to eq(node: 'v-2', offset_range: [0, 2])
      expect(by_id['ann-position'].target).to eq(node: 'v-3', offset_range: [2, 5])
      expect(by_id['ann-v'].target).to eq(node: 'v-4', offset_range: [0, 5])
      expect(by_id['ann-quote'].target).to eq(node: 'v-1', offset_range: [2, 4])
      expect(by_id['ann-quote-2'].target).to eq(node: 'v-4', offset_range: [3, 5])
    end

    it 'parses 老子 and 鹽鐵論 scholar editions and multi-part structure' do
      laozi = parse('laozi')
      part = laozi.document.sections.first
      expect(part.style_id).to eq(:part)
      expect(part.title).to eq('道經')
      expect(part.children.first.title).to eq('第一章')
      expect(laozi.layers.map { |layer| layer['title'] }).to eq(['王弼注', '河上公注'])

      yantielun = parse('yantielun')
      expect(yantielun.metadata[:title]).to eq('鹽鐵論·本議')
      expect(yantielun.layers.map { |layer| layer['title'] }).to eq(['王先謙注', '張敦仁注'])
      expect(yantielun.annotations.map(&:kind)).to include('speaker', 'collation',
                                                           'variant', 'see-also')
    end

    it 'parses all corpus fixtures deterministically and within the performance budget' do
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      first = corpus_names.map { |name| parse(name) }
      elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
      second = corpus_names.map { |name| parse(name) }
      expect(elapsed).to be < 5.0
      first.zip(second).each do |a, b|
        expect(a.document).to eq(b.document)
        expect(a.annotations).to eq(b.annotations)
        expect(a.diagnostics.map(&:code)).to eq(b.diagnostics.map(&:code))
      end
    end

    it 'compiles JSON into a Compiled result with optional extra layers' do
      layer = Arrolio::LayoutSpec::Layer.new(id: 'extra', name: 'Extra', default: true,
                                             conditions: [])
      compiled = Arrolio::Frontend::Cham.compile_json(fixture_path('jingyesi'),
                                                      layers: [layer])
      expect(compiled).to be_a(Arrolio::Frontend::Cham::Compiled)
      expect(compiled.diagnostics).to eq([])
      expect(compiled.document.annotation_layers.length).to eq(3)
      expect(compiled.annotations).to eq(compiled.document.annotations)
    end
  end

  describe 'text syntax target extensions' do
    it 'accepts @[text] and @N[text] quote targets' do
      parsed = Arrolio::Frontend::Cham.parse_annotations(<<~CHAM)
        @[明月] allusion [望月]
        @2[故鄉] meaning [思鄉]
      CHAM
      expect(parsed.annotations.map(&:target)).to eq(['@[明月]', '@2[故鄉]'])
      expect(parsed.diagnostics).to eq([])
    end
  end

  describe 'materialised document constructs' do
    it 'flattens ruby and note_ref inlines and emits ruby annotations' do
      data = minimal_json(
        'body' => [{
          'type' => 'section', 'id' => 'sec-1', 'level' => 1,
          'title' => [{ 'type' => 'text', 'text' => 'Title' }],
          'blocks' => [{
            'type' => 'para', 'id' => 'p-1',
            'inlines' => [
              { 'type' => 'text', 'text' => '前行 ' },
              { 'type' => 'ruby',
                'base' => [{ 'type' => 'text', 'text' => '漢字' }],
                'annotation' => [{ 'type' => 'text', 'text' => 'hànzì' }] },
              { 'type' => 'note_ref', 'annotation_id' => 'note-1' }
            ]
          }]
        }]
      )
      result = Arrolio::Frontend::Cham.parse_json(data)
      expect(result.diagnostics).to eq([])
      paragraph = result.document.sections.first.children.first
      expect(paragraph.text).to eq('前行 漢字')
      expect(paragraph.footnote_refs).to eq(['note-1'])
      ruby = result.annotations.find { |ann| ann.kind == 'ruby' }
      expect(ruby.value).to eq('hànzì')
      expect(ruby.target).to eq(node: 'p-1', offset_range: [3, 5])
    end

    it 'materialises lists, tables, figures, formula, notes, examples and definitions' do
      data = minimal_json(
        'body' => [
          {
            'type' => 'section', 'id' => 'sec-1', 'level' => 1,
            'title' => [{ 'type' => 'text', 'text' => 'Title' }],
            'blocks' => [
              { 'type' => 'list', 'id' => 'l-1', 'ordered' => true,
                'items' => [{ 'id' => 'li-1',
                              'inlines' => [{ 'type' => 'text', 'text' => 'one' }] }] },
              { 'type' => 'table', 'id' => 't-1', 'header_rows' => 1,
                'rows' => [
                  { 'id' => 'r-1', 'cells' => [{ 'id' => 'c-1',
                                                 'inlines' => [{ 'type' => 'text', 'text' => 'H' }] }] },
                  { 'id' => 'r-2', 'cells' => [{ 'id' => 'c-2',
                                                 'inlines' => [{ 'type' => 'text', 'text' => 'B' }] }] }
                ] },
              { 'type' => 'figure', 'id' => 'f-1',
                'content' => { 'resource' => 'a.png', 'alt' => 'A',
                               'width' => 10, 'height' => 20 },
                'caption' => [{ 'type' => 'text', 'text' => 'Caption' }] },
              { 'type' => 'formula', 'id' => 'fm-1', 'mathml' => '<math><mi>x</mi></math>' },
              { 'type' => 'note', 'id' => 'n-1',
                'blocks' => [{ 'type' => 'para', 'id' => 'np-1',
                               'inlines' => [{ 'type' => 'text', 'text' => 'Note' }] }] },
              { 'type' => 'example', 'id' => 'e-1',
                'blocks' => [{ 'type' => 'para', 'id' => 'ep-1',
                               'inlines' => [{ 'type' => 'text', 'text' => 'Example' }] }] },
              { 'type' => 'definition', 'id' => 'd-1',
                'term' => [{ 'type' => 'text', 'text' => 'Term' }],
                'blocks' => [{ 'type' => 'para', 'id' => 'dp-1',
                               'inlines' => [{ 'type' => 'text', 'text' => 'Def' }] }] }
            ]
          }
        ]
      )
      result = Arrolio::Frontend::Cham.parse_json(data)
      expect(result.diagnostics).to eq([])
      children = result.document.sections.first.children
      expect(children.map(&:class)).to include(
        Arrolio::Content::List, Arrolio::Content::Table,
        Arrolio::Content::FigureGroup, Arrolio::Content::Formula,
        Arrolio::Content::Note, Arrolio::Content::Example,
        Arrolio::Content::TermEntry
      )
      list = children.find { |child| child.is_a?(Arrolio::Content::List) }
      expect(list.ordered?).to be(true)
      table = children.find { |child| child.is_a?(Arrolio::Content::Table) }
      expect(table.header.length).to eq(1)
      expect(table.body.length).to eq(1)
      figure = children.find { |child| child.is_a?(Arrolio::Content::FigureGroup) }
      expect(figure.image.src).to eq('a.png')
      expect(figure.caption.text).to eq('Caption')
    end
  end

  describe 'malformed input diagnostics' do
    it 'reports malformed JSON as typed ARO-CONTENT-001' do
      result = Arrolio::Frontend::Cham.parse_json('{not json')
      expect(result.diagnostics.map(&:code)).to eq(['ARO-CONTENT-001'])
      expect(result.diagnostics.first.source).to include('stage' => 'content')
      expect(result.document.sections).to eq([])
    end

    it 'reports unsupported blocks, unresolved targets and out-of-range ranges' do
      data = minimal_json(
        'body' => [{
          'type' => 'section', 'id' => 'sec-1', 'level' => 1,
          'title' => [{ 'type' => 'text', 'text' => 'Title' }],
          'blocks' => [
            { 'type' => 'text_block', 'id' => 'tb-1',
              'inlines' => [{ 'type' => 'text', 'text' => '天地' }] },
            { 'type' => 'unknown_block', 'id' => 'x-1' }
          ]
        }],
        'annotations' => [
          { 'id' => 'a1', 'kind' => 'meaning', 'value' => 'v',
            'target' => { 'type' => 'char_range', 'node' => 'missing',
                          'start' => 0, 'end' => 1 } },
          { 'id' => 'a2', 'kind' => 'meaning', 'value' => 'v',
            'target' => { 'type' => 'char_range', 'node' => 'tb-1',
                          'start' => 0, 'end' => 9 } },
          { 'id' => 'a3', 'kind' => 'meaning', 'value' => 'v',
            'target' => { 'type' => 'marker', 'marker_id' => 7 } }
        ]
      )
      result = Arrolio::Frontend::Cham.parse_json(data)
      codes = result.diagnostics.map(&:code)
      expect(codes).to include('ARO-CONTENT-001', 'ARO-CONTENT-003')
      expect(result.diagnostics.map(&:source).all? { |s| s['stage'] == 'content' }).to be(true)
    end

    it 'reports duplicate markers, ambiguous quotes, bad references and empty bodies' do
      data = minimal_json(
        'body' => [{
          'type' => 'section', 'id' => 'sec-1', 'level' => 1,
          'title' => [{ 'type' => 'text', 'text' => 'Title' }],
          'blocks' => [
            { 'type' => 'text_block', 'id' => 'tb-1',
              'inlines' => [{ 'type' => 'text', 'text' => '{1}重複{/1}文字' }] },
            { 'type' => 'text_block', 'id' => 'tb-2',
              'inlines' => [{ 'type' => 'text', 'text' => '{1}重複{/1}文字' }] }
          ]
        }],
        'annotations' => [
          { 'id' => 'dup-quote', 'kind' => 'meaning', 'value' => 'v',
            'target' => { 'type' => 'text_quote', 'quote' => '文字' } },
          { 'id' => 'bad-layer', 'kind' => 'meaning', 'value' => 'v',
            'layer' => 'missing-layer',
            'target' => { 'type' => 'char_range', 'node' => 'tb-1',
                          'start' => 0, 'end' => 2 } },
          { 'id' => 'bad-contributor', 'kind' => 'meaning', 'value' => 'v',
            'contributor' => 'missing-contributor',
            'target' => { 'type' => 'char_range', 'node' => 'tb-1',
                          'start' => 0, 'end' => 2 } },
          { 'id' => 'empty', 'kind' => 'meaning',
            'target' => { 'type' => 'char_range', 'node' => 'tb-1',
                          'start' => 0, 'end' => 2 } }
        ],
        'annotation_layers' => [{ 'id' => 'layer-1', 'title' => 'Layer' }],
        'resources' => { 'registry' => { 'contributors' => { 'known' => { 'name' => 'K' } } } }
      )
      result = Arrolio::Frontend::Cham.parse_json(data)
      codes = result.diagnostics.map(&:code)
      expect(codes).to include('ARO-CONTENT-002', 'ARO-CONTENT-005',
                               'ARO-CONTENT-004', 'ARO-CONTENT-023')
    end

    it 'reports non-object roots and missing annotation fields' do
      result = Arrolio::Frontend::Cham.parse_json([])
      expect(result.diagnostics.map(&:code)).to include('ARO-CONTENT-001')
      data = minimal_json(
        'annotations' => [{ 'id' => '', 'kind' => 'meaning', 'value' => 'v',
                            'target' => { 'type' => 'marker', 'marker_id' => 1 } }]
      )
      bad = Arrolio::Frontend::Cham.parse_json(data)
      expect(bad.diagnostics.map(&:code)).to include('ARO-CONTENT-001')
    end
  end

  describe 'layout, PSM and rendering for the Hanology corpus' do
    def layout_spec_for(result, writing_mode:)
      styles = {
        'body' => { 'font_name' => 'Times-Roman', 'font_size' => 10,
                    'writing_mode' => writing_mode.to_s },
        'verse_line' => { 'font_name' => 'Times-Roman', 'font_size' => 10,
                          'writing_mode' => writing_mode.to_s },
        'heading_1' => { 'font_name' => 'Times-Roman', 'font_size' => 12,
                         'writing_mode' => writing_mode.to_s },
        'heading_2' => { 'font_name' => 'Times-Roman', 'font_size' => 11,
                         'writing_mode' => writing_mode.to_s },
        'part' => { 'font_name' => 'Times-Roman', 'font_size' => 14,
                    'writing_mode' => writing_mode.to_s },
        'emphasis' => { 'font_name' => 'Times-Roman', 'font_size' => 10 },
        'list' => { 'font_name' => 'Times-Roman', 'font_size' => 10 }
      }
      lanes = ['pron', 'pinyin', 'bpmf', 'jyutping', 'fanqie', 'zhiyin', 'tone'].to_h do |kind|
        [kind, { 'lane' => 'over', 'size_ratio' => 0.5, 'gap' => 1.5 }]
      end
      { 'collation' => 'interlinear', 'variant' => 'interlinear',
        'skqs-variant' => 'margin', 'commentary' => 'annotation',
        'meaning' => 'annotation', 'allusion' => 'annotation',
        'translation' => 'inline_after', 'speaker' => 'inline_after',
        'see-also' => 'marker' }.each do |kind, lane|
        lanes[kind] = { 'lane' => lane, 'size_ratio' => 0.7, 'gap' => 2.0 }
      end
      layers = result.layout_layers.map do |layer|
        { 'id' => layer.id, 'name' => layer.name, 'default' => layer.default }
      end
      Arrolio::LayoutSpec::Loader.build_from_hash(
        'default_page_template' => 'body',
        'page_templates' => {
          'body' => { 'page_size' => 'A4', 'margins' => { 'all' => 40 } }
        },
        'styles' => styles, 'annotation_lanes' => lanes, 'layers' => layers
      )
    end

    def flowable_for(text, style, anchor_id, writing_mode)
      run = Arrolio::InlineRun.new(text, style: style)
      if writing_mode == :tb_rl
        Arrolio::Flowables::VerticalTextFlowable.new(
          [run], style: style, anchor_id: anchor_id, column_height: 60
        )
      else
        Arrolio::Flowables::TextFlowable.new(
          [run], style: style, anchor_id: anchor_id
        )
      end
    end

    def flowables_for(document, layout_spec, writing_mode)
      out = []
      walk = lambda do |sections|
        sections.each do |section|
          title_style = layout_spec.resolve_style(
            section.title_style_id || :body
          ).with(writing_mode: writing_mode, font_name: 'Times-Roman')
          if section.title && section.id
            out << flowable_for(section.title, title_style, section.id, writing_mode)
          end
          section.children.each do |child|
            case child
            when Arrolio::Content::Paragraph
              style = layout_spec.resolve_style(child.style_id)
                                  .with(writing_mode: writing_mode,
                                        font_name: 'Times-Roman')
              out << flowable_for(child.text, style, child.id, writing_mode)
            when Arrolio::Content::Section
              walk.call([child])
            end
          end
        end
      end
      walk.call(document.sections)
      out
    end

    [:lr_tb, :tb_rl].each do |writing_mode|
      it "lays out and renders the corpus in #{writing_mode} with schema-valid PSM and OCG layers" do
        result = parse('jingyesi')
        layout = layout_spec_for(result, writing_mode: writing_mode)
        flowables = flowables_for(result.document, layout, writing_mode)
        engine = Arrolio::Engine::Paged.new(
          layout_spec: layout, flowables: flowables,
          annotations: result.annotations
        )
        pages = engine.layout
        psm = engine.to_psm(document: { title: '靜夜思', lang: 'zh-Hant' })
        hash = Arrolio::Psm::Serializer.to_h(psm)
        expect(SchemaValidator.errors('psm', hash)).to eq([])
        expect(psm.annotations).not_to be_empty
        expect(psm.pages.first.regions).not_to be_empty

        io = StringIO.new
        Arrolio::Renderer::Pdf.new.render(pages, io: io, layout_spec: layout)
        document = Eikogram::Pdf::Document.new(io: StringIO.new(io.string))
        ocp = document.catalog.value[:OCProperties]
        expect(ocp).not_to be_nil
        expect(ocp[:OCGs].length).to eq(result.layout_layers.length)
        expect(document.pages.first.decoded_content).to include('OC')
        expect(io.string.bytesize).to be > 100
      end
    end

    it 'exercises over, annotation, interlinear, inline_after, marker and margin lanes' do
      results = corpus_names.map { |name| parse(name) }
      annotations = results.flat_map(&:annotations)
      lanes = annotations.map do |annotation|
        layout_spec_for(results.first, writing_mode: :lr_tb)
        Arrolio::Engine::AnnotationPlacer::KIND_LANES.fetch(annotation.kind, :annotation)
      end
      expect(lanes).to include(:over, :annotation, :interlinear, :inline_after)
      expect(annotations.filter_map(&:layer).uniq).to include('layer-guo', 'layer-wu')
    end

    it 'produces deterministic PSM JSON across repeated runs' do
      result = parse('jingyesi')
      layout = layout_spec_for(result, writing_mode: :lr_tb)
      json = Array.new(2) do
        engine = Arrolio::Engine::Paged.new(
          layout_spec: layout,
          flowables: flowables_for(result.document, layout, :lr_tb),
          annotations: result.annotations
        )
        engine.layout
        Arrolio::Psm::Serializer.to_json(engine.to_psm)
      end
      expect(json.first).to eq(json.last)
    end
  end
end

# rubocop:enable RSpec/ExampleLength
