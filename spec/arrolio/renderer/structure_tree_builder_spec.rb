# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Arrolio::Renderer::StructureTreeBuilder do
  let(:document) { Eikogram::Pdf::Document.new }
  let(:builder) { described_class.new(document) }

  describe '#record' do
    it 'records a structure entry' do
      builder.record(type: :heading, page_number: 1, text: 'Introduction')
      expect(builder.count).to eq(1)
    end

    it 'assigns sequential MCIDs within each page' do
      builder.record(type: :heading, page_number: 1)
      builder.record(type: :paragraph, page_number: 1)
      builder.record(type: :figure, page_number: 2)
      expect(builder.entries.map(&:mcid)).to eq([0, 1, 0])
    end

    it 'maps type to PDF structure type' do
      builder.record(type: :heading1, page_number: 1)
      expect(builder.entries.first.type).to eq(:H1)
    end

    it 'defaults unknown types to :P' do
      builder.record(type: :unknown, page_number: 1)
      expect(builder.entries.first.type).to eq(:P)
    end
  end

  describe '#build' do
    it 'returns nil when no entries' do
      expect(builder.build).to be_nil
    end

    it 'attaches StructTreeRoot to catalog' do
      builder.record(type: :paragraph, page_number: 1)
      builder.build
      expect(document.catalog.value[:StructTreeRoot]).not_to be_nil
    end

    it 'attaches the PDF/UA-2 catalog entries' do
      builder.record(type: :paragraph, page_number: 1)
      builder.build(lang: 'de-CH')
      catalog = document.catalog.value
      expect(catalog[:MarkInfo]).to eq({ Marked: true })
      expect(catalog[:Lang]).to eq('de-CH')
      expect(catalog[:ViewerPreferences]).to eq({ DisplayDocTitle: true })
    end

    it 'defaults the catalog language to en' do
      builder.record(type: :paragraph, page_number: 1)
      builder.build
      expect(document.catalog.value[:Lang]).to eq('en')
    end

    it 'raises the PDF version to 2.0 for the PDF 2.0 structure namespace' do
      builder.record(type: :paragraph, page_number: 1)
      builder.build
      expect(document.version).to eq('2.0')
    end
  end

  describe '#build structure hierarchy' do
    let!(:page_one) { document.pages.add(media_box: [0, 0, 595.28, 841.89]) }
    let!(:page_two) { document.pages.add(media_box: [0, 0, 595.28, 841.89]) }

    it 'roots the tree under a Document element in the PDF 2.0 namespace' do
      builder.record(type: :paragraph, page_number: 1)
      root = builder.build
      document_elem = document.resolve(root.value[:K])
      expect(document_elem.value[:Type]).to eq(:StructElem)
      expect(document_elem.value[:S]).to eq(:Document)
      namespace = document.resolve(document_elem.value[:NS])
      expect(namespace.value[:NS]).to eq('http://iso.org/pdf2/ssn')
    end

    it 'creates one StructElem per page block parented to the Document element' do
      heading = builder.record(type: :heading1, page_number: 1)
      paragraph = builder.record(type: :paragraph, page_number: 2)
      root = builder.build
      document_elem = document.resolve(root.value[:K])
      kids = document_elem.value[:K].map { |ref| document.resolve(ref) }
      expect(kids.map { |kid| kid.value[:S] }).to eq([:H1, :P])
      expect(kids.map { |kid| kid.value[:K] }).to eq([heading.mcid, paragraph.mcid])
      expect(kids.map { |kid| kid.value[:Pg] }).to eq([page_one.ref, page_two.ref])
      expect(kids.map { |kid| kid.value[:P] }).to eq([document_elem.ref, document_elem.ref])
    end

    it 'maps Footnote to the PDF 2.0 FENote type' do
      builder.record(type: :footnote, page_number: 1)
      root = builder.build
      document_elem = document.resolve(root.value[:K])
      elem = document.resolve(document_elem.value[:K].first)
      expect(elem.value[:S]).to eq(:FENote)
    end

    it 'keeps legacy types in the default namespace' do
      builder.record(type: :quote, page_number: 1)
      root = builder.build
      document_elem = document.resolve(root.value[:K])
      elem = document.resolve(document_elem.value[:K].first)
      expect(elem.value[:S]).to eq(:BlockQuote)
      expect(elem.value[:NS]).to be_nil
    end

    it 'records /Alt on Figure elements, empty when no description is given' do
      builder.record(type: :figure, page_number: 1, alt: 'A diagram')
      builder.record(type: :figure, page_number: 2)
      root = builder.build
      document_elem = document.resolve(root.value[:K])
      alts = document_elem.value[:K].map { |ref| document.resolve(ref).value[:Alt] }
      expect(alts).to eq(['A diagram', ''])
    end

    it 'writes the ParentTree indexed by MCID and marks each page with StructParents' do
      builder.record(type: :paragraph, page_number: 1)
      builder.record(type: :paragraph, page_number: 2)
      root = builder.build
      document_elem = document.resolve(root.value[:K])
      elem_refs = document_elem.value[:K]
      parent_tree = document.resolve(root.value[:ParentTree])
      nums = parent_tree.value[:Nums]
      expect(nums).to eq([0, [elem_refs[0]], 1, [elem_refs[1]]])
      expect(root.value[:ParentTreeNextKey]).to eq(2)
      expect(page_one.value[:StructParents]).to eq(0)
      expect(page_two.value[:StructParents]).to eq(1)
    end

    it 'exposes structure element refs by anchor id and page' do
      entry = builder.record(type: :heading1, page_number: 2, id: 'c2')
      root = builder.build
      document_elem = document.resolve(root.value[:K])
      elem_ref = document_elem.value[:K].first
      expect(builder.struct_element_ref('c2')).to eq(elem_ref)
      expect(builder.first_element_ref_for_page(2)).to eq(elem_ref)
      expect(builder.first_element_ref_for_page(1)).to be_nil
      expect(builder.document_element_ref).to eq(document_elem.ref)
      expect(builder.entries.first).to eq(entry)
    end

    it 'attaches annotation OBJR children and parent-tree keys' do
      entry = builder.record(type: :paragraph, page_number: 1)
      key = builder.next_struct_parent_key
      annot = document.add({ Type: :Annot, Subtype: :Link })
      builder.attach_annotation(entry, annot_ref: annot.ref,
                                       page_ref: page_one.ref, key: key)
      root = builder.build
      expect(key).to eq(2)
      document_elem = document.resolve(root.value[:K])
      elem = document.resolve(document_elem.value[:K].first)
      objr = elem.value[:K].last
      expect(elem.value[:K].first).to eq(entry.mcid)
      expect(objr[:Type]).to eq(:OBJR)
      expect(objr[:Obj]).to eq(annot.ref)
      parent_tree = document.resolve(root.value[:ParentTree])
      expect(parent_tree.value[:Nums].last(2)).to eq([key, elem.ref])
      expect(root.value[:ParentTreeNextKey]).to eq(3)
    end
  end

  describe '#empty?' do
    it 'is true initially' do
      expect(builder).to be_empty
    end

    it 'is false after recording' do
      builder.record(type: :paragraph, page_number: 1)
      expect(builder).not_to be_empty
    end
  end
end
