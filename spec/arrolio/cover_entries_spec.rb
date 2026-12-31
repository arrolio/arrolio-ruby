# frozen_string_literal: true

require 'spec_helper'
require 'stringio'

RSpec.describe Arrolio::GenericFlowBuilder do
  let(:layout_spec) do
    Arrolio::LayoutSpec::Loader.load(
      File.expand_path('../fixtures/flavors/sample/layout_spec.yml', __dir__)
    )
  end
  let(:sample_flavor_dir) { File.expand_path('../fixtures/flavors/sample', __dir__) }
  let(:sample_resolver) { Arrolio::AssetResolver.new(base_dirs: [sample_flavor_dir]) }

  def document_with(metadata: {}, cover: {})
    Arrolio::Content::Document.new(
      metadata: metadata, cover: cover,
      sections: [], preface: [], bibliography: []
    )
  end

  def build(entries, document, asset_resolver: nil)
    rules = {
      'page_sequences' => [{ 'role' => 'cover', 'build_content' => 'cover_content' }],
      'cover_content' => entries
    }
    described_class.new(layout_spec: layout_spec, rules: rules,
                        asset_resolver: asset_resolver).build(document)
  end

  def mm(value)
    value * 72.0 / 25.4
  end

  it 'builds a positioned text entry from absolute coordinates and entry alignment' do
    document = document_with(metadata: { docidentifier: 'X 1' }, cover: { docidentifier: 'X 1' })
    flowables = build([{
      'type' => 'text', 'source' => '{{docidentifier}}', 'style' => 'cover_title',
      'top' => '10mm', 'left' => '75mm', 'width' => '119mm', 'align' => 'right'
    }], document)
    block = flowables.grep(Arrolio::Flowables::PositionedBlock).first
    expect(block.top).to be_within(0.01).of(mm(10))
    expect(block.left).to be_within(0.01).of(mm(75))
    expect(block.width).to be_within(0.01).of(mm(119))
    child = block.children.first
    expect(child).to be_a(Arrolio::Flowables::TextFlowable)
    expect(child.runs.map(&:text)).to eq(['X 1'])
    expect(child.style.align).to eq(:right)
  end

  it 'keeps the style alignment when the entry does not set align' do
    document = document_with(metadata: { docidentifier: 'X 1' }, cover: { docidentifier: 'X 1' })
    flowables = build([{
      'type' => 'text', 'source' => '{{docidentifier}}', 'style' => 'cover_title',
      'top' => 100, 'left' => 50, 'width' => 200
    }], document)
    block = flowables.grep(Arrolio::Flowables::PositionedBlock).first
    expect(block.children.first.style.align).to eq(:center)
  end

  it 'builds a rotated text entry wrapped in a positioned block' do
    document = document_with(metadata: { docidentifier: 'X 1' }, cover: { docidentifier: 'X 1' })
    flowables = build([{
      'type' => 'rotated_text', 'source' => '{{docidentifier}} Edition',
      'style' => 'cover_title', 'angle' => 90, 'top' => 700, 'left' => 40
    }], document)
    block = flowables.grep(Arrolio::Flowables::PositionedBlock).first
    expect(block.top).to eq(700.0)
    expect(block.left).to eq(40.0)
    rotated = block.children.first
    expect(rotated).to be_a(Arrolio::Flowables::RotatedText)
    expect(rotated.text).to eq('X 1 Edition')
    expect(rotated.angle).to eq(90.0)
  end

  it 'builds a rule entry with unit-converted geometry' do
    flowables = build([{
      'type' => 'rule', 'top' => '92mm', 'left' => '75mm', 'width' => '119mm',
      'stroke_width' => 1, 'stroke_color' => 'black'
    }], document_with)
    rule = flowables.grep(Arrolio::Flowables::Rule).first
    expect(rule.top).to be_within(0.01).of(mm(92))
    expect(rule.left).to be_within(0.01).of(mm(75))
    expect(rule.width).to be_within(0.01).of(mm(119))
    expect(rule.stroke_width).to eq(1.0)
  end

  it 'evaluates _present conditions against metadata or cover fields' do
    entry = {
      'type' => 'text', 'source' => '{{title_main_fr}}', 'style' => 'cover_title',
      'when' => 'title_main_fr_present'
    }
    with_field = document_with(metadata: { title_main_fr: 'Cellules de pesée' })
    without_field = document_with(metadata: { docidentifier: 'X' })
    texts = build([entry], with_field).grep(Arrolio::Flowables::TextFlowable)
    expect(texts.map { |t| t.runs.map(&:text).join }).to eq(['Cellules de pesée'])
    expect(build([entry], without_field).grep(Arrolio::Flowables::TextFlowable).length).to eq(0)
    cover_field = document_with(cover: { title_main_fr: 'Cellules de pesée' })
    expect(build([entry], cover_field).grep(Arrolio::Flowables::TextFlowable).length).to eq(1)
  end

  it 'builds an absolutely positioned image entry resolved through the asset resolver' do
    flowables = build([{
      'type' => 'image', 'source' => 'assets/sample-logo.png',
      'top' => '100mm', 'left' => '73mm', 'width' => '59mm', 'height' => '51mm',
      'alt' => 'Sample logo'
    }], document_with, asset_resolver: sample_resolver)
    image = flowables.grep(Arrolio::Flowables::PositionedImage).first
    expect(image).not_to be_nil
    expect(image.src).to eq(File.join(sample_flavor_dir, 'assets/sample-logo.png'))
    expect(image.top).to be_within(0.01).of(mm(100))
    expect(image.left).to be_within(0.01).of(mm(73))
    expect(image.width).to be_within(0.01).of(mm(59))
    expect(image.height_value).to be_within(0.01).of(mm(51))
    expect(image.alt).to eq('Sample logo')
  end

  it 'emits a positioned image as a PlacedBox.image at the exact page geometry' do
    flowables = build([{
      'type' => 'image', 'source' => 'assets/sample-logo.png',
      'top' => 100, 'left' => 50, 'width' => 120, 'height' => 80
    }], document_with, asset_resolver: sample_resolver)
    image = flowables.grep(Arrolio::Flowables::PositionedImage).first
    context = Arrolio::FlowContext.new(layout_spec: layout_spec)
    page_height = layout_spec.page_template_for(1).height
    boxes, consumed = image.emit(0, 0, 400, context)
    expect(consumed).to eq(0.0)
    box = boxes.first
    expect(box.kind).to eq(:image)
    expect(box.x).to eq(50.0)
    expect(box.y).to be_within(0.001).of(page_height - 100 - 80)
    expect(box.width).to eq(120.0)
    expect(box.height).to eq(80.0)
    expect(box.data[:image_ref]).to eq(File.join(sample_flavor_dir, 'assets/sample-logo.png'))
  end

  it 'builds a flow image entry using the SVG natural dimensions and entry width' do
    flowables = build([{
      'type' => 'image', 'source' => 'assets/sample-logo.svg', 'width' => '80mm'
    }], document_with, asset_resolver: sample_resolver)
    image = flowables.grep(Arrolio::Flowables::ImageFlowable).first
    expect(image).not_to be_nil
    expect(image.src).to eq(File.join(sample_flavor_dir, 'assets/sample-logo.svg'))
    expect(image.natural_width).to be_within(0.01).of(300.0)
    expect(image.natural_height).to be_within(0.01).of(150.0)
    expect(image.display_width).to be_within(0.01).of(mm(80))
  end

  it 'raises a typed error when a positioned image entry lacks a source or dimensions' do
    expect do
      build([{ 'type' => 'image', 'top' => 10, 'left' => 10, 'width' => 10, 'height' => 10 }],
            document_with)
    end.to raise_error(Arrolio::LayoutSpecError, /source/)
    expect do
      build([{ 'type' => 'image', 'source' => 'assets/sample-logo.png', 'top' => 10, 'left' => 10 }],
            document_with, asset_resolver: sample_resolver)
    end.to raise_error(Arrolio::LayoutSpecError, /requires width/)
  end

  it 'renders a positioned cover image into the PDF page' do
    flowables = build([{
      'type' => 'image', 'source' => 'assets/sample-logo.png',
      'top' => 100, 'left' => 50, 'width' => 120, 'height' => 80
    }], document_with, asset_resolver: sample_resolver)
    pages = Arrolio::Engine::Paged.new(layout_spec: layout_spec, flowables: flowables).layout
    io = StringIO.new
    Arrolio::Renderer::Pdf.new.render(pages, io: io, layout_spec: layout_spec)
    document = Eikogram::Pdf::Document.new(io: StringIO.new(io.string))
    expect(document.pages.count).to eq(1)
    expect(document.pages.first.decoded_content).to include('Do')
    images = Eikogram::Pdf::Task::ExtractImages.call(document)
    expect(images.length).to eq(1)
    decoded = images.first.stream.decoded_stream
    expect(decoded.bytesize).to eq(4 * 2 * 3)
    expect(decoded.byteslice(0, 3).bytes).to eq([0, 73, 150])
  end
end
