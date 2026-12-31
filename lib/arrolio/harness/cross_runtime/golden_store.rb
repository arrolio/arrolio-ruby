# frozen_string_literal: true

require 'json'
require 'fileutils'
require 'digest'

module Arrolio
  module Harness
    module CrossRuntime
      # Committed golden artifacts and SHA-256 manifest for the
      # cross-runtime corpus. Layout/PPS artifacts are canonical JSON;
      # the PDF golden is pinned by SHA-256 (and stored as document.pdf
      # when generated).
      class GoldenStore
        MANIFEST_NAME = 'manifest.json'
        LAYOUT_NAME = 'layout.json'
        PPS_NAME = 'page-1.pps.json'
        PDF_NAME = 'document.pdf'

        attr_reader :root, :golden_dir

        def initialize(root:, golden_dir:)
          @root = File.expand_path(root)
          @golden_dir = File.expand_path(golden_dir)
        end

        def manifest_path
          File.join(@golden_dir, MANIFEST_NAME)
        end

        def manifest
          return nil unless File.file?(manifest_path)

          JSON.parse(File.read(manifest_path))
        end

        def generate(artifacts_by_case, store_pdf: true)
          FileUtils.mkdir_p(@golden_dir)
          cases = {}
          artifacts_by_case.keys.sort.each do |name|
            artifacts = artifacts_by_case.fetch(name)
            dir = File.join(@golden_dir, name.to_s)
            FileUtils.mkdir_p(dir)
            write_canonical(File.join(dir, LAYOUT_NAME), artifacts.psm)
            write_canonical(File.join(dir, PPS_NAME), artifacts.pps) if artifacts.pps
            if store_pdf
              File.binwrite(File.join(dir, PDF_NAME), artifacts.pdf)
            end
            cases[name.to_s] = {
              'layout' => digest_or_nil(canonical_content(artifacts.psm)),
              'pps' => digest_or_nil(canonical_content(artifacts.pps)),
              'pdf' => artifacts.pdf_sha256,
              'bytes' => {
                'layout' => artifacts.psm.to_s.bytesize,
                'pps' => artifacts.pps.to_s.bytesize,
                'pdf' => artifacts.pdf.to_s.bytesize
              }
            }
          end
          payload = {
            'schema' => 'arrolio.cross_runtime.goldens',
            'version' => 1,
            'cases' => cases
          }
          File.write(manifest_path, JSON.pretty_generate(payload) + "\n")
          payload
        end

        # Returns a Comparison result with per-case and per-artifact
        # failures; raises CrossRuntimeError when the manifest is absent.
        def verify(artifacts_by_case)
          data = manifest
          raise CrossRuntimeError, "missing golden manifest #{manifest_path}" unless data

          failures = []
          cases = data['cases'] || {}
          artifacts_by_case.keys.sort.each do |name|
            artifacts = artifacts_by_case.fetch(name)
            expected = cases[name.to_s]
            unless expected
              failures << "#{name}: case missing from golden manifest"
              next
            end
            failures.concat(verify_case(name, artifacts, expected))
          end
          Comparison::Result.new(passed: failures.empty?, failures: failures.freeze,
                                 cases: artifacts_by_case.keys.sort).freeze
        end

        def verify_case(name, artifacts, expected)
          failures = []
          failures << "#{name}: layout hash mismatch" unless hash_matches?(artifacts.psm, expected['layout'])
          failures << "#{name}: pps hash mismatch" unless hash_matches?(artifacts.pps, expected['pps'])
          failures << "#{name}: pdf hash mismatch" unless artifacts.pdf_sha256 == expected['pdf']
          failures.concat(verify_committed_files(name, artifacts))
          failures
        end

        def verify_committed_files(name, artifacts)
          failures = []
          dir = File.join(@golden_dir, name.to_s)
          layout = File.join(dir, LAYOUT_NAME)
          if File.file?(layout) &&
             File.read(layout) != canonical_content(artifacts.psm)
            failures << "#{name}: layout.json differs from committed golden"
          end
          pps = File.join(dir, PPS_NAME)
          if artifacts.pps && File.file?(pps) &&
             File.read(pps) != canonical_content(artifacts.pps)
            failures << "#{name}: page-1.pps.json differs from committed golden"
          end
          pdf = File.join(dir, PDF_NAME)
          if File.file?(pdf) && File.binread(pdf) != artifacts.pdf
            failures << "#{name}: document.pdf differs from committed golden"
          end
          failures
        end

        private

        def canonical_content(content)
          return nil if content.nil?

          content.to_s.end_with?("\n") ? content.to_s : "#{content}\n"
        end

        def write_canonical(path, content)
          File.write(path, canonical_content(content))
        end

        def digest_or_nil(content)
          return nil if content.nil?

          Digest::SHA256.hexdigest(content)
        end

        def hash_matches?(content, expected)
          return expected.nil? if content.nil?
          return false if expected.nil?

          Digest::SHA256.hexdigest(canonical_content(content)) == expected
        end
      end
    end
  end
end
