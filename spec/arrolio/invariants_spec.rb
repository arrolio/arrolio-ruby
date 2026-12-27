# frozen_string_literal: true

require 'spec_helper'
require 'json'

RSpec.describe Arrolio::Invariants do
  fixtures = File.expand_path('../fixtures', __dir__)
  golden = JSON.parse(File.read(File.join(fixtures, 'golden', 'layout.json')))
  flavor_dir = File.join(fixtures, 'flavors', 'sample')

  let(:sample_xml) do
    <<~XML
      <?xml version="1.0" encoding="UTF-8"?>
      <metanorma xmlns="https://www.metanorma.org/ns/standoc" type="presentation">
        <bibdata type="standard">
          <title language="en" type="main">Invariants</title>
          <docidentifier>T 1</docidentifier><edition>1</edition>
        </bibdata>
        <sections>
          <clause id="c1">
            <fmt-title depth="1">
              <span class="fmt-caption-label"><semx element="autonum">1</semx></span>
              <span class="fmt-caption-delim"><tab/></span>
              <semx element="title">Introduction</semx>
            </fmt-title>
            <p>Hello, world. <b>Bold</b> and <i>italic</i> and <tt>monospace</tt> inline runs in one paragraph.</p>
          </clause>
        </sections>
      </metanorma>
    XML
  end

  def page_regions(*regions, id: 'pg1', number: 1,
                   media_box: { 'x' => 0.0, 'y' => 0.0, 'width' => 200.0, 'height' => 200.0 })
    { 'id' => id, 'number' => number, 'media_box' => media_box, 'regions' => regions }
  end

  def region_items(*items, rect: { 'x' => 10.0, 'y' => 10.0, 'width' => 180.0, 'height' => 180.0 }, name: 'body')
    { 'name' => name, 'rect' => rect, 'items' => items }
  end

  def text_block(id: 'b0', rect: { 'x' => 10.0, 'y' => 10.0, 'width' => 180.0, 'height' => 20.0 }, lines: [])
    { 'type' => 'text_block', 'id' => id, 'rect' => rect, 'lines' => lines }
  end

  def text_line(id: 'l0', x: 10.0, y: 20.0, width: 100.0, runs: [text_run])
    { 'id' => id, 'baseline' => { 'x' => x, 'y' => y }, 'size' => { 'width' => width, 'height' => 10.0 },
      'items' => runs }
  end

  def text_run(id: 'r0', offsets: [], advances: [5.0, 5.0])
    { 'type' => 'text_run', 'id' => id, 'font' => 'Times-Roman', 'size' => 10.0, 'text' => 'hi',
      'advances' => advances, 'offsets' => offsets }
  end

  def layout_of(*pages)
    { 'schema' => 'arrolio.psm', 'pages' => pages }
  end

  it 'passes the committed golden except for the tracked mixed-font line width issue' do
    expect(described_class.check(golden, except: :runs_inside_line)).to be_empty

    violations = described_class.check(golden)
    expect(violations.map(&:rule)).to all(eq(:runs_inside_line))
    expect(violations.map(&:id)).to contain_exactly('pg1-body-b2-l0-r5', 'pg1-body-b2-l0-r6')
  end

  it 'passes a live pipeline render' do
    psm = Arrolio::ConfigDrivenPipeline.layout_psm(sample_xml, flavor_dir: flavor_dir)
    expect(described_class.check(psm, except: :runs_inside_line)).to be_empty
  end

  it 'accepts the layout.json Hash and the typed LayoutDocument alike' do
    psm = Arrolio::ConfigDrivenPipeline.layout_psm(sample_xml, flavor_dir: flavor_dir)
    from_model = described_class.check(psm, except: :runs_inside_line)
    from_hash = described_class.check(Arrolio::Psm::Serializer.to_h(psm), except: :runs_inside_line)
    expect(from_hash).to eq(from_model)
  end

  it 'flags a non-positive media box and non-sequential page numbers' do
    bad = layout_of(page_regions(media_box: { 'x' => 0.0, 'y' => 0.0, 'width' => 0.0, 'height' => 100.0 }),
                    page_regions(id: 'pg2', number: 5))
    expect(described_class.check(bad).map(&:rule)).to include(:page_geometry, :sequential_pages)
  end

  it 'flags duplicate node ids across the document' do
    first = text_block(id: 'dup', lines: [text_line])
    second = text_block(id: 'dup', rect: { 'x' => 10.0, 'y' => 40.0, 'width' => 180.0, 'height' => 20.0 })
    bad = layout_of(page_regions(region_items(first, second)))
    violations = described_class.check(bad).select { |violation| violation.rule == :unique_ids }
    expect(violations.map(&:id)).to eq(['dup'])
  end

  it 'flags a region or an item outside its container' do
    outside = text_block(id: 'b-out', rect: { 'x' => 180.0, 'y' => 10.0, 'width' => 50.0, 'height' => 10.0 })
    body = { 'x' => 10.0, 'y' => 10.0, 'width' => 180.0, 'height' => 180.0 }
    wide = { 'x' => 150.0, 'y' => 10.0, 'width' => 100.0, 'height' => 10.0 }
    bad = layout_of(page_regions(region_items(outside, rect: body), region_items(rect: wide, name: 'margin')))
    rules = described_class.check(bad).map(&:rule)
    expect(rules).to include(:item_inside_region, :region_inside_page, :item_inside_page)
  end

  it 'flags a line leaving its block and runs leaving their line' do
    line = text_line(x: 10.0, y: 80.0, width: 50.0,
                     runs: [text_run(offsets: [{ 'x' => 45.0, 'y' => 0.0 }], advances: [5.0, 5.0])])
    bad = layout_of(page_regions(region_items(text_block(lines: [line]))))
    rules = described_class.check(bad).map(&:rule)
    expect(rules).to include(:line_inside_block, :runs_inside_line)
  end

  it 'flags overlapping sibling items and a group child outside its group' do
    first = text_block(id: 'b0')
    second = text_block(id: 'b1', rect: { 'x' => 15.0, 'y' => 15.0, 'width' => 180.0, 'height' => 20.0 })
    group_rect = { 'x' => 10.0, 'y' => 60.0, 'width' => 100.0, 'height' => 100.0 }
    child_rect = { 'x' => 50.0, 'y' => 60.0, 'width' => 100.0, 'height' => 10.0 }
    group = { 'type' => 'group', 'id' => 'g0', 'rect' => group_rect,
              'children' => [text_block(id: 'child', rect: child_rect)] }
    bad = layout_of(page_regions(region_items(first, second, group)))
    rules = described_class.check(bad).map(&:rule)
    expect(rules).to include(:no_overlapping_items, :children_inside_group)
  end

  it 'raises InvariantError from check! with the violations attached' do
    bad = layout_of(page_regions(media_box: { 'width' => 0.0, 'height' => 0.0 }))
    expect { described_class.check!(bad) }.to raise_error(described_class::InvariantError) do |error|
      expect(error.violations.map(&:rule)).to include(:page_geometry)
      expect(error.message).to include('page_geometry')
    end
    expect(described_class.check!(golden, except: :runs_inside_line)).to be_empty
  end

  it 'rejects an input that is neither a layout Hash nor a LayoutDocument' do
    expect { described_class.check('not a layout') }.to raise_error(TypeError)
  end
end
