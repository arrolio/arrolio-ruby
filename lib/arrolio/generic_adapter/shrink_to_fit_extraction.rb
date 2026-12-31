# frozen_string_literal: true

module Arrolio
  class GenericAdapter
    # Converts <shrink-to-fit> blocks (content_type shrink_to_fit)
    # into Content::ShrinkToFit containers.
    module ShrinkToFitExtraction
      def convert_shrink_to_fit(elem)
        max_height_raw = elem.attribute('max-height')&.value ||
                         elem.attribute('height')&.value
        Content::ShrinkToFit.new(
          children: convert_children(elem),
          max_height: max_height_raw && LayoutSpec::Loader.parse_length(max_height_raw),
          id: elem.attribute(selector('id_attribute'))&.value
        )
      end
    end
  end
end
