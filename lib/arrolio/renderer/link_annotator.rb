# frozen_string_literal: true

module Arrolio
  module Renderer
    # Collects hyperlink annotations during rendering and emits them
    # as /Annot entries on each PDF page. The renderer calls
    # +record_link+ for each text run that has an href; after the
    # page is fully rendered, +flush+ emits the /Annots array.
    #
    # A link is either external (+uri:+) or internal (+dest:+, an
    # anchor id resolved through the +anchor_pages+ map built from the
    # Output::Page boxes). Internal links become a /GoTo action
    # targeting the anchor's page — valid in PDF/A-4 and PDF/UA-2.
    # Annotations recorded inside a marked-content block carry a
    # /StructParent key and an /OBJR kid on that block's structure
    # element when a structure tree is supplied (PDF/UA-2).
    class LinkAnnotator
      Link = Struct.new(:x, :y, :width, :height, :uri, :dest, :struct_entry,
                        keyword_init: true)

      # PDF annotation flag bit 3: print the annotation.
      FLAG_PRINT = 4

      attr_reader :document, :pending_links

      def initialize(document)
        @document = document
        @pending_links = []
      end

      # Records a link. Supply exactly one of +uri:+ (external URI) or
      # +dest:+ (internal anchor id). +struct_entry:+ is the structure
      # tree entry of the enclosing marked-content block, if any.
      def record_link(x:, y:, width:, height:, uri: nil, dest: nil,
                      struct_entry: nil)
        validate_target!(uri, dest)
        @pending_links << Link.new(
          x: x, y: y, width: width, height: height,
          uri: uri, dest: dest, struct_entry: struct_entry
        )
      end

      # Emits collected links as /Annot entries on the given Eikogram::Pdf
      # page. Clears the pending list after emitting. Unresolvable
      # internal destinations are dropped with a warning.
      def flush(page, structure_tree: nil, anchor_pages: nil)
        return if @pending_links.empty?

        annots = @pending_links.filter_map do |link|
          build_link_annot(link, page,
                           structure_tree: structure_tree,
                           anchor_pages: anchor_pages)
        end
        @pending_links.clear
        return if annots.empty?

        existing = page.value[:Annots]
        if existing.is_a?(Array)
          existing.concat(annots)
        else
          page.value[:Annots] = annots
        end
        page.value[:Tabs] ||= :S
      end

      private

      def validate_target!(uri, dest)
        has_uri = !uri.nil? && !uri.to_s.empty?
        has_dest = !dest.nil? && !dest.to_s.empty?
        return if has_uri ^ has_dest

        raise RenderError, 'link annotation requires exactly one of uri: or dest:'
      end

      def build_link_annot(link, page, structure_tree:, anchor_pages:)
        action = link_action(link, anchor_pages)
        return nil unless action

        key = if link.struct_entry && structure_tree
                structure_tree.next_struct_parent_key
              end
        dict = {
          Type: :Annot, Subtype: :Link,
          Rect: link_rect(link),
          Border: [0, 0, 0],
          F: FLAG_PRINT,
          A: Eikogram::Pdf::Model::Reference.new(action.oid, action.gen)
        }
        dict[:StructParent] = key if key
        annot = @document.add(dict,
                              type: Eikogram::Pdf::Model::Cos::Dictionary)
        if key
          structure_tree.attach_annotation(
            link.struct_entry, annot_ref: annot.ref, page_ref: page.ref, key: key
          )
        end
        annot.ref
      end

      def link_rect(link)
        [link.x, link.y, link.x + link.width, link.y + link.height]
      end

      def link_action(link, anchor_pages)
        if link.dest
          page_ref = destination_page_ref(link.dest, anchor_pages)
          return nil unless page_ref

          @document.add(
            { S: :GoTo, D: [page_ref, :Fit] },
            type: Eikogram::Pdf::Model::Cos::Dictionary
          )
        else
          @document.add(
            { S: :URI, URI: link.uri },
            type: Eikogram::Pdf::Model::Cos::Dictionary
          )
        end
      end

      def destination_page_ref(anchor, anchor_pages)
        page_number = anchor_pages && anchor_pages[anchor.to_s]
        page = page_number && @document.pages[page_number.to_i - 1]
        unless page
          Arrolio::Logger.warn "link destination not resolved: #{anchor}"
          return nil
        end
        page.ref
      end
    end
  end
end
