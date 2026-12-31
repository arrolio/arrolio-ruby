# frozen_string_literal: true

module Arrolio
  module Conformance
    # Runs a Profile over a target (PSM layout Hash or
    # Eikogram::Pdf::Document), producing a ValidationResult with one
    # TestAssertion per rule/location.
    class Validator
      attr_reader :profile

      def initialize(profile)
        @profile = profile.is_a?(Profile) ? profile : ProfileRegistry.builtin.fetch(profile)
      end

      def validate(target)
        root = View.for(target)
        assertions = @profile.rules.flat_map { |rule| evaluate(rule, root) }
        ValidationResult.new(profile: @profile, assertions: assertions)
      end

      private

      def evaluate(rule, root)
        views(rule.applies_to, root).map do |view|
          result = Checks.call(rule.check, view, rule.options)
          status, message = interpret(result, rule)
          TestAssertion.new(
            rule_id: rule.id, location: view.location, status: status,
            message: message, severity: rule.severity,
            evidence: evidence_for(rule, view)
          )
        end
      end

      def views(scope, root)
        case scope.to_sym
        when :document then [root]
        when :page then root.page_views
        else
          raise ConformanceError, "unsupported rule scope #{scope.inspect}"
        end
      end

      def interpret(result, rule)
        case result
        when true then [:passed, rule.description]
        when :skipped, :skip then [:skipped, rule.description]
        when String then [:failed, result]
        else [:failed, rule.description]
        end
      end

      def evidence_for(rule, view)
        { target: view.kind, page: view.location.page_number,
          rule: rule.id }.compact
      end
    end
  end
end
