#!/usr/bin/env ruby
# frozen_string_literal: true

# Parallel scaling benchmark (Arrolio::Parallel) — machine-readable output.
#
# Runs the native render family (Arrolio::Parallel.render_pdfs) and the
# pure-Ruby pipeline (Arrolio::Parallel.pipeline_pdfs on the worker pool) over
# N copies of the sample document with the sample flavor at 1, 4 and 8
# workers, plus the one-shot Parallel.map pipeline at 4 workers for
# comparison, and prints one JSON object. The one-time shared system font
# index build is timed separately and excluded from the runs.
#
# Usage:
#   bundle exec ruby scripts/parallel_benchmark.rb
#   N=200 RUNS=5 bundle exec ruby scripts/parallel_benchmark.rb
#   BENCHMARK_JSON=out.json bundle exec ruby scripts/parallel_benchmark.rb
#   bundle exec rake benchmark:parallel
#
# Environment: N (documents, default 200), RUNS (default 5),
# BENCHMARK_JSON (write the JSON to a file as well).

$LOAD_PATH.unshift(File.expand_path('../lib', __dir__))
require 'json'
require 'stringio'
require 'digest'
require 'etc'
require 'arrolio'

module ParallelBenchmark
  ROOT = File.expand_path('..', __dir__)
  SAMPLE_XML = File.join(ROOT, '.github', 'scripts', 'fixtures', 'sample.xml')
  NATIVE_FLAVOR_DIR = File.join(ROOT, '.github', 'scripts', 'fixtures')
  PIPELINE_FLAVOR_DIR = 'spec/fixtures/flavors/sample'
  WORKERS = [1, 4, 8].freeze

  module_function

  def median(values)
    sorted = values.sort
    mid = sorted.size / 2
    sorted.size.odd? ? sorted[mid] : (sorted[mid - 1] + sorted[mid]) / 2.0
  end

  def measure(runs)
    times = Array.new(runs) do
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      yield
      Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
    end
    [median(times).round(4), times.min.round(4)]
  end

  def entry(path, workers, documents, times, output)
    median_s, best_s = times
    {
      'path' => path, 'workers' => workers,
      'median_s' => median_s, 'best_s' => best_s,
      'docs_per_second' => (documents / median_s).round(1),
      'sample_bytes' => output&.bytesize
    }
  end

  def run
    n = Integer(ENV.fetch('N', 200))
    runs = Integer(ENV.fetch('RUNS', 5))
    xml = File.read(SAMPLE_XML)
    documents = Array.new(n) { xml }
    flavor = Arrolio::Native::Flavor.load(NATIVE_FLAVOR_DIR, name: 'sample')

    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    Arrolio::FontScanner.new.index
    font_index_ms = ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - started) * 1000).round(1)

    results = []
    native_outputs = {}
    WORKERS.each do |workers|
      times = measure(runs) do
        native_outputs[workers] = Arrolio::Parallel.render_pdfs(documents, flavor, workers: workers)
      end
      results << entry('native render_pdfs', workers, n, times, native_outputs[workers][0])
    end

    pipeline_outputs = {}
    WORKERS.each do |workers|
      times = measure(runs) do
        pipeline_outputs[workers] = Arrolio::Parallel.pipeline_pdfs(documents, PIPELINE_FLAVOR_DIR, workers: workers)
      end
      results << entry('pure-Ruby pipeline_pdfs (pool)', workers, n, times, pipeline_outputs[workers][0])
    end

    oneshot = nil
    times = measure(runs) do
      oneshot = Arrolio::Parallel.map(documents, workers: 4) do |doc|
        Arrolio::Parallel.pipeline_render(doc, 'spec/fixtures/flavors/sample', {}, :pdf)
      end
    end
    results << entry('pure-Ruby pipeline, one-shot Parallel.map', 4, n, times, oneshot[0])

    {
      'tool' => 'arrolio-parallel-benchmark',
      'arrolio' => Arrolio::VERSION,
      'ruby' => RUBY_VERSION,
      'native' => Arrolio::Native.available?,
      'pool' => Arrolio::Parallel.pool_available?,
      'cpus' => Etc.nprocessors,
      'documents' => n,
      'runs' => runs,
      'font_index_ms' => font_index_ms,
      'results' => results,
      'identical_across_workers' => {
        'native' => native_outputs.values.map { |out| Digest::MD5.hexdigest(out[0]) }.uniq.size == 1,
        'pipeline' => pipeline_outputs.values.map { |out| Digest::MD5.hexdigest(out[0]) }.uniq.size == 1,
        'one_shot_matches_pool' => oneshot[0] == pipeline_outputs[1][0]
      }
    }
  end
end

if __FILE__ == $PROGRAM_NAME
  report = ParallelBenchmark.run
  json = JSON.generate(report)
  File.write(ENV['BENCHMARK_JSON'], "#{json}\n") if ENV['BENCHMARK_JSON']
  puts JSON.pretty_generate(report)
end
