# frozen_string_literal: true

require 'spec_helper'
require 'stringio'
require_relative '../../scripts/schema_validator'

RSpec.describe 'Typography depth' do
  def vertical_style(**overrides)
    Arrolio::Style::Definition.new(
      font_name: 'Times-Roman', font_size: 10, writing_mode: :tb_rl,
      line_spacing: 1.2, **overrides
    )
  end

  def vertical_items(text, style, height: 200)
    flowable = Arrolio::Flowables::VerticalTextFlowable.new(
      [Arrolio::InlineRun.new(text, style: style)], style: style,
                                                    column_height: height
    )
    box = flowable.emit(50, 700, 200, nil).first.first
    box.data[:columns].flat_map { |column| column[:items] }
  end

  def simple_layout(writing_mode: :tb_rl, furniture: nil)
    Arrolio::LayoutSpec::Loader.build_from_hash(
      'default_page_template' => 'body',
      'page_templates' => {
        'body' => {
          'page_size' => 'A4',
          'margins' => { 'all' => 50 },
          'writing_mode' => writing_mode.to_s,
          'furniture' => furniture
        }
      },
      'styles' => {
        'body' => { 'font_name' => 'Times-Roman', 'font_size' => 10,
                    'writing_mode' => writing_mode.to_s }
      }
    )
  end

  describe Arrolio::Typography::VerticalForms do
    it 'applies vrt2 before vert and supports extended vertical alternates' do
      expect(described_class.substitute('。')).to eq('︒')
      expect(described_class.substitute('…')).to eq('︙')
      expect(described_class.substitute('—')).to eq('︱')
      expect(described_class.substitute('A', features: [:vert])).to eq('A')
    end

    it 'selects language-specific locl forms for zh-Hant and ja' do
      expect(described_class.localize_base('爲', 'zh-Hant')).to eq('為')
      expect(described_class.localize_base('爲', 'zh_Hant')).to eq('為')
      expect(described_class.localize_base('顏', 'ja-JP')).to eq('顔')
      expect(described_class.localize_base('顏', 'zh-Hant')).to eq('顏')
    end

    it 'keeps Ideographic Variation Sequences as single clusters' do
      text = "\u{908A}\u{E0100}字"
      clusters = described_class.clusters(text)
      expect(clusters.length).to eq(2)
      expect(described_class.ivs?(clusters.first)).to be(true)
      expect(described_class.base_char(clusters.first)).to eq('邊')
      expect(described_class.strip_variation_selectors(text)).to eq('邊字')
      expect(described_class.substitute(clusters.first)).to eq("\u{908A}\u{E0100}")
    end
  end

  describe Arrolio::Typography::Spacing do
    it 'detects Han-Latin boundaries and computes quarter-em gaps' do
      expect(described_class.gap_needed?('漢', 'A')).to be(true)
      expect(described_class.gap_needed?('A', '字')).to be(true)
      expect(described_class.gap_needed?('漢', '字')).to be(false)
      expect(described_class.gaps('漢A字', font_size: 10)).to eq([2.5, 2.5, 0.0])
    end

    it 'expands vertical advances around Han-Latin boundaries when configured' do
      style = vertical_style(han_latin_spacing: 0.25)
      items = vertical_items('漢A', style)
      han = items.find { |item| item[:text] == '漢' }
      expect(han[:advance]).to be_within(0.001).of(12.5)
    end

    it 'leaves advances unchanged when Han-Latin spacing is nil' do
      items = vertical_items('漢A', vertical_style)
      expect(items.find { |item| item[:text] == '漢' }[:advance]).to eq(10.0)
    end
  end

  describe Arrolio::Typography::Punctuation do
    it 'classifies and compresses punctuation under compression modes' do
      expect(described_class.closing?('。')).to be(true)
      expect(described_class.opening?('「')).to be(true)
      expect(described_class.advance_multiplier('。', compression: :normal)).to eq(0.5)
      expect(described_class.advance_multiplier('。', compression: :none)).to eq(1.0)
      expect(described_class.advance_multiplier('漢', compression: :strict)).to eq(1.0)
      expect(described_class.squeeze_pair?('。', '」', compression: :normal)).to be(true)
    end

    it 'supports hanging punctuation and line-end compression in columns' do
      hanging = vertical_style(hanging_punctuation: true)
      items = vertical_items('天地。', hanging, height: 20)
      closing = items.find { |item| item[:source] == '。' }
      expect(closing[:text]).to eq('︒')
      expect(closing[:advance]).to eq(0.0)

      squeezing = vertical_style(punctuation_compression: 'normal')
      compressed = vertical_items('天地。', squeezing, height: 20)
      expect(compressed.find { |item| item[:source] == '。' }[:advance]).to be < 10.0
    end
  end

  describe Arrolio::Typography::Ruby do
    def annotation(id, kind, range, value, params = {})
      Arrolio::Content::Annotation.new(
        id: id, kind: kind, value: value, params: params,
        target: { node: 'p1', offset_range: range }
      )
    end

    it 'merges adjacent group-ruby annotations and splits at line breaks' do # rubocop:disable RSpec/MultipleExpectations
      annotations = [
        annotation('r1', 'pinyin', [0, 1], 'zhōng', { 'group' => true }),
        annotation('r2', 'pinyin', [1, 1], 'zhōng', { 'group' => true })
      ]
      spans = described_class.group_spans('中華', annotations)
      expect(spans.length).to eq(1)
      expect(spans.first.base).to eq('中華')
      expect(spans.first.length).to eq(2)

      parts = described_class.split_at_line_breaks(spans, [1])
      expect(parts.length).to eq(2)
      expect(parts.first.base).to eq('中')
      expect(parts.last.base).to eq('華')
      expect(parts.first.continuation).to be(false)
      expect(parts.last.continuation).to be(true)
      expect(parts.map(&:reading).join).to eq('zhōng')
    end

    it 'ignores nested or overlapping annotations after the outer span' do
      annotations = [
        annotation('outer', 'pron', [0, 3], 'abcdef'),
        annotation('inner', 'pron', [1, 1], 'x')
      ]
      spans = described_class.group_spans('天地玄', annotations)
      expect(spans.length).to eq(1)
      expect(spans.first.reading).to eq('abcdef')
    end

    it 'places horizontal over/under and vertical beside reading boxes' do
      annotation = annotation('r1', 'pinyin', [0, 2], 'zhōng')
      spans = described_class.group_spans('中華民國', [annotation])
      rect = { x: 10.0, y: 100.0, width: 40.0, height: 10.0 }
      over = described_class.place(spans, base_rect: rect, base_length: 4,
                                          font_size: 10, ratio: 0.5, gap: 2,
                                          orientation: :horizontal).first
      expect(over.side).to eq(:over)
      expect(over.y).to be > 110.0
      expect(over.height).to be_within(0.01).of(5.75)

      under_span = described_class::Span.new(
        start: 0, length: 2, base: '中華', reading: 'zhōng', side: :under
      )
      under = described_class.place([under_span], base_rect: rect, base_length: 4,
                                                  font_size: 10, ratio: 0.5, gap: 2,
                                                  orientation: :horizontal).first
      expect(under.y + under.height).to be < 100.0

      vertical_spans = described_class.group_spans('中華民國', [annotation],
                                                   orientation: :vertical)
      vertical = described_class.place(vertical_spans, base_rect: rect, base_length: 4,
                                                       font_size: 10, ratio: 0.5, gap: 2,
                                                       orientation: :vertical).first
      expect(vertical.side).to eq(:right)
      expect(vertical.orientation).to eq(:vertical)
      expect(vertical.x).to be >= 50.0
    end

    it 'adds pinyin and bopomofo tone marks' do
      expect(described_class.pinyin_tone('zhong', 1)).to eq('zhōng')
      expect(described_class.pinyin_tone('ma', 4)).to eq('mà')
      expect(described_class.pinyin_tone('hao', 3)).to eq('hǎo')
      expect(described_class.pinyin_tone('ma', 5)).to eq('ma')
      expect(described_class.bopomofo_tone('ㄓ', 4)).to eq('ㄓˋ')
      expect(described_class.bopomofo_tone('ㄉㄜ', 5)).to eq('˙ㄉㄜ')
    end
  end

  describe Arrolio::Typography::Emphasis do
    it 'provides emphasis marks, reading marks and side-line styles' do # rubocop:disable RSpec/MultipleExpectations
      expect(described_class.mark_char('sesame')).to eq('﹅')
      expect(described_class.mark_char('dot')).to eq('·')
      expect(described_class.mark_char('unknown')).to eq('·')
      expect(described_class.reading_mark('ju')).to eq('、')
      expect(described_class.reading_mark('dou')).to eq('。')
      expect(described_class.reading_marks('甲乙', 'dou')).to eq(['。', '。'])
      expect(described_class.side_line_style('proper-name')).to eq(:straight)
      expect(described_class.side_line_style('book-title')).to eq(:wavy)
      expect(described_class.side_line_style('book-title', { 'style' => 'straight' })).to eq(:straight)
    end

    it 'computes horizontal and vertical emphasis mark positions' do
      rect = { x: 10.0, y: 20.0, width: 40.0, height: 30.0 }
      horizontal = described_class.mark_positions(rect: rect, count: 4,
                                                  orientation: :horizontal, size: 10)
      expect(horizontal.length).to eq(4)
      expect(horizontal.map(&:first).uniq.length).to eq(4)
      expect(horizontal.first.last).to be < 20.0
      vertical = described_class.mark_positions(rect: rect, count: 3,
                                                orientation: :vertical, size: 10)
      expect(vertical.map(&:first)).to all(be > 50.0)
      expect(vertical.first.last).to be > vertical.last.last
    end
  end

  describe Arrolio::Typography::VerticalBidi do
    it 'groups upright Han and rotated Latin/RTL runs' do
      runs = described_class.group('天地AB שָׁלוֹם')
      expect(runs.map(&:text)).to eq(['天地', 'AB ', 'שָׁלוֹם'])
      expect(runs.map(&:rotated)).to eq([false, true, true])
      expect(described_class.script('漢')).to eq(:han)
      expect(described_class.script('あ')).to eq(:kana)
      expect(described_class.script('A')).to eq(:latin)
      expect(described_class.script('ש')).to eq(:rtl)
    end
  end

  describe Arrolio::Typography::PageNumbers do
    it 'formats Chinese, Roman and language-default page numbers' do # rubocop:disable RSpec/MultipleExpectations
      expect(described_class.chinese_numeral(1)).to eq('一')
      expect(described_class.chinese_numeral(10)).to eq('十')
      expect(described_class.chinese_numeral(12)).to eq('十二')
      expect(described_class.chinese_numeral(101)).to eq('一百零一')
      expect(described_class.chinese_numeral(1005)).to eq('一千零五')
      expect(described_class.chinese_numeral(12_345)).to eq('一萬二千三百四十五')
      expect(described_class.chinese_numeral(10_001)).to eq('一萬零一')
      expect(described_class.chinese_numeral(100_000_001)).to eq('一億零一')
      expect(described_class.format(4, style: :roman_upper)).to eq('IV')
      expect(described_class.format(9, style: :roman_lower)).to eq('ix')
      expect(described_class.format(3, style: :decimal)).to eq('3')
      expect(described_class.format(3, style: :default, language: 'zh-Hant')).to eq('三')
    end

    it 'computes vertical and horizontal leaf-centre placement' do
      rect = { x: 50.0, y: 60.0, width: 400.0, height: 700.0 }
      vertical = described_class.leaf_center_position(rect: rect, number: 12,
                                                      style: :cjk, size: 9,
                                                      writing_mode: :tb_rl)
      expect(vertical[:text]).to eq('十二')
      expect(vertical[:orientation]).to eq(:vertical)
      expect(vertical[:x]).to be_within(0.01).of(250.0 - 4.5)
      expect(vertical[:height]).to eq(18.0)
      horizontal = described_class.leaf_center_position(rect: rect, number: 7,
                                                        style: :decimal, size: 9,
                                                        writing_mode: :lr_tb)
      expect(horizontal[:orientation]).to eq(:horizontal)
      expect(horizontal[:text]).to eq('7')
    end
  end

  describe 'font metrics and glyph coverage' do
    it 'models vmtx/VORG vertical advances and origins' do
      metrics = Arrolio::Typography::VerticalMetrics.new(
        units_per_em: 1000, ascent: 880, descent: -120,
        advance_heights: { 5 => 1000, 6 => 500 }, origin_ys: { 5 => 880 }
      )
      expect(metrics.advance_height(5)).to eq(1000)
      expect(metrics.advance_height(6)).to eq(500)
      expect(metrics.advance_width(6, font_size: 10)).to eq(5.0)
      expect(metrics.origin_y(5, font_size: 10)).to eq(8.8)
      expect(metrics.origin_y(6, font_size: 10)).to eq(8.8)
      expect(metrics.has_vertical_tables?).to be(true)
    end

    it 'emits typed ARO-RENDERER-001 diagnostics for missing glyphs' do
      coverage = Arrolio::Typography::GlyphCoverage.new(
        font_name: 'CJK', supported_codepoints: ['漢'.ord, '字'.ord]
      )
      expect(coverage.covered?('漢'.ord)).to be(true)
      expect(coverage.missing_codepoints('漢字龘 ')).to eq(['龘'.ord])
      diagnostics = coverage.diagnostics('漢字龘')
      expect(diagnostics.map(&:code)).to eq(['ARO-RENDERER-001'])
      expect(diagnostics.first.source).to include('stage' => 'renderer', 'font' => 'CJK')
    end
  end

  describe 'vertical annotations, tables, rendering and PSM' do
    let(:layout_spec) { simple_layout }
    let(:style) { layout_spec.resolve_style(:body) }

    def vertical_flowable(text = '天地玄黃宇宙洪荒', anchor_id: 'p1')
      Arrolio::Flowables::VerticalTextFlowable.new(
        [Arrolio::InlineRun.new(text, style: style)], style: style,
                                                      anchor_id: anchor_id, column_height: 60
      )
    end

    def annotation(id, kind, opts = {})
      Arrolio::Content::Annotation.new(
        id: id, kind: kind,
        target: opts[:target] || { node: 'p1', offset_range: [0, 2] },
        params: opts[:params] || {}, value: opts[:value]
      )
    end

    it 'places vertical ruby over/right, interlinear left, marks and side lines' do # rubocop:disable RSpec/MultipleExpectations
      annotations = [
        annotation('ruby', 'pinyin', value: 'tiān'),
        annotation('inter', 'collation', value: 'variant'),
        annotation('marks', 'emphasis'),
        annotation('line', 'book-title', value: 'straight')
      ]
      engine = Arrolio::Engine::Paged.new(
        layout_spec: layout_spec, flowables: [vertical_flowable],
        annotations: annotations
      )
      page = engine.layout.first
      placed = page.annotations.to_h { |ann| [ann.annotation_id, ann] }
      over = placed['ruby']
      expect(over.orientation).to eq(:vertical)
      expect(over.lane).to eq(:over)
      inter = placed['inter']
      expect(inter.orientation).to eq(:vertical)
      expect(inter.x).to be < over.x
      marks = placed['marks']
      expect(marks.orientation).to eq(:vertical)
      expect(marks.marks.length).to eq(2)
      line = placed['line']
      expect(line.orientation).to eq(:vertical)
      expect(line.side_style).to eq(:wavy)
      expect(line.height).to be > 0
    end

    it 'renders vertical annotations and produces schema-valid PSM' do
      annotations = [annotation('ruby', 'pinyin', value: 'tiān'),
                     annotation('line', 'book-title')]
      engine = Arrolio::Engine::Paged.new(
        layout_spec: layout_spec, flowables: [vertical_flowable],
        annotations: annotations
      )
      pages = engine.layout
      psm = engine.to_psm(document: { title: 'Typo', lang: 'zh-Hant' })
      expect(SchemaValidator.errors('psm', Arrolio::Psm::Serializer.to_h(psm))).to eq([])
      runs = psm.pages.first.regions.first.items.grep(Arrolio::Psm::TextBlock)
                 .flat_map { |block| block.lines.flat_map(&:items) }
      expect(runs.map(&:direction)).to all(eq('ttb'))
      expect(runs.first.advances).not_to be_nil
      io = StringIO.new
      Arrolio::Renderer::Pdf.new.render(pages, io: io, layout_spec: layout_spec)
      expect(io.string.bytesize).to be > 100
    end

    it 'lays out vertical table cells with vertical table writing mode' do
      table_style = style.with(writing_mode: :tb_rl)
      cell = Arrolio::Content::Table::Cell.new(
        [Arrolio::Content::Paragraph.new(
          [Arrolio::InlineRun.new('天地玄黃', style: table_style)], style_id: :body
        )]
      )
      table = Arrolio::Content::Table.new(
        body: [Arrolio::Content::Table::Row.new([cell])]
      )
      flowable = Arrolio::Flowables::TableFlowable.new(table, style: table_style)
      boxes, = flowable.emit(50, 700, 100, nil)
      expect(boxes.any? { |box| box.kind == :vertical_text }).to be(true)
    end

    it 'renders leaf-centre Chinese page numbers as furniture' do
      layout = simple_layout(
        furniture: { 'leaf_center' => { 'style' => 'cjk', 'size' => 9 } }
      )
      flowable = Arrolio::Flowables::TextFlowable.new(
        [Arrolio::InlineRun.new('Body', style: layout.resolve_style(:body))],
        style: layout.resolve_style(:body)
      )
      pages = Arrolio::Engine::Paged.new(layout_spec: layout,
                                         flowables: [flowable]).layout
      io = StringIO.new
      Arrolio::Renderer::Pdf.new.render(pages, io: io, layout_spec: layout)
      expect(io.string.bytesize).to be > 100
    end
  end
end
