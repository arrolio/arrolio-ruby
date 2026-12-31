# frozen_string_literal: true

require 'spec_helper'
require 'stringio'

RSpec.describe 'Multi-column page regions' do
  def layout_with(columns, balance: true, rule: nil)
    spec = columns.is_a?(Hash) ? columns.dup : { 'count' => columns }
    spec['balance'] = balance
    spec['rule'] = rule if rule
    Arrolio::Style::Presets.load(:technical_report, overrides: {
      'page_templates' => { 'body' => { 'columns' => spec } }
    })
  end

  def paragraph_flowables(layout, count, words: 120)
    style = layout.resolve_style(:body)
    Array.new(count) do |index|
      Arrolio::Flowables::TextFlowable.new(
        [Arrolio::InlineRun.new("Paragraph #{index} #{'word ' * words}", style: style)],
        style: style
      )
    end
  end

  describe 'layout spec parsing' do
    it 'parses an integer column shorthand' do
      layout = layout_with(2)
      template = layout.page_template_for(1)
      expect(template.columns).to eq(2)
      expect(template.multi_column?).to be(true)
      expect(template.column_gap).to be > 0
      expect(template.column_set.column_count).to eq(2)
    end

    it 'parses columns with gap, explicit width, rule and balance' do
      layout = layout_with({ 'count' => 3, 'gap' => '12mm', 'width' => '60mm',
                             'rule' => { 'width' => '0.5mm', 'color' => 'black' } },
                           balance: false)
      template = layout.page_template_for(1)
      expect(template.columns).to eq(3)
      expect(template.column_gap).to be_within(0.01).of(12 * 72.0 / 25.4)
      expect(template.resolved_column_width).to be_within(0.01).of(60 * 72.0 / 25.4)
      expect(template.column_rule[:width]).to be_within(0.01).of(0.5 * 72.0 / 25.4)
      expect(template.column_balance).to be(false)
      expect(template.column_x(2)).to be > template.column_x(1)
    end

    it 'rejects a column count below one' do
      expect do
        Arrolio::LayoutSpec::Loader.build_from_hash(
          'page_templates' => { 'body' => { 'page_size' => 'A4', 'margins' => 50,
                                            'columns' => { 'count' => 0 } } },
          'styles' => { 'body' => { 'font_name' => 'Times-Roman', 'font_size' => 11 } }
        )
      end.to raise_error(Arrolio::LayoutSpecError, /count must be >= 1/)
    end
  end

  describe 'engine flow' do
    it 'flows content column-by-column and breaks pages when all columns fill' do
      layout = layout_with({ 'count' => 2, 'gap' => '20mm' })
      template = layout.page_template_for(1)
      engine = Arrolio::Engine::Paged.new(layout_spec: layout,
                                          flowables: paragraph_flowables(layout, 10))
      pages = engine.layout
      expect(pages.length).to be >= 2
      xs = pages.first.each_box.to_a.map(&:x).uniq.map { |x| x.round(2) }
      expect(xs).to include(template.column_x(0).round(2), template.column_x(1).round(2))
      boxes = pages.first.each_box.to_a
      expect(boxes.map { |b| b.x + b.width }.max).to be <=
        (template.column_x(1) + template.resolved_column_width + 0.01)
    end

    it 'fills three columns before breaking' do
      layout = layout_with({ 'count' => 3, 'gap' => '10mm' })
      template = layout.page_template_for(1)
      engine = Arrolio::Engine::Paged.new(layout_spec: layout,
                                          flowables: paragraph_flowables(layout, 9, words: 120))
      pages = engine.layout
      xs = pages.first.each_box.to_a.map(&:x).uniq.map { |x| x.round(2) }
      expect(xs).to include(template.column_x(0).round(2),
                            template.column_x(1).round(2),
                            template.column_x(2).round(2))
    end

    it 'balances the last page across columns within about one line' do
      layout = layout_with({ 'count' => 2, 'gap' => '20mm', 'balance' => true })
      engine = Arrolio::Engine::Paged.new(layout_spec: layout,
                                          flowables: paragraph_flowables(layout, 4, words: 80))
      pages = engine.layout
      last = pages.last
      template = layout.page_template_for(last.number)
      boxes = last.each_box.to_a
      top = template.body_region.y + template.body_region.height
      heights = (0...2).map do |col|
        x = template.column_x(col)
        column_boxes = boxes.select { |b| (b.x - x).abs < 0.5 }
        next 0.0 if column_boxes.empty?

        top - column_boxes.map(&:y).min
      end
      expect(heights.count(&:positive?)).to eq(2)
      expect((heights[0] - heights[1]).abs).to be <= 15.0
    end

    it 'leaves single-column flow unchanged' do
      layout = Arrolio::Style::Presets.load(:technical_report)
      template = layout.page_template_for(1)
      expect(template.columns).to eq(1)
      engine = Arrolio::Engine::Paged.new(layout_spec: layout,
                                          flowables: paragraph_flowables(layout, 2))
      pages = engine.layout
      xs = pages.first.each_box.to_a.map(&:x).uniq
      expect(xs).to eq([template.body_region.x])
    end
  end

  describe 'column rules' do
    it 'draws a vertical rule in each column gap' do
      layout = layout_with({ 'count' => 2, 'gap' => '20mm',
                             'rule' => { 'width' => 1, 'color' => 'black' } })
      template = layout.page_template_for(1)
      engine = Arrolio::Engine::Paged.new(layout_spec: layout,
                                          flowables: paragraph_flowables(layout, 2))
      pages = engine.layout
      io = StringIO.new
      Arrolio::Renderer::Pdf.new.render(pages, io: io, layout_spec: layout)
      doc = Eikogram::Pdf::Document.new(io: StringIO.new(io.string))
      content = doc.resolve(doc.pages.first.value[:Contents]).stream
      expected_x = template.column_x(0) + template.resolved_column_width +
                   (template.column_gap / 2.0)
      segments = content.scan(/([\d.]+)\s+([\d.]+)\s+m\s+([\d.]+)\s+([\d.]+)\s+l/s)
      pairs = segments.map { |m| [m[0].to_f, m[2].to_f] }
      verticals = pairs.select { |x1, x2| (x1 - x2).abs < 0.01 }
      expect(verticals.map(&:first).any? { |x| (x - expected_x).abs < 0.5 }).to be(true)
    end
  end
end
