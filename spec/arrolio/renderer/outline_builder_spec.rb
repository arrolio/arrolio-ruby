# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Arrolio::Renderer::OutlineBuilder do
  let(:document) { Eikogram::Pdf::Document.new }
  let!(:page_one) { document.pages.add(media_box: [0, 0, 595.28, 841.89]) }
  let!(:page_two) { document.pages.add(media_box: [0, 0, 595.28, 841.89]) }
  let(:pages) { document.pages.to_a }
  let(:entries) do
    [
      { number: '1', title: 'Introduction', level: 1, page_number: 1, id: 'c1' },
      { number: '1.1', title: 'Scope', level: 2, page_number: 1, id: 'c1-1' },
      { number: '1.2', title: 'Terms', level: 2, page_number: 2, id: 'c1-2' },
      { number: '2', title: 'Second', level: 1, page_number: 2, id: 'c2' }
    ]
  end

  def build(entries: self.entries, structure: nil)
    described_class.new(document: document, entries: entries, pages: pages,
                        structure: structure).build
  end

  def resolve(ref)
    document.resolve(ref)
  end

  it 'returns nil without entries' do
    expect(build(entries: [])).to be_nil
  end

  it 'attaches the root /Outlines dictionary to the catalog' do
    root = build
    expect(document.catalog.value[:Outlines]).to eq(root.ref)
    expect(root.value[:Type]).to eq(:Outlines)
    expect(root.value[:Count]).to eq(4)
    expect(resolve(root.value[:First]).value[:Title]).to eq('1 Introduction')
    expect(resolve(root.value[:Last]).value[:Title]).to eq('2 Second')
  end

  it 'nests entries by heading level' do
    root = build
    intro = resolve(root.value[:First])
    second = resolve(intro.value[:Next])
    expect(intro.value[:Parent]).to eq(root.ref)
    expect(intro.value[:Count]).to eq(2)
    expect(resolve(intro.value[:First]).value[:Title]).to eq('1.1 Scope')
    expect(resolve(intro.value[:Last]).value[:Title]).to eq('1.2 Terms')
    expect(second.value[:Parent]).to eq(root.ref)
    expect(second.value[:Next]).to be_nil
    expect(second.value[:Prev]).to eq(intro.ref)
  end

  it 'links sibling children with /Prev and /Next and parents to their item' do
    root = build
    intro = resolve(root.value[:First])
    scope = resolve(intro.value[:First])
    terms = resolve(scope.value[:Next])
    expect(scope.value[:Parent]).to eq(intro.ref)
    expect(terms.value[:Parent]).to eq(intro.ref)
    expect(terms.value[:Prev]).to eq(scope.ref)
    expect(scope.value[:Prev]).to be_nil
    expect(terms.value[:Next]).to be_nil
  end

  it 'points each destination at its page top' do
    root = build
    intro = resolve(root.value[:First])
    expect(intro.value[:Dest]).to eq([page_one.ref, :XYZ, 0, 841.89, nil])
    second = resolve(resolve(intro.value[:Next]))
    expect(second.value[:Dest]).to eq([page_two.ref, :XYZ, 0, 841.89, nil])
  end

  it 'skips headings whose page does not exist' do
    root = build(entries: [
                   { number: '1', title: 'Intro', level: 1, page_number: 1 },
                   { number: '9', title: 'Missing', level: 1, page_number: 9 }
                 ])
    expect(root.value[:Count]).to eq(1)
    expect(resolve(root.value[:First]).value[:Title]).to eq('1 Intro')
  end

  describe 'structure destinations' do
    let(:structure) do
      builder = Arrolio::Renderer::StructureTreeBuilder.new(document)
      builder.record(type: :heading1, page_number: 1, id: 'c1')
      builder.record(type: :heading1, page_number: 2, id: 'c2')
      builder.build
      builder
    end

    it 'adds an /SD structure destination when the heading has a structure element' do
      root = build(structure: structure)
      intro = resolve(root.value[:First])
      dest = intro.value[:Dest]
      expect(dest[:D]).to eq([page_one.ref, :XYZ, 0, 841.89, nil])
      target = resolve(dest[:SD].first)
      expect(target.value[:S]).to eq(:H1)
      expect(dest[:SD].first).to eq(structure.struct_element_ref('c1'))
    end

    it 'falls back to the first element on the page' do
      root = build(structure: structure)
      intro = resolve(root.value[:First])
      scope = resolve(intro.value[:First])
      expect(scope.value[:Dest][:SD].first).to eq(structure.first_element_ref_for_page(1))
    end
  end
end
