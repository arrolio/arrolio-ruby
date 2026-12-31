# frozen_string_literal: true

require 'yaml'
require 'digest'
require 'json'

module Arrolio
  module Harness
    # Cross-runtime golden corpus: shared Content/flavor fixtures rendered
    # by Ruby (and aligned Rust/Python/TS/WASM runners) to canonical
    # PSM, PPS and PDF artifacts with committed hashes.
    module CrossRuntime
      autoload :Case, 'arrolio/harness/cross_runtime/corpus'
      autoload :Corpus, 'arrolio/harness/cross_runtime/corpus'
      autoload :Artifacts, 'arrolio/harness/cross_runtime/renderer'
      autoload :Renderer, 'arrolio/harness/cross_runtime/renderer'
      autoload :Comparison, 'arrolio/harness/cross_runtime/comparison'
      autoload :GoldenStore, 'arrolio/harness/cross_runtime/golden_store'

      class CrossRuntimeError < Arrolio::Error; end

      ROOT = File.expand_path('../../..', __dir__)
      DEFAULT_CORPUS = File.join(ROOT, 'spec', 'fixtures', 'cross_runtime', 'corpus.yml')
      DEFAULT_GOLDEN_DIR = File.join(ROOT, 'spec', 'fixtures', 'cross_runtime', 'golden')

      module_function

      def corpus(root: ROOT, manifest: nil)
        Corpus.new(root: root,
                   manifest: manifest || File.join(root, 'spec', 'fixtures',
                                                   'cross_runtime', 'corpus.yml'))
      end

      def renderer(root: ROOT)
        Renderer.new(root: root)
      end

      def golden_store(root: ROOT, golden_dir: nil)
        GoldenStore.new(root: root,
                        golden_dir: golden_dir ||
                          File.join(root, 'spec', 'fixtures', 'cross_runtime',
                                    'golden'))
      end
    end
  end
end
