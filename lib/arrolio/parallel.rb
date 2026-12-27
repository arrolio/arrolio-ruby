# frozen_string_literal: true

require 'etc'
require 'stringio'

module Arrolio
  # Fan-out over Ractors — the parallel front door of the gem.
  #
  # Every job runs on a Ractor, so it owns its own Arrolio::Context (metrics
  # caches, logger, artifact cache) while read-only content is shared: Global
  # entries, frozen constants (the glyph-name table, the diagnostic registry)
  # and the sealed PARG artifact once the main Ractor has parsed it.
  # Concurrency is bounded by +workers:+ (default: one per processor), results
  # come back in input order whatever the completion order, and a failing job
  # fails the whole call with WorkerError carrying the worker's exception as
  # +cause+.
  #
  #   pdfs = Arrolio::Parallel.render_pdfs(xmls, flavor, workers: 4)
  #   layouts = Arrolio::Parallel.map(xmls) do |xml|
  #     Arrolio::Native.layout_json(xml, MY_FLAVOR) # constants/method calls only
  #   end
  #   pipeline_pdfs = Arrolio::Parallel.pipeline_pdfs(xmls, flavor_dir, workers: 4)
  #
  # A job block may only call worker-safe API — on the current dependency
  # floors that is the whole gem: Arrolio::Native, the pure-Ruby pipeline
  # (ConfigDrivenPipeline: REXML adapter, Eikogram::Pdf renderer, Fontisan
  # metrics and embedding, Mml MathML), AFM metrics, LayoutSpec/Style
  # loading and PSM/PPS/ModelLanguage parse+print. Two contracts remain:
  # registration APIs (Global.register/reset!, Flavor::Registry.register/
  # reset!) are main-Ractor only, and Fontist lookups need the application's
  # boot phase (Fontist.publish_ractor_state! in the main Ractor) — a worker
  # without it gets RactorContractError. The block must respect Ruby's
  # isolation rule for the outer values it captures: Ruby 3.4 rejects any
  # outer local variable (ArgumentError), Ruby 4.1+ shares shareable captures
  # and rejects unshareable ones (Ractor::IsolationError).
  #
  # Without usable Ractors (JRuby, TruffleRuby, Windows, Ruby 3.3) or with
  # +workers: 1+ the jobs run sequentially with identical results and error
  # semantics.
  #
  # Implementation notes: on Ruby 4.0+ (Ractor::Port) the native render family
  # and the pure-Ruby pipeline run on a bounded pool of persistent worker
  # Ractors — each worker creates its own inbox Port (a Port may only be
  # received from by the Ractor that created it), main dispatches the next job
  # to whichever worker just reported a result, and the worker's Context stays
  # warm across jobs (a one-shot Ractor per job rebuilds the font-metrics and
  # artifact caches every time). +map+ keeps one Ractor per job: an arbitrary
  # user block cannot be looped inside a persistent worker under Ractor
  # isolation (the block's self is not shareable). Ruby 3.4 uses one-shot
  # Ractors throughout (Ractor::Port is 4.0+); loop-shaped workers
  # intermittently deadlock on 3.3, and `Ractor.select` deadlocks after a
  # worker failure on 3.3, so 3.3 is excluded altogether.
  module Parallel
    # A job raised inside its Ractor; +index+ is the job's position in the
    # input and +cause+ the worker's exception.
    class WorkerError < Arrolio::Error
      attr_reader :index

      def initialize(index, cause)
        super("parallel job #{index.inspect} failed: #{cause.class}: " \
              "#{cause.message.lines.first.to_s.strip}")
        @index = index
        set_backtrace(cause.backtrace) if cause.backtrace
      end
    end

    NATIVE_RENDER_METHODS = %i[
      layout_json pps_json diagnostics_json content_json
      render_pdf render_svg_pages render_html render_epub
    ].freeze

    WINDOWS_PLATFORM = /mswin|mingw|windows/.match?(RUBY_PLATFORM)
    DEADLOCKING_RUBY = RUBY_VERSION.start_with?('3.3.')

    class << self
      # True where jobs may run on Ractors: CRuby with Ractor, except Windows
      # and Ruby 3.3 (see the implementation note above).
      def parallel_available?
        RUBY_ENGINE == 'ruby' && defined?(Ractor) && !WINDOWS_PLATFORM && !DEADLOCKING_RUBY
      end

      # True where the persistent worker pool can run: Ractor::Port (Ruby
      # 4.0+) gives a worker an inbox only it can receive from.
      def pool_available?
        parallel_available? && !defined?(Ractor::Port).nil?
      end

      # The default worker count: one job per processor.
      def default_workers
        Etc.nprocessors
      end

      # Runs +job+ over +items+ on up to +workers+ Ractors and returns the
      # results in input order. +job+ receives one item and must be
      # self-contained (arguments, constants and method calls only).
      def map(items, workers: default_workers, &job)
        raise ArgumentError, 'Parallel.map needs a job block' unless job

        items = items.to_a
        return items.map(&job) unless run_in_parallel?(items, workers)

        fan_out(items, workers) { |item| Ractor.new(item, &job) }
      end

      # Runs one Arrolio::Native engine method over every XML document:
      #
      #   +method:+  layout_json, pps_json, diagnostics_json, content_json,
      #              render_pdf (default), render_svg_pages, render_html
      #              or render_epub
      #   +options+  the engine options that method accepts (strict:,
      #              metadata:, conformance:, ...)
      def render(xmls, flavor, method: :render_pdf, workers: default_workers, **options)
        method = method.to_sym
        unless NATIVE_RENDER_METHODS.include?(method)
          raise ArgumentError,
                "unknown native render method #{method.inspect}; expected one of " \
                "#{NATIVE_RENDER_METHODS.inspect}"
        end

        xmls = xmls.to_a
        unless run_in_parallel?(xmls, workers)
          return xmls.map { |xml| Arrolio::Native.public_send(method, xml, flavor, **options) }
        end

        if pool_available?
          pool_render(xmls, workers, flavor, method, options)
        else
          results = fan_out(xmls, workers) do |xml|
            Ractor.new(xml, flavor, method, options) do |document, fl, m, opts|
              [:ok, Arrolio::Native.public_send(m, document, fl, **opts)]
            rescue ScriptError, StandardError => e
              # Exceptions cannot cross a Ractor boundary: ship the description
              # and rebuild the error on the main Ractor (this also keeps Ruby
              # from reporting the worker's exception on stderr).
              [:error, e.class.name, e.message.to_s, e.backtrace]
            end
          end
          unwrap_results(results)
        end
      end

      # Every XML document rendered to PDF bytes.
      def render_pdfs(xmls, flavor, workers: default_workers, **options)
        render(xmls, flavor, method: :render_pdf, workers: workers, **options)
      end

      # Every XML document laid out to the canonical PSM `layout.json`.
      def layout_jsons(xmls, flavor, workers: default_workers, **options)
        render(xmls, flavor, method: :layout_json, workers: workers, **options)
      end

      # Every XML document rendered through the pure-Ruby pipeline
      # (Arrolio::ConfigDrivenPipeline with +flavor_dir+) to PDF bytes.
      def pipeline_pdfs(xmls, flavor_dir, metadata: {}, workers: default_workers)
        pipeline_fan_out(xmls, flavor_dir, metadata, workers, :pdf)
      end

      # Every XML document laid out through the pure-Ruby pipeline to the
      # canonical PSM `layout.json` (a String per document).
      def pipeline_layouts(xmls, flavor_dir, metadata: {}, workers: default_workers)
        pipeline_fan_out(xmls, flavor_dir, metadata, workers, :psm)
      end

      # One document through the pure-Ruby pipeline: PDF bytes (:pdf) or the
      # canonical PSM layout JSON (:psm). Used by the pipeline fan-out (the
      # worker calls it by name); available for custom worker blocks too.
      def pipeline_render(document, flavor_dir, metadata, mode)
        # The current Ractor's Context caches the parsed flavor pipeline, so a
        # pooled worker reuses it across jobs instead of re-reading the YAML
        # and re-resolving fonts for every document.
        pipeline = Arrolio::Context.current.pipeline_for(flavor_dir)
        if mode == :pdf
          io = StringIO.new
          pipeline.render(document, io: io, metadata: metadata)
          io.string
        else
          Arrolio::Psm::Serializer.to_json(pipeline.layout_psm(document, metadata: metadata))
        end
      end

      private

      # Rebuilds the worker's exception from its class name, message and
      # backtrace; falls back to Arrolio::Error when the class is unknown.
      def rebuild_error(class_name, message, backtrace)
        klass = class_name.split('::').reject(&:empty?).reduce(Object) do |mod, name|
          mod.const_get(name, false)
        end
        klass.exception(message).tap { |error| error.set_backtrace(backtrace) }
      rescue NameError, ArgumentError
        Arrolio::Error.new("#{class_name}: #{message}").tap { |error| error.set_backtrace(backtrace) }
      end

      def run_in_parallel?(items, workers)
        parallel_available? && workers.to_i > 1 && items.size > 1
      end

      # Rebuilds the one-shot Ractors' [:ok, value] / [:error, ...] results,
      # raising WorkerError for the first failing job.
      def unwrap_results(results)
        results.each_with_index do |(status, value, message, backtrace), index|
          next if status == :ok

          failure = rebuild_error(value, message, backtrace)
          raise WorkerError.new(index, failure), cause: failure
        end
        results.map { |(_status, value)| value }
      end

      # Runs +builder+ (which must return a fresh Ractor) for up to +workers+
      # items at a time and collects the results in input order.
      def fan_out(items, workers)
        results = Array.new(items.size)
        queue = items.each_with_index.to_a
        active = {}.compare_by_identity

        until active.empty? && queue.empty?
          while active.size < workers && queue.any?
            item, index = queue.shift
            active[yield(item)] = index
          end

          ractor, value = Ractor.select(*active.keys)
          results[active.delete(ractor)] = value
        end
        results
      rescue Ractor::RemoteError => e
        raise WorkerError.new(active[e.ractor], e.cause), cause: e.cause
      end

      # Runs +items+ over a pool of +workers+ persistent worker Ractors and
      # returns the results in input order. +spawn+ is called with the reply
      # port and a worker id and returns the worker Ractor; the worker speaks
      # the pool protocol:
      #
      #   reply.send([:ready, wid, inbox])  — inbox is the worker's own Port
      #   reply.send([:result, wid, index, :ok, value])
      #   reply.send([:result, wid, index, :error, class_name, message, backtrace])
      #   reply.send([:fatal, wid, class_name, message, backtrace])
      #
      # A Port may only be received from by the Ractor that created it, so
      # each worker creates its inbox and sends it to main in the handshake;
      # main dispatches the next job to whichever worker just reported a
      # result (keeping the worker's Context warm across jobs).
      def pool_run(items, workers, spawn)
        workers = [workers.to_i, items.size].min
        reply = Ractor::Port.new
        ractors = Array.new(workers) { |wid| spawn.call(reply, wid) }
        inboxes = {}
        startup_error = nil
        workers.times do
          message = reply.receive
          if message[0] == :ready
            inboxes[message[1]] = message[2]
          else
            startup_error ||= message
          end
        end
        if startup_error
          stop_pool(inboxes, ractors)
          raise rebuild_error(startup_error[2], startup_error[3], startup_error[4])
        end

        results = Array.new(items.size)
        failure = nil
        pending = (0...items.size).to_a
        free = (0...workers).to_a
        busy = {}
        until pending.empty? && busy.empty?
          while !free.empty? && !pending.empty?
            wid = free.shift
            busy[wid] = pending.shift
            inboxes[wid].send([busy[wid], items[busy[wid]]])
          end
          break if busy.empty? # the remaining workers died; nothing left to run

          message = reply.receive
          wid = message[1]
          if message[0] == :fatal
            index = busy.delete(wid)
            failure ||= [index, rebuild_error(message[2], message[3], message[4])] if index
          else
            index = message[2]
            busy.delete(wid)
            free << wid
            if message[3] == :ok
              results[index] = message[4]
            else
              failure ||= [index, rebuild_error(message[4], message[5], message[6])]
            end
          end
        end
        stop_pool(inboxes, ractors)
        raise WorkerError.new(failure[0], failure[1]), cause: failure[1] if failure

        results
      end

      def stop_pool(inboxes, ractors)
        inboxes.each_value { |inbox| inbox.send(:stop) }
        ractors.each(&:join)
      end

      # The system font index is published once on the main Ractor so every
      # worker reads the shareable snapshot; a worker that asks for it first
      # cannot register it (RactorContractError) and rescans the fonts itself,
      # and concurrent Fontisan scanning collapses (fontist/fontisan#484).
      def warm_shared_font_index
        Arrolio::FontScanner.new.index unless Arrolio::Global.key?(Arrolio::FontScanner::INDEX_KEY)
      end

      # The persistent-pool native render: the worker's job body is written
      # here (a literal block — Ractor isolation forbids capturing a job).
      def pool_render(xmls, workers, flavor, method, options)
        shared = Ractor.make_shareable(options, copy: true)
        pool_run(xmls, workers, lambda do |reply, wid|
          Ractor.new(reply, wid, flavor, method, shared) do |reply, wid, fl, m, opts|
            inbox = Ractor::Port.new
            reply.send([:ready, wid, inbox])
            loop do
              message = inbox.receive
              break if message == :stop

              index, document = message
              outcome = begin
                [:ok, Arrolio::Native.public_send(m, document, fl, **opts)]
              rescue ScriptError, StandardError => e
                [:error, e.class.name, e.message.to_s, e.backtrace]
              end
              reply.send([:result, wid, index, *outcome])
            end
          rescue ScriptError, StandardError => e
            reply.send([:fatal, wid, e.class.name, e.message.to_s, e.backtrace])
          end
        end)
      end

      def pipeline_fan_out(xmls, flavor_dir, metadata, workers, mode)
        xmls = xmls.to_a
        return [] if xmls.empty?

        dir = -flavor_dir.to_s
        meta = Ractor.make_shareable(metadata, copy: true)
        return xmls.map { |xml| pipeline_render(xml, dir, meta, mode) } unless run_in_parallel?(xmls, workers)

        warm_shared_font_index
        if pool_available?
          pool_run(xmls, workers, lambda do |reply, wid|
            Ractor.new(reply, wid, dir, meta, mode) do |reply, wid, d, mt, md|
              inbox = Ractor::Port.new
              reply.send([:ready, wid, inbox])
              loop do
                message = inbox.receive
                break if message == :stop

                index, document = message
                outcome = begin
                  [:ok, Arrolio::Parallel.pipeline_render(document, d, mt, md)]
                rescue ScriptError, StandardError => e
                  [:error, e.class.name, e.message.to_s, e.backtrace]
                end
                reply.send([:result, wid, index, *outcome])
              end
            rescue ScriptError, StandardError => e
              reply.send([:fatal, wid, e.class.name, e.message.to_s, e.backtrace])
            end
          end)
        else
          results = fan_out(xmls, workers) do |xml|
            Ractor.new(xml, dir, meta, mode) do |document, d, mt, md|
              [:ok, Arrolio::Parallel.pipeline_render(document, d, mt, md)]
            rescue ScriptError, StandardError => e
              [:error, e.class.name, e.message.to_s, e.backtrace]
            end
          end
          unwrap_results(results)
        end
      end
    end
  end
end
