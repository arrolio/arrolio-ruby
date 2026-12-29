# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Arrolio::Renderer::LinkAnnotator do
  let(:document) { Eikogram::Pdf::Document.new }
  let(:annotator) { described_class.new(document) }

  describe '#record_link' do
    it 'stores the link for later flush' do
      annotator.record_link(x: 100, y: 200, width: 50, height: 12, uri: 'https://example.com')
      expect(annotator.pending_links.length).to eq(1)
    end

    it 'stores multiple links' do
      3.times do |i|
        annotator.record_link(x: i * 100, y: 200, width: 50, height: 12, uri: "https://ex#{i}.com")
      end
      expect(annotator.pending_links.length).to eq(3)
    end

    it 'stores an internal destination anchor' do
      annotator.record_link(x: 10, y: 20, width: 30, height: 12, dest: 'c2')
      expect(annotator.pending_links.first.dest).to eq('c2')
    end

    it 'rejects a link with both a uri and a destination' do
      expect do
        annotator.record_link(x: 10, y: 20, width: 30, height: 12,
                              uri: 'https://x.com', dest: 'c2')
      end.to raise_error(Arrolio::RenderError)
    end

    it 'rejects a link with neither a uri nor a destination' do
      expect do
        annotator.record_link(x: 10, y: 20, width: 30, height: 12)
      end.to raise_error(Arrolio::RenderError)
    end
  end

  describe '#flush' do
    let(:page) { document.pages.add }

    it 'does nothing when no links are pending' do
      annotator.flush(page)
      expect(page.value[:Annots]).to be_nil
    end

    it 'emits /Annots array when links are pending' do
      annotator.record_link(x: 10, y: 20, width: 30, height: 12, uri: 'https://x.com')
      annotator.flush(page)
      expect(page.value[:Annots]).to be_an(Array)
      expect(page.value[:Annots].length).to eq(1)
    end

    it 'clears pending links after flush' do
      annotator.record_link(x: 10, y: 20, width: 30, height: 12, uri: 'https://x.com')
      annotator.flush(page)
      expect(annotator.pending_links).to be_empty
    end

    it 'sets the structure tab order on pages with annotations' do
      annotator.record_link(x: 10, y: 20, width: 30, height: 12, uri: 'https://x.com')
      annotator.flush(page)
      expect(page.value[:Tabs]).to eq(:S)
    end
  end

  describe 'internal destinations' do
    let!(:source_page) { document.pages.add(media_box: [0, 0, 595.28, 841.89]) }
    let!(:target_page) { document.pages.add(media_box: [0, 0, 595.28, 841.89]) }

    it 'emits a /GoTo action targeting the anchor page' do
      annotator.record_link(x: 10, y: 20, width: 30, height: 12, dest: 'c2')
      annotator.flush(source_page, anchor_pages: { 'c2' => 2 })
      annot = document.resolve(source_page.value[:Annots].first)
      action = document.resolve(annot.value[:A])
      expect(annot.value[:Subtype]).to eq(:Link)
      expect(annot.value[:F]).to eq(4)
      expect(action.value[:S]).to eq(:GoTo)
      expect(action.value[:D]).to eq([target_page.ref, :Fit])
    end

    it 'drops an unresolved destination without emitting an annotation' do
      annotator.record_link(x: 10, y: 20, width: 30, height: 12, dest: 'missing')
      annotator.flush(source_page, anchor_pages: { 'c2' => 2 })
      expect(source_page.value[:Annots]).to be_nil
      expect(annotator.pending_links).to be_empty
    end

    it 'associates annotations with the enclosing structure element via OBJR' do
      builder = Arrolio::Renderer::StructureTreeBuilder.new(document)
      entry = builder.record(type: :paragraph, page_number: 1)
      annotator.record_link(x: 10, y: 20, width: 30, height: 12,
                            dest: 'c2', struct_entry: entry)
      annotator.flush(
        source_page, structure_tree: builder, anchor_pages: { 'c2' => 2 }
      )
      annot_ref = source_page.value[:Annots].first
      annot = document.resolve(annot_ref)
      expect(annot.value[:StructParent]).to eq(2)
      root = builder.build
      parent_tree = document.resolve(root.value[:ParentTree])
      expect(parent_tree.value[:Nums].last(2).first).to eq(2)
      document_elem = document.resolve(root.value[:K])
      elem = document.resolve(document_elem.value[:K].first)
      objr = elem.value[:K].last
      expect(objr[:Type]).to eq(:OBJR)
      expect(objr[:Obj]).to eq(annot_ref)
      expect(objr[:Pg]).to eq(source_page.ref)
    end
  end
end
