# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Arrolio::Frontend::Css::Compiler do
  let(:css) do
    <<~CSS
      @page {
        size: A4;
        margin: 20mm;
        margin-top: 30mm;
        @top-center { content: "Title"; }
        @bottom-right { content: counter(page); }
      }
      @page cover { size: 148mm 210mm; }
      @page :first { margin: 0; }
      @page :left { margin-left: 35mm; }
      @page :right { margin-right: 25mm; }
      @page cover:first { margin-top: 10mm; }
      @font-face {
        font-family: "X";
        src: url("fonts/x-bold.woff2");
        font-weight: bold;
      }
      @media print {
        p { color: rgb(34, 34, 34); }
      }
      @media screen {
        p { color: red; }
      }
      @supports (display: grid) {
        p { color: blue; }
      }
      p {
        font-family: "Times-Roman", serif;
        font-size: 10pt;
        font-weight: bold;
        font-style: italic;
        color: #222;
        text-align: justify;
        text-indent: 12pt;
        margin: 4pt 8pt;
        padding: 2pt 3pt 4pt;
        line-height: 1.4;
        break-before: page;
        break-after: avoid;
        break-inside: avoid;
        text-decoration: underline;
      }
      h1 {
        font-size: 16pt;
        writing-mode: vertical-rl;
        text-orientation: upright;
        text-combine-upright: digits;
        hyphenate: auto;
        color: red;
        page-break-inside: avoid;
      }
      a:hover { color: red; }
      div { background: red; }
      @unknown { color: red; }
    CSS
  end

  let(:result) { described_class.new.compile(css) }
  let(:mm) { Arrolio::LayoutSpec::Loader::MM_TO_PT }

  it 'compiles @page rules and page selectors into named, first, odd and even templates' do
    spec = result.layout_spec

    expect(spec.default_page_template).to eq(:body)
    expect(spec.page_templates.keys).to contain_exactly(
      :body, :cover, :first, :left, :right, :cover_first
    )
    expect(spec.page_template_selector.first_template).to eq(:first)
    expect(spec.page_template_selector.even_template).to eq(:left)
    expect(spec.page_template_selector.odd_template).to eq(:right)
  end

  it 'maps @page size, margins and selector inheritance onto page templates' do # rubocop:disable RSpec/MultipleExpectations
    spec = result.layout_spec
    body = spec.page_template(:body)
    cover = spec.page_template(:cover)
    first = spec.page_template(:first)
    left = spec.page_template(:left)
    cover_first = spec.page_template(:cover_first)

    expect(body.width).to be_within(0.01).of(210 * mm)
    expect(body.margins[:top]).to be_within(0.01).of(30 * mm)
    expect(body.margins[:left]).to be_within(0.01).of(20 * mm)
    expect(cover.width).to be_within(0.01).of(148 * mm)
    expect(cover.height).to be_within(0.01).of(210 * mm)
    expect(first.width).to be_within(0.01).of(210 * mm)
    expect(first.margins[:left]).to eq(0.0)
    expect(left.margins[:left]).to be_within(0.01).of(35 * mm)
    expect(left.margins[:right]).to be_within(0.01).of(20 * mm)
    expect(cover_first.width).to be_within(0.01).of(148 * mm)
    expect(cover_first.margins[:top]).to be_within(0.01).of(10 * mm)
    expect(cover_first.margins[:bottom]).to be_within(0.01).of(20 * mm)
  end

  it 'maps margin boxes to header/footer templates and collects @font-face into the font manifest' do
    spec = result.layout_spec

    expect(spec.header_footer_config['header_center']).to eq('Title')
    expect(spec.header_footer_config['footer_right']).to eq('%d')
    expect(spec.header_footer_config['header_template']).to eq('Title')
    expect(spec.header_footer_config['footer_template']).to eq('%d')
    expect(spec.font_manifest_config['families']).to eq(
      'X' => { 'bold' => 'fonts/x-bold.woff2' }
    )
    expect(spec.font_manifest_config['faces'].first).to include(
      'family' => 'X', 'variant' => 'bold', 'src' => 'fonts/x-bold.woff2'
    )
  end

  it 'compiles style rules and expanded properties into layout styles' do # rubocop:disable RSpec/MultipleExpectations
    spec = result.layout_spec
    style = spec.resolve_style(:p)
    h1 = spec.resolve_style(:h1)

    expect(style.font_name).to eq('Times-Roman')
    expect(style.font_size).to eq(10.0)
    expect(style.font_weight).to eq('bold')
    expect(style.font_style).to eq('italic')
    expect(style.fill_color).to eq('#222222')
    expect(style.align).to eq(:justify)
    expect(style.text_indent).to eq(12.0)
    expect(style.margin_top).to eq(4.0)
    expect(style.margin_right).to eq(8.0)
    expect(style.padding_top).to eq(2.0)
    expect(style.padding_right).to eq(3.0)
    expect(style.padding_bottom).to eq(4.0)
    expect(style.padding_left).to eq(3.0)
    expect(style.line_spacing).to eq(1.4)
    expect(style.page_break_before).to be(true)
    expect(style.keep_with_next).to be(true)
    expect(style.keep_together).to be(true)
    expect(style.underline).to be(true)
    expect(style.text_decoration).to eq('underline')

    expect(h1.writing_mode).to eq(:tb_rl)
    expect(h1.text_orientation).to eq(:upright)
    expect(h1.text_combine_upright).to eq('digits')
    expect(h1.hyphenate).to be(true)
    expect(h1.fill_color).to eq('red')
    expect(h1.keep_together).to be(true)
  end

  it 'unwraps @media print and records typed diagnostics for unsupported constructs' do
    codes = result.diagnostics.map(&:code)
    messages = result.diagnostics.map(&:message).join("\n")

    expect(codes).to contain_exactly('ARO-CSS-002', 'ARO-CSS-002',
                                     'ARO-CSS-003', 'ARO-CSS-001', 'ARO-CSS-002')
    expect(messages).to include('@media screen')
    expect(messages).to include('@supports')
    expect(messages).to include('a:hover')
    expect(messages).to include('background')
    expect(messages).to include('@unknown')
    expect(result.diagnostics.map(&:source).all? do |source|
      source['stage'] == 'frontend-css'
    end).to be(true)
  end

  it 'defaults to an A4 body template when no @page rule is present' do
    defaulted = described_class.new.compile('p { font-size: 11pt; }')
    template = defaulted.layout_spec.page_template(:body)

    expect(defaulted.layout_spec.default_page_template).to eq(:body)
    expect(template.width).to be_within(0.01).of(210 * mm)
    expect(template.margins[:left]).to eq(72.0)
    expect(defaulted.layout_spec.resolve_style(:p).font_size).to eq(11.0)
  end

  it 'is deterministic across compiles' do
    second = described_class.new.compile(css)

    expect(second.layout_spec).to eq(result.layout_spec)
    expect(second.diagnostics.map(&:code)).to eq(result.diagnostics.map(&:code))
  end
end
