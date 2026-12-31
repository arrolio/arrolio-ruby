# frozen_string_literal: true

module Arrolio
  module Frontend
    module Idml
      # A page item parsed from an IDML spread or master spread.
      PageItem = Struct.new(:kind, :id, :page, :layer, :transform, :bounds,
                            :path, :fill_color, :stroke_color, :stroke_weight,
                            :properties, keyword_init: true) do
        def initialize(*)
          super
          self.kind = kind&.to_s
          self.id = id&.to_s
          self.page = page&.to_s
          self.layer = layer&.to_s
          self.transform = Array(transform).map(&:to_f).freeze
          self.bounds = Array(bounds).map(&:to_f).freeze
          self.path = Array(path).freeze
          self.fill_color = fill_color&.to_s
          self.stroke_color = stroke_color&.to_s
          self.stroke_weight = stroke_weight&.to_f
          self.properties = (properties || {}).freeze
          freeze
        end
      end

      # A colour swatch from Resources/Graphic.xml.
      Swatch = Struct.new(:id, :name, :model, :space, :value,
                          keyword_init: true) do
        def initialize(*)
          super
          self.id = id&.to_s
          self.name = name&.to_s
          self.model = model&.to_s
          self.space = space&.to_s
          self.value = value&.to_s
          freeze
        end
      end

      # A gradient definition from Resources/Graphic.xml.
      Gradient = Struct.new(:id, :name, :type, :stops, keyword_init: true) do
        def initialize(*)
          super
          self.id = id&.to_s
          self.name = name&.to_s
          self.type = type&.to_s
          self.stops = Array(stops).map(&:freeze).freeze
          freeze
        end
      end

      # A master spread parsed from MasterSpreads/*.xml.
      MasterSpreadInfo = Struct.new(:id, :name, :page_count, :pages,
                                    keyword_init: true) do
        def initialize(*)
          super
          self.id = id&.to_s
          self.name = name&.to_s
          self.page_count = page_count.to_i
          self.pages = Array(pages).freeze
          freeze
        end
      end

      # A document section from designmap.xml.
      # rubocop:disable-next Lint/StructNewOverride
      SectionInfo = Struct.new(:id, :name, :length, :page_start,
                               :continue_numbering, :alternate_layout,
                               keyword_init: true) do
        def initialize(*)
          super
          self.id = id&.to_s
          self.name = name&.to_s
          self.length = length.to_i
          self.page_start = page_start&.to_s
          self.continue_numbering = continue_numbering ? true : false
          self.alternate_layout = alternate_layout&.to_s
          freeze
        end
      end

      # Imported fonts, page geometry, frames and result envelope.
      Font = Struct.new(:name, :family, :post_script_name, :style,
                        keyword_init: true) do
        def initialize(*)
          super
          freeze
        end
      end

      PageInfo = Struct.new(:name, :template, :width, :height, :margins,
                            :columns, keyword_init: true) do
        def initialize(*)
          super
          freeze
        end
      end

      FrameInfo = Struct.new(:id, :story_id, :page, :bounds, :transform,
                             :next_frame, :previous_frame, :text_wrap,
                             keyword_init: true) do
        def initialize(*)
          super
          self.id = id&.to_s
          self.story_id = story_id&.to_s
          self.page = page&.to_s
          self.bounds = Array(bounds).map(&:to_f).freeze
          self.transform = Array(transform).map(&:to_f).freeze
          self.next_frame = next_frame&.to_s
          self.previous_frame = previous_frame&.to_s
          self.text_wrap = (text_wrap || {}).freeze
          freeze
        end
      end

      Result = Struct.new(:document, :layout_spec, :fonts, :pages, :frames,
                          :diagnostics, :object_styles, :table_styles,
                          :cell_styles, :swatches, :gradients, :page_items,
                          :master_spreads, :sections, :links, :bookmarks,
                          :cross_references, :conditions, :xml_backing,
                          keyword_init: true) do
        def initialize(*)
          super
          self.fonts = Array(fonts).freeze
          self.pages = Array(pages).freeze
          self.frames = Array(frames).freeze
          self.diagnostics = Array(diagnostics).freeze
          self.object_styles = (object_styles || {}).freeze
          self.table_styles = (table_styles || {}).freeze
          self.cell_styles = (cell_styles || {}).freeze
          self.swatches = Array(swatches).freeze
          self.gradients = Array(gradients).freeze
          self.page_items = Array(page_items).freeze
          self.master_spreads = Array(master_spreads).freeze
          self.sections = Array(sections).freeze
          self.links = Array(links).freeze
          self.bookmarks = Array(bookmarks).freeze
          self.cross_references = Array(cross_references).freeze
          self.conditions = Array(conditions).freeze
          self.xml_backing = Array(xml_backing).freeze
          freeze
        end
      end
    end
  end
end
