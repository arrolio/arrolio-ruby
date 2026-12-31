# frozen_string_literal: true

require 'yaml'

module Arrolio
  module Harness
    # Reference reconciliation for the parity harness. A policy classifies
    # documented reference-PDF artifacts (stale slices, extraction order,
    # renderer-only tokens) only when the page content provides objective
    # evidence; unresolved pages keep their raw similarity so the 100%
    # reference-valid target cannot be met by policy alone.
    module Parity
      autoload :Policy, 'arrolio/harness/parity/policy'
      autoload :PageResult, 'arrolio/harness/parity/reconciler'
      autoload :Report, 'arrolio/harness/parity/reconciler'
      autoload :Reconciler, 'arrolio/harness/parity/reconciler'
      autoload :Gate, 'arrolio/harness/parity/gate'
      autoload :VisualReport, 'arrolio/harness/parity/gate'
      autoload :VisualBudget, 'arrolio/harness/parity/gate'

      class ParityError < Arrolio::Error; end

      module_function

      def load_policy(path)
        Policy.load(path)
      end
    end
  end
end
