# frozen_string_literal: true

module Arrolio
  module Frontend
    # IDML front end (06): imports an InDesign Markup Language package
    # into Content::Document + LayoutSpec and exports Content + LayoutSpec
    # back to a deterministic minimal IDML package.
    module Idml
      autoload :PackageError, 'arrolio/frontend/idml/zip'
      autoload :Zip, 'arrolio/frontend/idml/zip'
      autoload :StyleMapping, 'arrolio/frontend/idml/style_mapping'
      autoload :Importer, 'arrolio/frontend/idml/importer'
      autoload :Exporter, 'arrolio/frontend/idml/exporter'

      module_function

      def import(source)
        Importer.new.import(source)
      end

      def export(document:, layout_spec:)
        Exporter.new(document: document, layout_spec: layout_spec).export
      end
    end
  end
end
