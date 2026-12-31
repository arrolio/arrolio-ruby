# frozen_string_literal: true

module Arrolio
  module Harness
    module CrossRuntime
      # Byte-level artifact comparison and optional runtime adapters.
      module Comparison
        # Result of comparing runtime artifacts/goldens.
        Result = Struct.new(:passed, :failures, :cases, keyword_init: true) do
          def passed? = passed == true
          def failed? = !passed?
        end

        ARTIFACTS = [:psm, :pps, :pdf].freeze

        module_function

        def compare_artifacts(expected, actual)
          failures = []
          ARTIFACTS.each do |artifact|
            next if expected.public_send(artifact) == actual.public_send(artifact)

            failures << "#{expected.name}: #{artifact} bytes differ"
          end
          Result.new(passed: failures.empty?, failures: failures.freeze,
                     cases: [expected.name]).freeze
        end

        def available_runtimes
          names = [:ruby_pure]
          names << :ruby_native if native_available?
          names
        end

        def native_available?
          Arrolio::Native.available?
        rescue StandardError
          false
        end

        def digest_for(artifact)
          Digest::SHA256.hexdigest(artifact.to_s)
        end
      end
    end
  end
end
