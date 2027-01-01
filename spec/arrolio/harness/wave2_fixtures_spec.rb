# frozen_string_literal: true

require 'spec_helper'
require 'digest'
require 'json'

# Wave-2 fixture corpus (arrolio-ruby#279): FOP vertical/CJK fixtures and a
# DesignCraft-style threaded IDML story, pinned by SHA-256 manifest and
# deterministic compile/import goldens. No Java runtime is required.
RSpec.describe 'wave-2 fixture corpus' do
  root = File.expand_path('../../..', __dir__)
  manifest_path = File.join(root, 'spec/fixtures/wave2_manifest.json')
  manifest = JSON.parse(File.read(manifest_path))

  def fo_root(xml)
    start = xml.index('<fo:root')
    finish = xml.index('</fo:root>') + '</fo:root>'.length
    xml[start...finish]
  end

  def fo_summary(xml)
    result = Arrolio::Frontend::Fo.compile(xml)
    spec = result.layout_spec
    {
      'default_page_template' => spec.default_page_template.to_s,
      'page_templates' => spec.page_templates.keys.map(&:to_s).sort,
      'flowables' => result.flowables.map { |flowable| flowable.class.name },
      'diagnostics' => result.diagnostics.map do |diagnostic|
        { 'code' => diagnostic.code, 'message' => diagnostic.message }
      end
    }
  end

  def idml_summary(bytes)
    result = Arrolio::Frontend::Idml.import(bytes)
    {
      'pages' => result.pages.length,
      'frames' => result.frames.map do |frame|
        {
          'id' => frame.id,
          'story_id' => frame.story_id,
          'previous_frame' => frame.previous_frame,
          'next_frame' => frame.next_frame,
          'bounds' => frame.bounds
        }
      end,
      'diagnostics' => result.diagnostics.map(&:code),
      'footnotes' => result.document.footnotes.map(&:id),
      'paragraph_count' => result.document.sections.sum do |section|
        section.children.count { |child| child.is_a?(Arrolio::Content::Paragraph) }
      end
    }
  end

  def golden_or_update(relative_path, actual)
    path = File.join(File.expand_path('../../..', __dir__), relative_path)
    if ENV['ARROLIO_UPDATE_WAVE2_GOLDEN'] == '1'
      File.write(path, "#{JSON.pretty_generate(actual)}\n")
    end
    expect(JSON.parse(File.read(path))).to eq(JSON.parse(JSON.generate(actual)))
  end

  it 'pins every fixture to its SHA-256 digest' do
    expect(manifest['schema']).to eq('arrolio.wave2-fixtures')
    expect(manifest['files']).not_to be_empty
    manifest['files'].each do |relative_path, entry|
      path = File.join(File.expand_path('../../..', __dir__), relative_path)
      expect(File).to exist(path), "missing fixture #{relative_path}"
      bytes = File.binread(path)
      expect(bytes.bytesize).to eq(entry['bytes']), "size mismatch for #{relative_path}"
      expect(Digest::SHA256.hexdigest(bytes)).to eq(entry['sha256']), "digest mismatch for #{relative_path}"
      expect(entry['source']).not_to be_empty
    end
  end

  it 'compiles FOP vertical/CJK fixtures deterministically with typed diagnostics' do
    summaries = {
      'page-number_japanese_issue7.xml' => fo_summary(
        fo_root(File.read(File.join(root, 'spec/fixtures/fop/page-number_japanese_issue7.xml')))
      ),
      'PDFVert.fo' => fo_summary(File.read(File.join(root, 'spec/fixtures/fop/PDFVert.fo'))),
      'vertical_writing.fo' => fo_summary(File.read(File.join(root, 'spec/fixtures/fop/vertical_writing.fo')))
    }
    summaries.each_value do |summary|
      expect(summary['flowables']).not_to be_empty
      summary['diagnostics'].each do |diagnostic|
        expect(diagnostic['code']).to start_with('ARO-FO-')
        expect(diagnostic['message']).not_to be_empty
      end
    end
    first = fo_summary(fo_root(File.read(File.join(root, 'spec/fixtures/fop/page-number_japanese_issue7.xml'))))
    expect(first).to eq(summaries['page-number_japanese_issue7.xml'])
    golden_or_update('spec/fixtures/golden/wave2_fop_compile.json', summaries)
  end

  it 'imports the DesignCraft-style threaded IDML story deterministically' do
    path = File.join(root, 'spec/fixtures/idml/designcraft_threaded_story.idml')
    bytes = File.binread(path)
    summary = idml_summary(bytes)
    expect(summary['diagnostics']).to eq([])
    expect(summary['pages']).to eq(2)
    expect(summary['frames'].map { |frame| frame['id'] }).to eq(['frame1', 'frame2'])
    expect(summary['frames'].first['next_frame']).to eq('frame2')
    expect(summary['frames'].last['previous_frame']).to eq('frame1')
    expect(summary['footnotes']).to eq(['fn1'])
    expect(idml_summary(bytes)).to eq(summary)
    golden_or_update('spec/fixtures/golden/wave2_idml_story.json', summary)
  end
end
