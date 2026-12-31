# frozen_string_literal: true

module Arrolio
  module Conformance
    class ValidationResult
      attr_reader :profile, :assertions

      def initialize(profile:, assertions:)
        @profile = profile
        @assertions = assertions.freeze
        freeze
      end

      def compliant?
        @assertions.none? { |a| a.failed? && a.severity == :error }
      end

      def passed = @assertions.select(&:passed?)
      def failed = @assertions.select(&:failed?)
      def skipped = @assertions.select(&:skipped?)

      def summary
        {
          profile: @profile.name,
          compliant: compliant?,
          total: @assertions.length,
          passed: passed.length,
          failed: failed.length,
          skipped: skipped.length
        }
      end

      def to_h
        summary.merge(assertions: @assertions.map(&:to_h))
      end
    end
  end
end
