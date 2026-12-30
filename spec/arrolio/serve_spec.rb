# frozen_string_literal: true

require 'spec_helper'
require 'json'
require 'net/http'
require 'tmpdir'

RSpec.describe Arrolio::Serve do
  fixtures = File.expand_path('../fixtures', __dir__)
  golden = JSON.parse(File.read(File.join(fixtures, 'golden', 'layout.json')))

  describe 'PageSvg' do
    it 'draws the page with its runs at their baselines and PSM ids' do
      svg = described_class::PageSvg.render(golden['pages'][0])
      expect(svg).to include('viewBox="0 0 595.276 841.89"')
      expect(svg).to include(%(data-psm-id="pg1-body-b0-l0-r0"))
      expect(svg).to include(%(x="50" y="63.328" font-size="16"))
      expect(svg).to include(%(textLength="87.12" lengthAdjust="spacingAndGlyphs"))
      expect(svg).to include('font-weight="bold"')
    end

    it 'positions later runs of a line through their offsets' do
      svg = described_class::PageSvg.render(golden['pages'][0])
      expect(svg).to include(%(x="103.163" y="91.563" font-size="11"))
    end

    it 'draws region, block and line overlay boxes linked to the PSM ids' do
      svg = described_class::PageSvg.render(golden['pages'][0])
      expect(svg).to include(%(class="overlay overlay-region" data-psm-id="pg1-body"))
      expect(svg).to include(%(class="overlay overlay-block" data-psm-id="pg1-body-b0"))
      expect(svg).to include(%(class="overlay overlay-line" data-psm-id="pg1-body-b0-l0"))
    end

    it 'can omit the overlay' do
      svg = described_class::PageSvg.render(golden['pages'][0], overlay: false)
      expect(svg).not_to include('overlay-region')
      expect(svg).to include('<text')
    end

    it 'draws vector paths and image placeholders' do
      svg = described_class::PageSvg.render(golden['pages'][2])
      expect(svg).to include(%(d="M60 321.89 L160 321.89 L160 341.89 L60 341.89 Z"))
      expect(svg).to include(%(href="/asset?src=assets/fig.png"))
    end

    it 'escapes text and attributes' do
      run = { 'type' => 'text_run', 'id' => 'r0', 'font' => 'Times-Roman', 'size' => 10,
              'text' => '<a & b>', 'advances' => [5, 5, 5, 5, 5] }
      line = { 'id' => 'l0', 'baseline' => { 'x' => 0, 'y' => 10 }, 'size' => { 'width' => 50, 'height' => 10 },
               'items' => [run] }
      block = { 'type' => 'text_block', 'id' => 'b0', 'rect' => { 'x' => 0, 'y' => 0, 'width' => 50, 'height' => 10 },
                'lines' => [line] }
      region = { 'name' => 'body', 'rect' => { 'x' => 0, 'y' => 0, 'width' => 100, 'height' => 100 },
                 'items' => [block] }
      page = { 'id' => 'pg"x', 'media_box' => { 'width' => 100, 'height' => 100 }, 'regions' => [region] }

      svg = described_class::PageSvg.render(page)
      expect(svg).to include('data-page="pg&quot;x"')
      expect(svg).to include('&lt;a &amp; b&gt;')
      expect(svg).not_to include('<a & b>')
    end
  end

  describe 'Server' do
    let(:flavor_dir) { File.join(fixtures, 'flavors', 'sample') }
    let(:xml) do
      <<~XML
        <?xml version="1.0" encoding="UTF-8"?>
        <metanorma xmlns="https://www.metanorma.org/ns/standoc" type="presentation">
          <bibdata type="standard">
            <title language="en" type="main">Serve test</title>
            <docidentifier>TEST 1</docidentifier>
            <edition>1</edition>
          </bibdata>
          <sections>
            <clause id="c1">
              <fmt-title depth="1">
                <span class="fmt-caption-label"><semx element="autonum">1</semx></span>
                <span class="fmt-caption-delim"><tab/></span>
                <semx element="title">Introduction</semx>
              </fmt-title>
              <p>Hello, world.</p>
            </clause>
          </sections>
        </metanorma>
      XML
    end
    let(:input) { File.join(dir, 'document.xml') }
    let(:dir) { Dir.mktmpdir('arrolio-serve') }
    let(:server) do
      described_class::Server.new(input: input, flavor_dir: flavor_dir, port: 0, poll: 0.05,
                                  logger: StringIO.new)
    end

    def get(path)
      Net::HTTP.start('127.0.0.1', server.port, read_timeout: 10) { |http| http.get(path) }
    end

    before do
      File.write(input, xml)
      server.start
    end

    after do
      server.stop
      FileUtils.remove_entry(dir)
    end

    it 'answers the health check and serves the viewer' do
      expect(server.port).to be_positive

      health = get('/health')
      expect(health.code).to eq('200')
      expect(health.body).to eq("ok\n")

      viewer = get('/')
      expect(viewer['Content-Type']).to include('text/html')
      expect(viewer.body).to include('<svg xmlns="http://www.w3.org/2000/svg"')
      expect(viewer.body).to include('data-psm-id=')
      expect(viewer.body).to include(%(href="/pdf"))
    end

    it 'serves the PDF and the PSM artifacts' do
      pdf = get('/pdf')
      expect(pdf['Content-Type']).to eq('application/pdf')
      expect(pdf.body).to start_with('%PDF-')

      layout = JSON.parse(get('/layout.json').body)
      expect(layout['schema']).to eq('arrolio.psm')
      expect(layout['pages']).not_to be_empty

      expect(get('/diagnostics.json').code).to eq('200')
      expect(get('/svg/1.svg').body).to include('<svg')
    end

    it 'answers 404 for unknown routes and pages' do
      expect(get('/svg/99.svg').code).to eq('404')
      expect(get('/nope').code).to eq('404')
    end

    it 'serves only assets inside the input and flavor directories' do
      expect(get('/asset?src=layout_spec.yml').code).to eq('200')
      expect(get('/asset?src=../../Gemfile').code).to eq('404')
      expect(get('/asset').code).to eq('404')
    end

    it 're-renders when the input changes and reports over SSE' do
      first = JSON.parse(get('/layout.json').body)
      events = []

      listener = Thread.new do
        socket = TCPSocket.new('127.0.0.1', server.port)
        socket.write("GET /events HTTP/1.1\r\nHost: localhost\r\n\r\n")
        loop do
          line = socket.gets
          break if line.nil?

          events << line.strip if line.start_with?('data:')
          break if events.size == 2
        end
        socket.close
      end

      sleep 0.2
      File.write(input, xml.sub('Hello, world.', 'Hello again, world. Changed for the watcher.'))
      changed = nil
      200.times do
        sleep 0.05
        changed = JSON.parse(get('/layout.json').body)
        break if changed != first
      end
      listener.join(5)

      expect(changed).not_to eq(first)
      expect(changed['pages']).not_to be_empty
      changes = events.map { |event| JSON.parse(event.delete_prefix('data: ')) }.reject(&:empty?)
      expect(changes.map { |event| event['pages'] }).to all(eq(changed['pages'].size))
    end

    it 'reports a failed render instead of crashing' do
      File.write(input, '<not-xml')
      sleep 0.5
      100.times do
        break if get('/pdf').code == '500'

        sleep 0.05
      end

      failed = get('/pdf')
      expect(failed.code).to eq('500')
      expect(failed.body).to include('Exception')
      expect(get('/').code).to eq('200')
      expect(get('/').body).to include('class="error"')
    end
  end
end
