# frozen_string_literal: true

module Arrolio
  class GenericAdapter
    # Extracts back-of-book index markers (<index-term term="..."
    # see-also="..." id="..."/>) as Content::IndexEntry values placed
    # in the content flow; the engine records their page numbers when
    # the marker is laid out.
    module IndexTermExtraction
      def convert_index_term(elem)
        term = elem.attribute('term')&.value || text_of(elem)
        see_also_raw = elem.attribute('see-also')&.value ||
                       elem.attribute('see_also')&.value
        see_also = see_also_raw.to_s.split(/[,;|]/).map(&:strip).reject(&:empty?)
        Content::IndexEntry.new(
          term: term.to_s.strip,
          page_numbers: [],
          see_also: see_also,
          anchor_id: elem.attribute(selector('id_attribute'))&.value
        )
      end
    end
  end
end
