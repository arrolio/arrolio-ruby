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
      autoload :PageItemReader, 'arrolio/frontend/idml/page_item_reader'
      autoload :GraphicsReader, 'arrolio/frontend/idml/graphics_reader'
      autoload :StoryBlockReader, 'arrolio/frontend/idml/story_block_reader'
      autoload :PageItem, 'arrolio/frontend/idml/models'
      autoload :Swatch, 'arrolio/frontend/idml/models'
      autoload :Gradient, 'arrolio/frontend/idml/models'
      autoload :MasterSpreadInfo, 'arrolio/frontend/idml/models'
      autoload :SectionInfo, 'arrolio/frontend/idml/models'
      autoload :Font, 'arrolio/frontend/idml/models'
      autoload :PageInfo, 'arrolio/frontend/idml/models'
      autoload :FrameInfo, 'arrolio/frontend/idml/models'
      autoload :Result, 'arrolio/frontend/idml/models'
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
