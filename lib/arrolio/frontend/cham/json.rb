# frozen_string_literal: true

require 'json'

module Arrolio
  module Frontend
    module Cham
      # Adapter for CHAM JSON documents (arrolio.content schema, derived from
      # cham-js). Builds a Content::Document with resolved annotation anchors,
      # validates every target syntax of the target union, and records typed
      # ARO-CONTENT-* diagnostics for malformed or unresolved input.
      module Json
        Result = Struct.new(:document, :annotations, :layers, :layout_layers,
                            :hierarchy, :diagnostics, :metadata, keyword_init: true) do
          def initialize(*)
            super
            self.annotations = Array(annotations).freeze
            self.layers = Array(layers).freeze
            self.layout_layers = Array(layout_layers).freeze
            self.hierarchy = Array(hierarchy).freeze
            self.diagnostics = Array(diagnostics).freeze
            self.metadata = (metadata || {}).freeze
            freeze
          end
        end

        # rubocop:disable-next Lint/StructNewOverride
        InlineState = Struct.new(:runs, :note_refs, :rubies, :length,
                                 keyword_init: true) do
          def initialize(*)
            super
            self.runs = Array(runs)
            self.note_refs = Array(note_refs)
            self.rubies = Array(rubies)
            self.length = length.to_i
          end
        end

        autoload :Adapter, 'arrolio/frontend/cham/json/adapter'

        module_function

        def parse(source)
          Adapter.new(source).parse
        end

        def compile(source, layers: [])
          result = parse(source)
          document = merge_layers(result.document, layers)
          Compiled.new(document: document, annotations: document.annotations,
                       diagnostics: result.diagnostics)
        end

        def layout_spec_layers(result)
          result.layout_layers
        end

        def merge_layers(document, layers)
          extra = Array(layers)
          return document if extra.empty?

          Content::Document.new(
            metadata: document.metadata, sections: document.sections,
            preface: document.preface, bibliography: document.bibliography,
            cover: document.cover, style_id: document.style_id,
            footnotes: document.footnotes, title_block: document.title_block,
            annotations: document.annotations,
            annotation_layers: (document.annotation_layers + extra).uniq,
            form_fields: document.form_fields
          )
        end
      end
    end
  end
end
