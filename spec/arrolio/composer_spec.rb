# frozen_string_literal: true

require 'spec_helper'
require 'stringio'
require 'tmpdir'
require 'base64'

RSpec.describe Arrolio::Composer do
  it 'composes a document to an IO with headings, paragraphs, table and list' do
    io = StringIO.new
    Arrolio.compose(io, preset: :technical_report, metadata: { title: 'Compose Test' }) do |doc|
      doc.page_size = :A4
      doc.margins = 25
      doc.heading 'Introduction', level: 1
      doc.text 'Hello, World!'
      doc.heading 'Details', level: 2
      doc.table(header: [['A', 'B']], body: [['1', '2'], ['3', '4']])
      doc.list(['alpha', 'beta'])
    end
    bytes = io.string
    expect(bytes.bytesize).to be > 0
    path = File.join(Dir.mktmpdir, 'compose.pdf')
    File.binwrite(path, bytes)
    skip 'pdftotext unavailable' unless Arrolio::Harness::TextExtractor.pdftotext_available?

    text = Arrolio::Harness::TextExtractor.new(path).pages.join("\n")
    expect(text).to include('Introduction')
    expect(text).to include('Hello, World!')
    expect(text).to include('Details')
    expect(text).to include('3')
    expect(text).to include('alpha')
    expect(text).to include('beta')
  end

  it 'writes to a path and flows long content across pages' do
    Dir.mktmpdir do |dir|
      path = File.join(dir, 'book.pdf')
      Arrolio.compose(path, preset: :book, metadata: { title: 'Book' }) do |doc|
        doc.heading 'Chapter One'
        120.times { |i| doc.text("Paragraph number #{i} with enough words to fill the measure and wrap onto lines.") }
      end
      expect(File.exist?(path)).to be(true)
      skip 'pdftotext unavailable' unless Arrolio::Harness::TextExtractor.pdftotext_available?

      pages = Arrolio::Harness::TextExtractor.new(path).pages
      expect(pages.length).to be >= 2
      expect(pages.first).to include('Chapter One')
    end
  end

  it 'supports rich paragraph blocks and explicit images' do
    png = Base64.decode64(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAFgwJ/' \
      'lQ5nAAAAAElFTkSuQmCC'
    )
    Dir.mktmpdir do |dir|
      image_path = File.join(dir, 'pixel.png')
      File.binwrite(image_path, png)
      io = StringIO.new
      Arrolio.compose(io, preset: :article) do |doc|
        doc.paragraph do |p|
          p.text 'Plain '
          p.strong 'bold'
          p.text ' and '
          p.em 'italic'
        end
        doc.image(image_path, width: 20, height: 20, alt: 'pixel')
      end
      expect(io.string.bytesize).to be > 0
    end
  end
end

RSpec.describe Arrolio::Style::Presets do
  it 'loads every built-in preset as a LayoutSpec' do
    described_class.available.each do |name|
      spec = described_class.load(name)
      expect(spec).to be_a(Arrolio::LayoutSpec)
      expect(spec.styles.names).to include(:body, :heading_1, :heading_2, :table)
    end
  end

  it 'deep-merges overrides and returns a fresh spec' do
    spec = described_class.load(:technical_report, overrides: {
                                  'styles' => { 'body' => { 'font_size' => 12 } }
                                })
    expect(spec.resolve_style(:body).font_size).to eq(12.0)
    expect(spec.resolve_style(:heading_1).font_size).to eq(16.0)
  end

  it 'rejects an unknown preset' do
    expect { described_class.load(:nope) }.to raise_error(Arrolio::LayoutSpecError, /unknown style preset/)
  end
end
