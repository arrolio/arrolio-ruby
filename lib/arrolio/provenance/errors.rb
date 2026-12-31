# frozen_string_literal: true

module Arrolio
  module Provenance
    # Raised for provenance configuration, signing, embedding and
    # manifest verification contract failures.
    class ProvenanceError < Arrolio::Error; end
  end
end
