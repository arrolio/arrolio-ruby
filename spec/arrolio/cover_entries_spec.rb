# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Arrolio::GenericFlowBuilder do
  let(:layout_spec) do
    Arrolio::LayoutSpec::Loader.load(
      File.expand_path('../fixtures/flavors/sample/layout_spec.yml', __dir__)
    )
  end

  def document_with(metadata: {}, cover: {})
    Arrolio::Content::Document.new(
      metadata: metadata, cover: cover,
      sections: [], preface: [], bibliography: []
    )
  end

  def build(entries, document)
    rules = {
      'page_sequences' => [{ 'role' => 'cover', 'build_content' => 'cover_content' }],
      'cover_content' => entries
    }
    described_class.new(layout_spec: layout_spec, rules: rules).build(document)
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
end
