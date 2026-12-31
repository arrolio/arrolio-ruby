# frozen_string_literal: true

require 'spec_helper'
require 'stringio'
require 'yaml'

RSpec.describe 'OIML cover visual layout' do
  let(:flavor_dir) { File.expand_path('../../flavors/oiml', __dir__) }
  let(:layout_spec) do
    Arrolio::LayoutSpec::Loader.load(File.join(flavor_dir, 'layout_spec.yml'))
  end
  let(:flow_rules) do
    YAML.safe_load_file(File.join(flavor_dir, 'flow_rules.yml'), aliases: true)
  end
  let(:resolver) { Arrolio::AssetResolver.new(base_dirs: [flavor_dir]) }
  let(:document) do
    Arrolio::Content::Document.new(
      metadata: { docidentifier: 'OIML R 60-1' },
      cover: { docidentifier: 'OIML R 60-1' },
      sections: [], preface: [], bibliography: []
    )
  end

  def build_cover
    Arrolio::GenericFlowBuilder.new(
      layout_spec: layout_spec, rules: flow_rules, asset_resolver: resolver
    ).build(document)
  end

  def mm(value)
    value * 72.0 / 25.4
  end

  it 'resolves the shipped OIML logo asset at the reference cover geometry' do
    flowables = build_cover
    image = flowables.grep(Arrolio::Flowables::PositionedImage).first
    expect(image).not_to be_nil
    expected = File.join(flavor_dir, 'assets/oiml-logo.svg')
    expect(File.exist?(expected)).to be(true)
    expect(image.src).to eq(expected)
    expect(image.top).to be_within(0.01).of(684.837)
    expect(image.left).to be_within(0.01).of(mm(73))
    expect(image.width).to be_within(0.01).of(mm(59))
    expect(image.height_value).to be_within(0.01).of(mm(51.625))
    expect(image.alt).to eq('OIML logo')
  end

  it 'places the title rules and organisation separator at the reference positions' do
    rules = build_cover.grep(Arrolio::Flowables::Rule)
    expect(rules.map(&:top)).to include(a_value_within(0.01).of(260.286),
                                        a_value_within(0.01).of(488.057),
                                        a_value_within(0.01).of(728.441))
    separator = rules.find { |rule| (rule.top - 728.441).abs < 0.01 }
    expect(separator.left).to be_within(0.01).of(mm(132))
    expect(separator.width).to be_within(0.01).of(mm(62))
    expect(separator.stroke_width).to eq(0.5)
  end

  it 'renders the cover page with the logo image included' do
    skip 'rsvg-convert (librsvg) is not available' unless system('which rsvg-convert > /dev/null 2>&1')

    flowables = build_cover
    pages = Arrolio::Engine::Paged.new(layout_spec: layout_spec,
                                       flowables: flowables).layout
    io = StringIO.new
    Arrolio::Renderer::Pdf.new.render(pages, io: io, layout_spec: layout_spec)
    reopened = Eikogram::Pdf::Document.new(io: StringIO.new(io.string))
    expect(reopened.pages.count).to eq(pages.length)
    expect(reopened.pages.first.decoded_content).to include('Do')
    logo = Eikogram::Pdf::Task::ExtractImages.call(reopened).find do |image|
      image.width == 400 && image.height == 350
    end
    expect(logo).not_to be_nil
    decoded = logo.stream.decoded_stream
    expect(decoded.bytesize).to eq(400 * 350 * 3)
    expect(decoded).to include("\x00\x49\x96".b)
    expect(decoded).to include("\x1D\x1D\x1B".b)
  end
end
