# frozen_string_literal: true

module Arrolio
  module Renderer
    class Pdf
      # Adds AcroForm widgets for Content::FormField entries after the
      # pages exist. Uses eikogram-pdf's Document::Form facade for
      # text/checkbox/choice fields; radio groups and signature fields
      # are built directly on the catalog /AcroForm dictionary.
      module Forms
        TRUTHY = ['true', '1', 'yes', 'on', 'checked'].freeze

        def add_form_fields(form_fields)
          return if form_fields.empty?

          @document.form.enable!
          radio_groups = form_fields.select(&:radio?).group_by(&:name)
          form_fields.reject(&:radio?).each do |field|
            page = form_page(field.page_number)
            next unless page

            add_form_field(field, page)
          end
          radio_groups.each_value { |fields| add_radio_fields(fields) }
          tag_form_fields
        rescue StandardError => e
          Arrolio::Logger.warn "form field rendering failed: #{e.class}: #{e.message[0, 80]}"
        end

        private

        def tag_form_fields
          return unless @structure_tree && @pdf_pages

          @pdf_pages.each_with_index do |page, index|
            tag_page_widgets(page, index + 1)
          end
        end

        def tag_page_widgets(page, page_number)
          Array(page.value[:Annots]).each do |ref|
            annot = @document.resolve(ref)
            next unless annot
            next unless annot.value[:Subtype].to_s.delete_prefix('/') == 'Widget'
            next unless annot.value[:StructParent].nil?

            tag_form_widget(annot, page, page_number)
          end
        end

        def tag_form_widget(annot, page, page_number)
          name = annot.value[:T].to_s
          annot.value[:TU] ||= name
          alt = annot.value[:TU].to_s
          entry = @structure_tree.record_object(
            type: :form, page_number: page_number, alt: alt,
            id: "form-#{name}"
          )
          key = @structure_tree.next_struct_parent_key
          annot.value[:StructParent] = key
          @structure_tree.attach_annotation(
            entry, annot_ref: Eikogram::Pdf::Model::Reference.new(annot.oid, annot.gen),
                   page_ref: page.ref, key: key
          )
        end

        def form_page(page_number)
          @pdf_pages[page_number - 1]
        end

        def form_rect(field)
          [field.x, field.y, field.x + field.width, field.y + field.height]
        end

        def add_form_field(field, page)
          if field.signature?
            add_signature_field(field, page)
          elsif field.choice?
            @document.form.add_combo(field.name, page: page, rect: form_rect(field),
                                                 options: field.options,
                                                 value: field.value&.to_s)
          elsif field.checkbox?
            @document.form.add_checkbox(field.name, page: page, rect: form_rect(field),
                                                    checked: checked_value(field))
          else
            @document.form.add_text_field(field.name, page: page, rect: form_rect(field),
                                                      value: field.value&.to_s)
          end
        end

        def checked_value(field)
          return field.checked unless field.checked.nil?

          TRUTHY.include?(field.value.to_s.strip.downcase)
        end

        def add_signature_field(field, page)
          widget = @document.add(
            { Type: :Annot, Subtype: :Widget, FT: :Sig, T: field.name,
              Rect: form_rect(field), P: page.ref,
              F: 4 },
            type: Eikogram::Pdf::Model::Type::Annotation
          )
          append_widget_to_page(page, widget)
          @document.catalog.value[:AcroForm][:Fields] << widget.ref
          @document.catalog.value[:AcroForm][:SigFlags] = 3
          widget
        end

        # Radio group: one parent field carrying /Kids widgets with the
        # same name; each widget's export value is the field value.
        def add_radio_fields(fields)
          enable_acroform
          group_name = fields.first.name
          selected = fields.find { |f| f.checked == true }&.value&.to_s
          parent = @document.add(
            { FT: :Btn, Ff: 0x8000, T: group_name,
              V: selected ? selected.to_sym : :Off, Kids: [] },
            type: Eikogram::Pdf::Model::Cos::Dictionary
          )
          fields.each do |field|
            page = form_page(field.page_number)
            next unless page

            widget = @document.add(
              { Type: :Annot, Subtype: :Widget, Rect: form_rect(field),
                P: page.ref, Parent: parent.ref, FT: :Btn, Ff: 0x8000,
                T: group_name,
                AS: field.value.to_s == selected ? field.value.to_s.to_sym : :Off },
              type: Eikogram::Pdf::Model::Type::Annotation
            )
            parent.value[:Kids] << widget.ref
            append_widget_to_page(page, widget)
          end
          @document.catalog.value[:AcroForm][:Fields] << parent.ref
          parent
        end

        def enable_acroform
          @document.form.enable!
        end

        def append_widget_to_page(page, widget)
          annots = page.value[:Annots]
          if annots.nil?
            page.value[:Annots] = [widget.ref]
          elsif annots.is_a?(Array)
            annots << widget.ref
          else
            page.value[:Annots] = [annots, widget.ref]
          end
        end
      end
    end
  end
end
