# frozen_string_literal: true

require 'json'
require 'socket'
require 'stringio'
require 'uri'

module Arrolio
  module Serve
    # The live preview server behind exe/arrolio-serve:
    #
    #   Arrolio::Serve::Server.new(input: 'doc.xml', flavor_dir: 'flavor').start
    #   # http://127.0.0.1:7331/
    #
    # The document renders through the current Context's pipeline
    # (Arrolio::Context#pipeline_for, so the parsed flavor is cached across
    # re-renders). A watcher thread polls the input file and every file under
    # the flavor directory; a change re-renders and tells the viewer over SSE.
    #
    # Routes: `/` (viewer: SVG pages with an overlay whose boxes carry the
    # PSM node ids), `/pdf`, `/layout.json`, `/diagnostics.json`,
    # `/svg/<n>.svg`, `/asset?src=` (flavor/input images), `/events` (SSE),
    # `/health`.
    class Server
      DEFAULT_PORT = 7331
      HEARTBEAT_SECONDS = 15
      ASSET_TYPES = {
        '.png' => 'image/png', '.jpg' => 'image/jpeg', '.jpeg' => 'image/jpeg',
        '.gif' => 'image/gif', '.svg' => 'image/svg+xml', '.webp' => 'image/webp',
        '.bmp' => 'image/bmp', '.tif' => 'image/tiff', '.tiff' => 'image/tiff'
      }.freeze
      REASONS = { 200 => 'OK', 404 => 'Not Found', 405 => 'Method Not Allowed', 500 => 'Internal Server Error' }.freeze

      VIEWER_SCRIPT = <<~JS
        const layout = await fetch('/layout.json').then((response) => response.json());
        const nodes = new Map();
        (function index(node) {
          if (node && typeof node === 'object') {
            if (node.id) nodes.set(node.id, node);
            for (const value of Object.values(node)) index(value);
          }
        })(layout);
        const inspector = document.getElementById('inspector');
        document.addEventListener('click', (event) => {
          const target = event.target.closest('[data-psm-id]');
          if (!target) return;
          document.querySelectorAll('.selected').forEach((element) => element.classList.remove('selected'));
          target.classList.add('selected');
          inspector.textContent = JSON.stringify(nodes.get(target.dataset.psmId), null, 2);
        });
        document.getElementById('overlay').addEventListener('change', (event) => {
          document.body.classList.toggle('no-overlay', !event.target.checked);
        });
        document.getElementById('hide-text').addEventListener('change', (event) => {
          document.body.classList.toggle('no-text', event.target.checked);
        });
        new EventSource('/events').addEventListener('change', () => location.reload());
      JS

      Snapshot = Struct.new(:pdf, :layout, :layout_json, :rendered_at, :error)

      attr_reader :input, :flavor_dir, :bind, :port, :metadata

      def initialize(input:, flavor_dir:, bind: '127.0.0.1', port: DEFAULT_PORT,
                     poll: 0.5, metadata: {}, logger: $stderr)
        @input = File.expand_path(input)
        @flavor_dir = File.expand_path(flavor_dir)
        @bind = bind
        @port = Integer(port)
        @poll = Float(poll)
        @metadata = metadata
        @logger = logger
        @mutex = Mutex.new
        @clients = []
        @threads = []
        @running = false
        @tcp = nil
        @snapshot = Snapshot.new(nil, nil, nil, nil, nil)
        @asset_resolver = Arrolio::AssetResolver.from_input_path(@input, extra: [@flavor_dir])
        @fingerprint = fingerprint
      end

      # Binds the port, renders the document once and starts the watcher and
      # acceptor threads. +port+ reports the bound port (0 picks a free one).
      def start
        raise Arrolio::Error, 'arrolio serve: already started' if @running

        @tcp = TCPServer.new(@bind, @port)
        @port = @tcp.addr[1]
        @running = true
        render_document
        @threads << Thread.new { watch_loop }
        @threads << Thread.new { accept_loop }
        @logger.puts "arrolio serve: http://#{@bind}:#{@port}/ — #{@input} (flavor #{@flavor_dir})"
        self
      end

      def stop
        @running = false
        @tcp&.close
        @mutex.synchronize do
          @clients.each { |socket| socket.close unless socket.closed? }
          @clients.clear
        end
        @threads.each do |thread|
          thread.join(2) || thread.kill
        end
        @threads.clear
        self
      end

      def running?
        @running
      end

      # The current render: +pdf+ bytes, the parsed +layout+, its JSON,
      # +rendered_at+ and +error+ (set when the last render failed).
      def snapshot
        @mutex.synchronize { @snapshot }
      end

      private

      def render_document
        xml = File.read(@input)
        pipeline = Arrolio::Context.current.pipeline_for(@flavor_dir, input_path: @input)
        layout_json = Arrolio::Psm::Serializer.to_json(pipeline.layout_psm(xml, metadata: @metadata))
        io = StringIO.new
        pipeline.render(xml, io: io, metadata: @metadata)
        @mutex.synchronize do
          @snapshot = Snapshot.new(io.string, JSON.parse(layout_json), layout_json, Time.now, nil)
        end
      rescue ScriptError, StandardError => e
        @logger.puts "arrolio serve: render failed: #{e.class}: #{e.message}"
        @mutex.synchronize do
          @snapshot = Snapshot.new(nil, nil, nil, Time.now, "#{e.class}: #{e.message}")
        end
      end

      # Every file that can change the output: the input and the flavor tree.
      def fingerprint
        files = [@input] + Dir.glob(File.join(@flavor_dir, '**', '*')).select { |path| File.file?(path) }
        files.map { |path| "#{path}:#{File.mtime(path).to_f}" }.join("\n")
      end

      def watch_loop
        while @running
          sleep @poll
          current = fingerprint
          next if current == @fingerprint

          current = stable_fingerprint(current)
          @fingerprint = current
          render_document
          broadcast
        end
      rescue IOError, Errno::ENOENT
        nil
      end

      # Wait until a changing file has settled before rendering, so a
      # read that lands mid-write does not publish a transient error.
      def stable_fingerprint(current)
        loop do
          sleep 0.05
          settled = fingerprint
          return settled if settled == current

          current = settled
        end
      end

      def broadcast
        snapshot = self.snapshot
        payload = JSON.generate(
          pages: snapshot.layout ? snapshot.layout['pages'].size : 0,
          error: snapshot.error
        )
        @mutex.synchronize do
          @clients.reject! do |socket|
            socket.write("event: change\ndata: #{payload}\n\n")
            false
          rescue IOError, Errno::EPIPE, Errno::ECONNRESET
            socket.close unless socket.closed?
            true
          end
        end
      end

      def accept_loop
        Thread.new(@tcp.accept) { |socket| handle(socket) } while @running
      rescue IOError, Errno::EBADF
        nil
      end

      def handle(socket)
        request = read_request(socket)
        route(socket, *request) if request
      rescue Errno::EPIPE, Errno::ECONNRESET, IOError
        nil
      ensure
        socket.close unless socket.closed?
      end

      # [method, path, query-hash] for one request, or nil on a closed socket.
      def read_request(socket)
        line = socket.gets("\r\n")
        return nil unless line

        method, target, = line.strip.split(' ', 3)
        loop do
          header = socket.gets("\r\n")
          break if header.nil? || header == "\r\n"
        end
        path, query = target.to_s.split('?', 2)
        [method, path, parse_query(query)]
      end

      def parse_query(query)
        query.to_s.split('&').reject(&:empty?).map do |pair|
          key, value = pair.split('=', 2)
          [key, URI.decode_www_form_component(value.to_s)]
        end.to_h
      end

      def route(socket, method, path, query)
        unless method == 'GET'
          return respond(socket, 405, 'text/plain', "#{method} not supported\n")
        end

        case path
        when '/'
          viewer(socket)
        when '/health'
          respond(socket, 200, 'text/plain', "ok\n")
        when '/pdf'
          pdf(socket)
        when '/layout.json'
          artifact(socket, snapshot.layout_json)
        when '/diagnostics.json'
          diagnostics(socket)
        when '/asset'
          asset(socket, query['src'].to_s)
        when '/events'
          events(socket)
        when %r{\A/svg/(\d+)\.svg\z}
          svg(socket, Regexp.last_match(1).to_i)
        else
          respond(socket, 404, 'text/plain', "not found: #{path}\n")
        end
      end

      def pdf(socket)
        snapshot = self.snapshot
        return respond(socket, 200, 'application/pdf', snapshot.pdf) if snapshot.pdf

        respond(socket, 500, 'text/plain', "#{snapshot.error}\n")
      end

      def artifact(socket, body)
        return respond(socket, 200, 'application/json', body) if body

        respond(socket, 500, 'application/json', JSON.generate(error: snapshot.error))
      end

      def diagnostics(socket)
        layout = snapshot.layout
        return artifact(socket, nil) unless layout

        respond(socket, 200, 'application/json', JSON.generate(layout['diagnostics']))
      end

      def svg(socket, number)
        page = snapshot.layout && snapshot.layout['pages'][number - 1]
        return respond(socket, 404, 'text/plain', "no page #{number}\n") unless page

        respond(socket, 200, 'image/svg+xml', PageSvg.render(page), cache: 'no-store')
      end

      # Images referenced by the PSM, resolved only inside the input's
      # directory and the flavor directory.
      def asset(socket, source)
        path = @asset_resolver.resolve(source)
        allowed = @asset_resolver.base_dirs.any? { |dir| path.start_with?("#{dir}/") }
        return respond(socket, 404, 'text/plain', "not found: #{source}\n") unless allowed && File.file?(path)

        type = ASSET_TYPES[File.extname(path).downcase] || 'application/octet-stream'
        respond(socket, 200, type, File.binread(path))
      end

      def viewer(socket)
        snapshot = self.snapshot
        pages = snapshot.layout ? snapshot.layout['pages'] : []
        svgs = pages.map { |page| PageSvg.render(page) }.join("\n")
        respond(socket, 200, 'text/html; charset=utf-8', viewer_html(snapshot, pages.size, svgs))
      end

      def events(socket)
        socket.write("HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\n" \
                     "Cache-Control: no-cache\r\nConnection: keep-alive\r\n\r\n")
        socket.write("event: ready\ndata: {}\n\n")
        @mutex.synchronize { @clients << socket }
        beat = Time.now
        while @running
          sleep 0.2
          next unless Time.now - beat >= HEARTBEAT_SECONDS

          socket.write(": ping\n\n")
          beat = Time.now
        end
      ensure
        @mutex.synchronize { @clients.delete(socket) }
      end

      def respond(socket, status, content_type, body, cache: 'no-cache')
        socket.write("HTTP/1.1 #{status} #{REASONS[status]}\r\n")
        socket.write("Content-Type: #{content_type}\r\n")
        socket.write("Content-Length: #{body.bytesize}\r\n")
        socket.write("Cache-Control: #{cache}\r\nConnection: close\r\n\r\n")
        socket.write(body)
      end

      def viewer_html(snapshot, pages, svgs)
        rendered = snapshot.rendered_at&.strftime('%H:%M:%S')
        error = snapshot.error ? %(<p class="error">#{PageSvg.escape(snapshot.error)}</p>) : ''
        <<~HTML
          <!doctype html>
          <html lang="en">
          <head>
          <meta charset="utf-8">
          <title>arrolio serve — #{PageSvg.escape(File.basename(@input))}</title>
          <style>
            body { margin: 0; font-family: system-ui, sans-serif; background: #e5e7eb; }
            header { display: flex; gap: 1rem; align-items: center; padding: .6rem 1rem; background: #111827; color: #f9fafb; flex-wrap: wrap; }
            header a { color: #bfdbfe; }
            header code { color: #d1d5db; }
            #inspector { position: fixed; right: 0; top: 3.2rem; width: 30rem; max-height: calc(100vh - 3.2rem); overflow: auto; margin: 0; padding: .75rem; background: #1f2937; color: #e5e7eb; font: 12px/1.4 ui-monospace, monospace; white-space: pre-wrap; }
            #pages { margin-right: 30rem; padding: 1rem; display: grid; gap: 1rem; }
            .arrolio-page { background: white; box-shadow: 0 1px 3px rgba(0,0,0,.4); max-width: 100%; height: auto; }
            .no-overlay .overlay, .no-text .run { display: none; }
            .selected { stroke: #e11d48 !important; stroke-width: 1.5 !important; }
            run.selected, text.selected { fill: #e11d48 !important; }
            .error { color: #fca5a5; margin: 0; }
          </style>
          </head>
          <body>
          <header>
          <strong>arrolio serve</strong> <code>#{PageSvg.escape(@input)}</code>
          <code>#{PageSvg.escape(@flavor_dir)}</code>
          <a href="/pdf">PDF</a> <a href="/layout.json">layout.json</a> <a href="/diagnostics.json">diagnostics</a>
          <label><input type="checkbox" id="overlay" checked> boxes</label>
          <label><input type="checkbox" id="hide-text"> hide text</label>
          <span>#{pages} page(s), rendered #{rendered}</span>
          #{error}
          </header>
          <pre id="inspector">Click a box or a text run to inspect its PSM node.</pre>
          <main id="pages">
          #{svgs}
          </main>
          <script type="module">
          #{VIEWER_SCRIPT}
          </script>
          </body>
          </html>
        HTML
      end
    end
  end
end
