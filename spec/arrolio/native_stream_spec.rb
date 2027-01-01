# frozen_string_literal: true

require 'spec_helper'
require 'digest'
require 'json'

RSpec.describe 'Arrolio::Native streaming layout' do
  let(:root) { File.expand_path('../..', __dir__) }
  let(:fixture_dir) { File.join(root, 'spec/fixtures/stream') }
  let(:flavor_dir) { File.join(fixture_dir, 'flavor') }
  let(:events) { File.read(File.join(fixture_dir, 'events.jsonl')) }
  let(:golden_events) { File.read(File.join(fixture_dir, 'golden/page_events.jsonl')) }
  let(:manifest) { JSON.parse(File.read(File.join(fixture_dir, 'golden/manifest.json'))) }

  before do
    skip 'native extension unavailable' unless Arrolio::Native.available?
  end

  it 'runs the layout_stream v1 protocol matching the Rust golden corpus' do
    events_out = Arrolio::Native.layout_stream_events(events, flavor_dir)
    expect(events_out).to eq(golden_events)

    flavor = Arrolio::Native::Flavor.load(flavor_dir)
    expect(Arrolio::Native.layout_stream_events(events, flavor)).to eq(golden_events)

    pdf = Arrolio::Native.layout_stream_pdf(events, flavor_dir)
    expect(pdf.b).to start_with('%PDF-')
    expect(Digest::SHA256.hexdigest(pdf)).to eq(manifest['pdf_sha256'])
  end

  it 'raises a typed native error for malformed stream events' do
    expect do
      Arrolio::Native.layout_stream_events('not json', flavor_dir)
    end.to raise_error(RuntimeError, /stream/)
  end
end
