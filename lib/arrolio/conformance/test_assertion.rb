# frozen_string_literal: true

module Arrolio
  module Conformance
    TestAssertion = Struct.new(:rule_id, :location, :status, :message, :evidence,
                               :severity, keyword_init: true) do
      def passed? = status == :passed
      def failed? = status == :failed
      def skipped? = status == :skipped

      def to_h
        h = { rule_id: rule_id, location: location.to_h,
              status: status, message: message, severity: severity }
        h[:evidence] = evidence unless evidence.nil?
        h
      end
    end
  end
end
