# frozen_string_literal: true

module Arrolio
  # Per-Ractor execution context — the single owner of mutable state.
  #
  # Ractor safety model (the Context architecture):
  #
  #   * GLOBAL READ-ONLY content can be shared: frozen constants,
  #     Arrolio::Global entries, immutable value objects, and frozen+shareable
  #     registries (Flavor::Registry). Sharing is safe by construction —
  #     never because something merely looks immutable.
  #   * CONTEXT information is NOT shared: logger settings, font metrics
  #     caches, and every other piece of mutable working state live on a
  #     Context owned by exactly one Ractor.
  #   * A Context is never passed across a Ractor boundary. Each Ractor uses
  #     its own (Context.current) or an explicitly constructed one.
  #
  # The gem resolves its autoload tree and the native extension on the Ractor
  # that requires the gem (normally main) — see the end of lib/arrolio.rb —
  # so Ractors can use the public API with no setup step.
  class Context
    STORAGE_KEY = :arrolio_context

    # Per-Context cache for lazily parsed read-only artifacts (e.g. the
    # sealed PARG grammar artifact). Artifacts are immutable once parsed;
    # the cache is CONTEXT information and is never shared.
    class Artifacts
      def initialize
        @store = {}
      end

      def fetch(key)
        return @store[key] if @store.key?(key)

        @store[key] = yield
      end
    end

    # Per-Context cache of parsed flavor pipelines: a worker Ractor keeps its
    # ConfigDrivenPipeline (parsed YAML, LayoutSpec, resolved fonts) across
    # the jobs of a Parallel fan-out instead of rebuilding it per document.
    # CONTEXT information: never shared across Ractors.
    class Pipelines
      def initialize
        @store = {}
      end

      def fetch(key)
        return @store[key] if @store.key?(key)

        @store[key] = yield
      end
    end

    class << self
      # The Context owned by the current Ractor (created on first use).
      def current
        Ractor.current[STORAGE_KEY] ||= new
      end

      # True on the main Ractor (and on runtimes without Ractor).
      def main_ractor?
        return true unless defined?(Ractor)

        Ractor.current.equal?(Ractor.main)
      end

      # Raises a clear contract error when a main-Ractor-only dependency is
      # invoked from a non-main Ractor.
      def require_main_ractor!(feature,
                               reason: 'it uses REXML, which cannot run in a non-main Ractor')
        return if main_ractor?

        raise Arrolio::RactorContractError,
              "#{feature} cannot run in a non-main Ractor: #{reason}; " \
              'use Arrolio::Native or run on the main Ractor'
      end

      # Runs the block with +context+ as the current Ractor's Context,
      # restoring the previous Context afterwards.
      def use(context)
        previous = Ractor.current[STORAGE_KEY]
        Ractor.current[STORAGE_KEY] = context
        yield context
      ensure
        Ractor.current[STORAGE_KEY] = previous
      end

      # Runs the block with a fresh Context (spec isolation).
      def isolated(&)
        use(new, &)
      end

      # Resolves the gem's autoload tree and the native extension on the
      # current Ractor. lib/arrolio.rb calls this on require, so Ractors need
      # no setup step.
      def warm!
        warm_module(Arrolio)
        self
      end

      private

      def warm_module(mod, seen = {}.compare_by_identity)
        return if seen.key?(mod)

        seen[mod] = true
        mod.constants(false).each do |name|
          value = mod.const_get(name)
          warm_module(value, seen) if value.is_a?(Module) && value != mod
        end
      end
    end

    attr_reader :logger, :metrics, :artifacts, :pipelines

    def initialize(logger: nil, metrics: nil, artifacts: nil, pipelines: nil)
      @logger = logger || Arrolio::Logger.new
      @metrics = metrics || Arrolio::FontMetrics::Registry.new
      @artifacts = artifacts || Artifacts.new
      @pipelines = pipelines || Pipelines.new
    end

    # The ConfigDrivenPipeline for +flavor_dir+ on this Context, built once
    # and reused: the flavor YAML, the LayoutSpec and the resolved fonts are
    # parsed on first use and kept for the following calls (the pipeline's
    # per-document work still happens on every render). A fresh Context
    # (Context.isolated / a new Ractor) starts with an empty cache, so a
    # changed flavor directory is picked up after the Context is replaced.
    def pipeline_for(flavor_dir, input_path: nil, extra_image_dirs: [], logo_path: nil, strict: false)
      key = [File.expand_path(flavor_dir), input_path, Array(extra_image_dirs).freeze, logo_path, strict].freeze
      @pipelines.fetch(key) do
        Arrolio::ConfigDrivenPipeline.new(
          flavor_dir: flavor_dir, input_path: input_path,
          extra_image_dirs: extra_image_dirs, logo_path: logo_path,
          strict: strict, context: self
        )
      end
    end
  end
end
