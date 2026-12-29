# frozen_string_literal: true

module Arrolio
  module Renderer
    class Pdf
      # Extracted concern: tagged-PDF (PDF/UA-2) wiring. Every content
      # block becomes a marked-content sequence (BDC/EMC with /MCID)
      # backed by a StructureTreeBuilder entry, decorative drawing is
      # wrapped as /Artifact marked content, images carry /Alt through
      # AccessibilityTagger, and the anchor box → page map resolves
      # internal link destinations. #finish_tagging attaches
      # /StructTreeRoot, /ParentTree, /Lang and /ViewerPreferences.
      module Tagging
        DEFAULT_LANGUAGE = 'en'

        def prepare_tagging(pages, context, metadata)
          @structure_tree = StructureTreeBuilder.new(@document)
          @accessibility = AccessibilityTagger.new(@document)
          @anchor_pages = scan_anchor_pages(pages)
          @heading_roles = heading_roles(context)
          @document_language = metadata_language(metadata)
          @current_struct_entry = nil
        end

        def finish_tagging
          @structure_tree.build(lang: @document_language)
        end

        def tagged_text(canvas, box, role: nil, &)
          tagged_content(canvas,
                         type: role || text_box_role(box),
                         text: box_text(box),
                         id: box.data[:anchor_id], &)
        end

        def tagged_image(canvas, box, &)
          tagged_content(canvas, type: :figure, alt: box.data[:alt],
                                 id: box.data[:anchor_id], &)
        end

        def tagged_content(canvas, type:, text: nil, alt: nil, id: nil, &)
          entry = @structure_tree.record(type: type,
                                         page_number: @current_page_number,
                                         text: text, alt: alt, id: id)
          props = @accessibility.marked_content_properties(
            mcid: entry.mcid, alt_text: alt
          )
          with_structure_entry(entry) do
            canvas.marked_content(@structure_tree.marked_content_tag(entry), props, &)
          end
          entry
        end

        # Wraps decorative drawing (rules, backgrounds, headers,
        # footers, logos) in /Artifact marked content so assistive
        # technology skips it.
        def marked_artifact(canvas, type = nil, &)
          canvas.artifact(type, &)
        end

        private

        def with_structure_entry(entry)
          previous = @current_struct_entry
          @current_struct_entry = entry
          yield
        ensure
          @current_struct_entry = previous
        end

        # Anchor id → 1-based page number, built from the Output::Page
        # boxes before rendering so forward link targets resolve.
        def scan_anchor_pages(pages)
          anchors = {}
          pages.each do |page|
            page.each_box do |box|
              anchor = box.data[:anchor_id]
              next if anchor.nil? || anchor.to_s.empty?

              anchors[anchor.to_s] = page.number
            end
          end
          anchors
        end

        def heading_roles(context)
          entries = context&.heading_entries
          return {} unless entries&.any?

          entries.each_with_object({}) do |entry, roles|
            id = entry[:id]
            next if id.nil? || id.to_s.empty?

            roles[id.to_s] = heading_role(entry[:level] || 1)
          end
        end

        def heading_role(level)
          :"heading#{level.to_i.clamp(1, 6)}"
        end

        def text_box_role(box)
          role = box.data[:role]
          return role if role

          anchor = box.data[:anchor_id]
          (anchor && @heading_roles[anchor.to_s]) || :paragraph
        end

        # Plain text of a placed text box, recorded on the structure
        # entry for lookup/diagnostics.
        def box_text(box)
          case box.kind
          when :rotated_text
            box.data[:text].to_s
          else
            Array(box.data[:lines]).flat_map do |line|
              line.placed_runs.map { |placed| placed.run.text.to_s }
            end.join
          end
        end

        def metadata_language(metadata)
          lang = metadata[:lang] || metadata['lang'] ||
                 metadata[:language] || metadata['language']
          lang = lang.to_s
          lang.empty? ? DEFAULT_LANGUAGE : lang
        end
      end
    end
  end
end
