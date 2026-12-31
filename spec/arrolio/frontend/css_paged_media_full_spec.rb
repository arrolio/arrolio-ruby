# frozen_string_literal: true

require 'spec_helper'
require_relative '../../../scripts/schema_validator'

RSpec.describe 'CSS Paged Media full evaluator' do
  let(:css) do
    <<~CSS
      :root {
        --accent: #d6452b;
        --space: 2mm;
      }
      p {
        color: var(--accent);
        margin: calc(4pt + var(--space)) calc(2 * 4pt);
        font-size: var(--missing, 9pt);
      }
      .override { color: red !important; }
      .override { color: blue; }
      .reset { color: red; }
      .reset { color: initial; }
      .inherit { color: inherit; }
      @page {
        size: A4;
        column-count: 2;
        column-gap: 12pt;
        column-rule: 0.5pt solid black;
        @top-center { content: "Chapter " string(chapter) " · " counter(page) " / " counter(pages); }
        @bottom-left { content: element(footer); }
        @footnote { border-top: 1pt solid black; }
      }
      @page :blank { margin-top: 20mm; }
      @page :nth(2n+1) { margin-bottom: 15mm; }
      @page cover:first { margin-top: 10mm; }
      @page cover:nth(2) { margin-bottom: 8mm; }
      @page :left { @top-left { content: "Left"; } }
      @font-face {
        font-family: "Y";
        src: url("y.woff2") format("woff2"), url("y.woff") format("woff");
        font-weight: 700;
        font-style: italic;
        font-display: swap;
        font-stretch: condensed;
        font-feature-settings: "liga" 1;
        unicode-range: U+0000-00FF;
      }
      @supports (color: red) {
        .supported { color: #123456; }
      }
      @supports (display: grid) {
        .unsupported-grid { color: #abcdef; }
      }
      @media print {
        .printonly { font-size: 9pt; }
      }
      @media screen {
        .screenonly { color: red; }
      }
      p::before { content: counter(section) ". "; }
      a::after { content: leader(".") target-counter(attr(href), page); }
      a {
        bookmark-level: 1;
        bookmark-label: content();
        string-set: target content();
        counter-increment: section;
        counter-reset: subsection 2;
        float: footnote;
        position: running(header);
        ruby-position: over;
        ruby-align: center;
        text-emphasis: dot red;
        text-transform: uppercase;
        letter-spacing: 1pt;
        word-spacing: 2pt;
        orphans: 3;
        widows: 4;
        border: 1pt solid black;
        display: table;
      }
      body {
        column-count: 2;
        column-gap: 10pt;
        column-rule: 0.5pt dashed red;
      }
      .mixed {
        writing-mode: vertical-rl;
        margin-inline-start: 10pt;
        margin-inline-end: 4pt;
        padding-block-start: 2pt;
        padding-block-end: 3pt;
        font-weight: bold;
        font-style: italic;
        color: hsl(0, 100%, 50%);
      }
      .logical-shorthand {
        writing-mode: rl-tb;
        margin-inline: 5pt 9pt;
        padding-block: 2pt;
      }
    CSS
  end

  let(:result) { Arrolio::Frontend::Css::Compiler.new.compile(css) }
  let(:spec) { result.layout_spec }

  it 'resolves custom properties, var() fallbacks, calc(), !important and global keywords', :aggregate_failures do
    p_style = spec.resolve_style(:p)
    expect(p_style.fill_color).to eq('#d6452b')
    expect(p_style.margin_top).to be_within(0.01).of(4.0 + (2 * Arrolio::LayoutSpec::Loader::MM_TO_PT))
    expect(p_style.margin_right).to eq(8.0)
    expect(p_style.font_size).to eq(9.0)
    expect(spec.resolve_style(:'.override').fill_color).to eq('red')
    expect(spec.resolve_style(:'.reset').fill_color).to be_nil
    expect(spec.styles.overrides[:'.inherit'][:parent]).to eq('body')
  end

  it 'parses page selectors including blank, nth(), named combinations and page columns', :aggregate_failures do
    expect(spec.page_templates.keys).to include(:body, :blank, :nth_2n_1, :cover, :cover_first, :cover_nth_2)
    expect(spec.page_template(:blank).margins[:top]).to be_within(0.01).of(20 * Arrolio::LayoutSpec::Loader::MM_TO_PT)
    expect(spec.page_template(:nth_2n_1).margins[:bottom]).to be_within(0.01).of(15 * Arrolio::LayoutSpec::Loader::MM_TO_PT)
    expect(spec.page_template(:cover_first).margins[:top]).to be_within(0.01).of(10 * Arrolio::LayoutSpec::Loader::MM_TO_PT)
    expect(spec.page_template(:cover_nth_2).margins[:bottom]).to be_within(0.01).of(8 * Arrolio::LayoutSpec::Loader::MM_TO_PT)
    expect(spec.page_selectors.map { |entry| entry['pseudo'] }).to include('blank', 'nth(2n+1)', 'nth(2)')
    body = spec.page_template(:body)
    expect(body.columns).to eq(2)
    expect(body.column_gap).to eq(10.0)
    expect(body.column_rule[:width]).to be_within(0.01).of(0.5)
    expect(body.column_rule[:color]).to eq('red')
    expect(body.column_rule[:style]).to eq('dashed')
  end

  it 'maps margin boxes, running elements, strings, page counters and footnote area' do
    hf = spec.header_footer_config
    expect(hf['header_center']).to eq('Chapter {{string:chapter}} · %d / %p')
    expect(hf['footer_left']).to eq('{{element:footer}}')
    expect(hf['header_template']).to eq('Chapter {{string:chapter}} · %d / %p')
    expect(hf['page_margin_boxes']).to eq('left' => { 'header_left' => 'Left' })
    expect(hf['footnote_area']).to eq('border-top' => '1pt solid black')
    expect(spec.generated['running_elements']).to include('selector' => 'a', 'name' => 'header')
  end

  it 'collects a complete font manifest including descriptors' do
    manifest = spec.font_manifest_config
    expect(manifest['families']).to eq('Y' => { 'bold_italic' => 'y.woff2' })
    face = manifest['faces'].first
    expect(face).to include(
      'family' => 'Y', 'variant' => 'bold_italic', 'src' => 'y.woff2',
      'weight' => '700', 'style' => 'italic', 'display' => 'swap',
      'stretch' => 'condensed', 'feature_settings' => '"liga" 1',
      'unicode_range' => 'U+0000-00FF'
    )
  end

  it 'evaluates @supports and @media' do
    expect(spec.resolve_style(:'.supported').fill_color).to eq('#123456')
    expect(spec.styles.overrides.key?(:'.unsupported-grid')).to be(false)
    expect(spec.resolve_style(:'.printonly').font_size).to eq(9.0)
    expect(spec.styles.overrides.key?(:'.screenonly')).to be(false)
    messages = result.diagnostics.map(&:message).join("\n")
    expect(messages).to include('@supports (display: grid)')
    expect(messages).to include('@media screen')
  end

  it 'compiles generated content, targets, counters, string-set and bookmarks' do
    generated = spec.generated
    expect(generated['pseudo_elements']['p']['before']['content'].first).to include(
      'type' => 'counter', 'name' => 'section'
    )
    after_nodes = generated['pseudo_elements']['a']['after']['content']
    expect(after_nodes.map { |node| node['type'] }).to eq(['leader', 'target_counter'])
    expect(generated['targets'].first).to include(
      'selector' => 'a::after', 'function' => 'target_counter'
    )
    expect(generated['string_set'].first).to include('selector' => 'a', 'name' => 'target')
    expect(generated['counters'].map { |entry| entry['name'] }).to contain_exactly('section', 'subsection')
    expect(generated['bookmarks'].first).to include('selector' => 'a', 'level' => 1)
  end

  it 'lays out compiled styles into a schema-valid PSM' do
    style = spec.resolve_style(:p)
    flowable = Arrolio::Flowables::TextFlowable.new(
      [Arrolio::InlineRun.new('CSS paged media', style: style)], style: style
    )
    engine = Arrolio::Engine::Paged.new(layout_spec: spec, flowables: [flowable])
    engine.layout
    psm = engine.to_psm
    expect(psm.pages.length).to be >= 1
    expect(SchemaValidator.errors('psm', Arrolio::Psm::Serializer.to_h(psm))).to eq([])
  end

  it 'maps float, position, ruby, emphasis, logical properties and colors on styles', :aggregate_failures do
    a_style = spec.resolve_style(:a)
    expect(a_style.float).to eq('footnote')
    expect(a_style.position).to eq('running(header)')
    expect(a_style.ruby_position).to eq('over')
    expect(a_style.ruby_align).to eq('center')
    expect(a_style.text_emphasis).to eq('dot red')
    expect(a_style.text_transform).to eq('uppercase')
    expect(a_style.character_spacing).to eq(1.0)
    expect(a_style.word_spacing).to eq(2.0)
    expect(a_style.orphans).to eq(3)
    expect(a_style.widows).to eq(4)
    expect(a_style.border).to eq('1pt solid black')

    mixed = spec.resolve_style(:'.mixed')
    expect(mixed.writing_mode).to eq(:tb_rl)
    expect(mixed.margin_top).to eq(10.0)
    expect(mixed.margin_bottom).to eq(4.0)
    expect(mixed.padding_right).to eq(2.0)
    expect(mixed.padding_left).to eq(3.0)
    expect(mixed.font_weight).to eq('bold')
    expect(mixed.font_style).to eq('italic')
    expect(mixed.fill_color).to eq('#ff0000')

    logical = spec.resolve_style(:'.logical-shorthand')
    expect(logical.margin_right).to eq(5.0)
    expect(logical.margin_left).to eq(9.0)
    expect(logical.padding_top).to eq(2.0)
    expect(logical.padding_bottom).to eq(2.0)
  end
end
