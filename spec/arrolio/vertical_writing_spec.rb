# frozen_string_literal: true

require 'spec_helper'
require 'stringio'
require_relative '../../scripts/schema_validator'

RSpec.describe 'Vertical writing and RTL layout' do
  let(:mm) { Arrolio::LayoutSpec::Loader::MM_TO_PT }

  def simple_layout(yaml = nil)
    Arrolio::LayoutSpec::Loader.load(yaml || <<~YAML)
      default_page_template: body
      page_templates:
        body: { page_size: A4, margins: { all: 50 } }
      styles:
        body: { font_name: Times-Roman, font_size: 11 }
    YAML
  end

  def text_flowable(text, style)
    Arrolio::Flowables::TextFlowable.new(
      [Arrolio::InlineRun.new(text, style: style)], style: style
    )
  end

  describe 'LayoutSpec writing_mode parsing' do
    it 'parses writing_mode, text_orientation and logical margins on styles' do
      spec = simple_layout(<<~YAML)
        default_page_template: body
        page_templates:
          body: { page_size: A4, margins: { all: 50 } }
        styles:
          body:
            font_name: Times-Roman
            font_size: 11
            writing_mode: tb_rl
            text_orientation: upright
            margin_inline_start: 12
            margin_inline_end: 4
          rtl:
            writing_mode: rl_tb
            margin_inline_start: 20
            margin_inline_end: 6
      YAML
      vertical = spec.resolve_style(:body)
      rtl = spec.resolve_style(:rtl)

      expect(vertical.writing_mode).to eq(:tb_rl)
      expect(vertical.text_orientation).to eq(:upright)
      expect(vertical.margin_top).to eq(12.0)
      expect(vertical.margin_bottom).to eq(4.0)
      expect(rtl.writing_mode).to eq(:rl_tb)
      expect(rtl.margin_right).to eq(20.0)
      expect(rtl.margin_left).to eq(6.0)
    end

    it 'parses page template writing_mode and logical margin edges' do
      spec = simple_layout(<<~YAML)
        default_page_template: body
        page_templates:
          body:
            page_size: A4
            writing_mode: tb_rl
            margins:
              block_start: 15mm
              block_end: 10mm
              inline_start: 20mm
              inline_end: 5mm
      YAML
      template = spec.page_template(:body)

      expect(template.writing_mode).to eq(:tb_rl)
      expect(template.vertical?).to be(true)
      expect(template.margins[:top]).to be_within(0.01).of(20 * mm)
      expect(template.margins[:bottom]).to be_within(0.01).of(5 * mm)
      expect(template.margins[:right]).to be_within(0.01).of(15 * mm)
      expect(template.margins[:left]).to be_within(0.01).of(10 * mm)
    end
  end

  describe 'RTL (rl_tb) layout' do
    it 'right-aligns and reverses RTL text while leaving Latin in order' do
      layout = simple_layout
      context = Arrolio::FlowContext.new(layout_spec: layout)
      rtl_style = Arrolio::Style::Definition.new(
        font_name: 'Times-Roman', font_size: 12, writing_mode: :rl_tb,
        align: :left
      )
      arabic = text_flowable('שלום עולם', rtl_style)
      boxes, = arabic.emit(50, 700, 300, context)
      box = boxes.first
      expect(box.data[:lines].first.align).to eq(:right)
      expect(box.data[:lines].first.placed_runs.map { |pr| pr.run.text }.join).to eq('םלוע םולש')
      expect(box.data[:lines].first.x_offset).to be > 0

      latin = text_flowable('Hello World', rtl_style)
      lboxes, = latin.emit(50, 700, 300, context)
      line = lboxes.first.data[:lines].first
      expect(line.align).to eq(:right)
      expect(line.placed_runs.map { |pr| pr.run.text }.join).to eq('Hello World')
    end

    it 'propagates rl_tb to table cells and header rows' do
      style = Arrolio::Style::Definition.new(
        font_name: 'Times-Roman', font_size: 10, writing_mode: :rl_tb
      )
      cell = ->(text) { Arrolio::Content::Table::Cell.new([Arrolio::Content::Paragraph.new([Arrolio::InlineRun.new(text, style: style)], style_id: :table_cell)]) }
      table = Arrolio::Content::Table.new(
        header: [Arrolio::Content::Table::Row.new([cell.call('Header')])],
        body: [Arrolio::Content::Table::Row.new([cell.call('مرحبا')])]
      )
      flowable = Arrolio::Flowables::TableFlowable.new(table, style: style)
      boxes, = flowable.emit(50, 700, 300, nil)
      text_boxes = boxes.select { |box| box.kind == :text }
      expect(text_boxes.length).to eq(2)
      expect(text_boxes.map { |box| box.data[:lines].first.align }).to all(eq(:right))
      expect(text_boxes.last.data[:lines].first.placed_runs.map { |pr| pr.run.text }.join).to eq('ابحرم')
    end

    it 'emits rtl direction in PSM text runs' do
      layout = simple_layout
      style = Arrolio::Style::Definition.new(
        font_name: 'Times-Roman', font_size: 11, writing_mode: :rl_tb
      )
      engine = Arrolio::Engine::Paged.new(layout_spec: layout,
                                          flowables: [text_flowable('שלום', style)])
      engine.layout
      psm = engine.to_psm
      block = psm.pages.first.regions.first.items.grep(Arrolio::Psm::TextBlock).first
      run = block.lines.first.items.first
      expect(run.direction).to eq('rtl')
      expect(block.lines.first.align).to eq('right')
    end
  end

  describe 'Vertical text (tb_rl / tb_lr)' do
    let(:vertical_style) do
      Arrolio::Style::Definition.new(
        font_name: 'Times-Roman', font_size: 10, writing_mode: :tb_rl,
        line_spacing: 1.2
      )
    end

    it 'stacks CJK text in vertical columns progressing right-to-left' do
      flowable = Arrolio::Flowables::VerticalTextFlowable.new(
        [Arrolio::InlineRun.new('天地玄黃宇宙洪荒', style: vertical_style)],
        style: vertical_style, column_height: 30
      )
      boxes, = flowable.emit(50, 700, 200, nil)
      box = boxes.first
      columns = box.data[:columns]

      expect(box.kind).to eq(:vertical_text)
      expect(columns.length).to eq(3)
      expect(columns.first[:items].map { |item| item[:text] }).to eq(['天', '地', '玄'])
      expect(columns.first[:x]).to be > columns.last[:x]
      columns.first[:items].each_cons(2) do |upper, lower|
        expect(upper[:y]).to be > lower[:y]
      end
    end

    it 'progresses columns left-to-right in tb_lr' do
      style = vertical_style.with(writing_mode: :tb_lr)
      flowable = Arrolio::Flowables::VerticalTextFlowable.new(
        [Arrolio::InlineRun.new('天地玄黃', style: style)],
        style: style, column_height: 20
      )
      boxes, = flowable.emit(50, 700, 200, nil)
      columns = boxes.first.data[:columns]

      expect(columns.length).to eq(2)
      expect(columns.first[:x]).to be < columns.last[:x]
    end

    it 'delegates vertical TextFlowable emission to vertical layout' do
      flowable = text_flowable('天地玄黃', vertical_style)
      boxes, _consumed = flowable.emit(50, 700, 200, nil)
      expect(boxes.first.kind).to eq(:vertical_text)
      expect(boxes.first.data[:columns].first[:items].map { |i| i[:text] }).to start_with('天')
    end

    it 'applies mixed, upright and sideways text orientation' do
      mixed = Arrolio::Flowables::VerticalTextFlowable.new(
        [Arrolio::InlineRun.new('漢字ABC123', style: vertical_style)],
        style: vertical_style, column_height: 200
      )
      mixed_box = mixed.emit(50, 700, 200, nil).first.first
      mixed_items = mixed_box.data[:columns].flat_map { |c| c[:items] }
      expect(mixed_items.select { |i| i[:orientation] == :upright }.map { |i| i[:text] }).to eq(['漢', '字'])
      expect(mixed_items.find { |i| i[:text] == 'ABC123' }[:orientation]).to eq(:rotated)

      upright_style = vertical_style.with(text_orientation: :upright)
      upright = Arrolio::Flowables::VerticalTextFlowable.new(
        [Arrolio::InlineRun.new('ABC', style: vertical_style.with(text_orientation: :upright))],
        style: upright_style, column_height: 200
      )
      upright_items = upright.emit(50, 700, 200, nil).first.first.data[:columns].flat_map { |c| c[:items] }
      expect(upright_items.map { |i| i[:orientation] }).to all(eq(:upright))

      sideways_style = vertical_style.with(text_orientation: :sideways)
      sideways = Arrolio::Flowables::VerticalTextFlowable.new(
        [Arrolio::InlineRun.new('漢字', style: sideways_style)],
        style: sideways_style, column_height: 200
      )
      sideways_items = sideways.emit(50, 700, 200, nil).first.first.data[:columns].flat_map { |c| c[:items] }
      expect(sideways_items.map { |i| i[:orientation] }).to all(eq(:rotated))
    end

    it 'substitutes vertical punctuation presentation forms' do
      flowable = Arrolio::Flowables::VerticalTextFlowable.new(
        [Arrolio::InlineRun.new('天。地「人」', style: vertical_style)],
        style: vertical_style, column_height: 200
      )
      items = flowable.emit(50, 700, 200, nil).first.first.data[:columns]
                      .flat_map { |c| c[:items] }
      expect(items.map { |i| i[:text] }).to include('︒', '﹁', '﹂')
    end

    it 'combines digit pairs as tate-chu-yoko cells' do
      style = vertical_style.with(text_combine_upright: true)
      flowable = Arrolio::Flowables::VerticalTextFlowable.new(
        [Arrolio::InlineRun.new('第12回', style: style)],
        style: style, column_height: 200
      )
      items = flowable.emit(50, 700, 200, nil).first.first.data[:columns]
                      .flat_map { |c| c[:items] }
      combined = items.find { |item| item[:text] == '12' }
      expect(combined).not_to be_nil
      expect(combined[:orientation]).to eq(:tate_chu_yoko)
    end

    it 'snaps characters and columns to the character grid' do
      layout = simple_layout(<<~YAML)
        default_page_template: body
        page_templates:
          body:
            page_size: A4
            margins: { all: 50 }
            writing_mode: tb_rl
            character_grid:
              char_pitch: 15pt
              line_pitch: 20pt
              chars_per_line: 10
              lines_per_page: 20
        styles:
          body: { font_name: Times-Roman, font_size: 10, writing_mode: tb_rl }
      YAML
      context = Arrolio::FlowContext.new(layout_spec: layout, page_number: 1)
      flowable = Arrolio::Flowables::VerticalTextFlowable.new(
        [Arrolio::InlineRun.new('天地玄黃宇宙', style: layout.resolve_style(:body))],
        style: layout.resolve_style(:body), column_height: 30
      )
      box = flowable.emit(100, 700, 200, context).first.first
      columns = box.data[:columns]

      expect(columns.length).to eq(3)
      expect(columns.first[:x] - columns.last[:x]).to eq(40.0)
      expect(columns.first[:items][0][:y] - columns.first[:items][1][:y]).to eq(15.0)
    end

    it 'applies kinsoku prohibitions at column boundaries' do
      closing = Arrolio::Flowables::VerticalTextFlowable.new(
        [Arrolio::InlineRun.new('天地。玄黃', style: vertical_style)],
        style: vertical_style, column_height: 20
      )
      closing_columns = closing.emit(50, 700, 200, nil).first.first.data[:columns]
      expect(closing_columns.first[:items].map { |i| i[:text] }).to eq(['天', '地', '︒'])
      closing_columns.each do |column|
        first = column[:items].first[:text][0]
        expect(['。', '、', '，', '：', '；', '？', '！', '）', '」', '』'].include?(first)).to be(false)
      end

      opening = Arrolio::Flowables::VerticalTextFlowable.new(
        [Arrolio::InlineRun.new('天地「玄', style: vertical_style)],
        style: vertical_style, column_height: 30
      )
      opening_columns = opening.emit(50, 700, 200, nil).first.first.data[:columns]
      expect(opening_columns.first[:items].map { |i| i[:text] }).to eq(['天', '地'])
      expect(opening_columns.last[:items].map { |i| i[:text] }).to eq(['﹁', '玄'])
    end

    it 'emits vertical text blocks with ttb runs and character grid in PSM' do # rubocop:disable RSpec/ExampleLength
      layout = simple_layout(<<~YAML)
        default_page_template: body
        page_templates:
          body:
            page_size: A4
            margins: { all: 50 }
            writing_mode: tb_rl
            character_grid:
              char_pitch: 15pt
              line_pitch: 20pt
              chars_per_line: 10
              lines_per_page: 20
        styles:
          body: { font_name: Times-Roman, font_size: 10, writing_mode: tb_rl }
      YAML
      style = layout.resolve_style(:body)
      flowable = Arrolio::Flowables::VerticalTextFlowable.new(
        [Arrolio::InlineRun.new('天地ABC玄黃', style: style)],
        style: style, column_height: 30
      )
      engine = Arrolio::Engine::Paged.new(layout_spec: layout, flowables: [flowable])
      engine.layout
      psm = engine.to_psm
      page = psm.pages.first
      block = page.regions.first.items.grep(Arrolio::Psm::TextBlock).first
      runs = block.lines.flat_map(&:items)

      expect(page.character_grid).not_to be_nil
      expect(block.lines.length).to be >= 2
      expect(runs.map(&:direction)).to all(eq('ttb'))
      expect(runs.map(&:orientation)).to include('upright', 'rotated')
      expect(SchemaValidator.errors('psm', Arrolio::Psm::Serializer.to_h(psm))).to eq([])
    end
  end

  describe 'Classical CJK page furniture' do
    let(:furniture_yaml) do
      <<~YAML
        default_page_template: body
        page_templates:
          body:
            page_size: A4
            margins: { all: 60 }
            writing_mode: tb_rl
            furniture:
              writing_mode: tb_rl
              frame: { inset: 6, stroke_width: 1.5, double: true, gap: 3, color: black }
              column_rules: { enabled: true, count: 3, width: 0.5, inset: 10, color: black }
              fish_tail: { position: both, size: 12, filled: true }
              running_head: { text: Running Head, volume: Volume One, size: 9, align: center }
              colophon: { corner: bottom_left, text: Colophon, size: 8 }
        styles:
          body: { font_name: Times-Roman, font_size: 11 }
      YAML
    end

    it 'parses furniture config from the page template' do
      layout = simple_layout(furniture_yaml)
      template = layout.page_template(:body)

      expect(template.writing_mode).to eq(:tb_rl)
      expect(template.furniture['frame']['inset']).to eq(6.0)
      expect(template.furniture['column_rules']['enabled']).to eq(true)
      expect(template.furniture['fish_tail']['position']).to eq('both')
    end

    it 'renders frame, column rules, fish-tail, running head and colophon' do
      layout = simple_layout(furniture_yaml)
      style = layout.resolve_style(:body)
      flowable = text_flowable('Body text', style)
      pages = Arrolio::Engine::Paged.new(layout_spec: layout, flowables: [flowable]).layout
      io = StringIO.new
      Arrolio::Renderer::Pdf.new.render(pages, io: io, layout_spec: layout)
      document = Eikogram::Pdf::Document.new(io: StringIO.new(io.string))
      content = document.pages.first.decoded_content
      text = Eikogram::Pdf::Task::ExtractText.call(document).join("\n")

      expect(content).to include(' re')
      expect(content).to include("h\n")
      expect(text).to include('Running Head')
      expect(text).to include('Colophon')
    end
  end
end
