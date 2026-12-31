# frozen_string_literal: true

module Arrolio
  module Conformance
    # Read-only view handed to rule checks. A view wraps either a
    # rendered PDF document (Eikogram::Pdf::Document) or a PSM layout
    # Hash; page views narrow the target to one page.
    class View
      attr_reader :target, :kind, :location, :page, :page_index, :document_view

      def self.for(target)
        case target
        when Eikogram::Pdf::Document
          new(target: target, kind: :pdf, location: Location.document)
        when Hash
          new(target: target, kind: :layout, location: Location.document)
        else
          raise ConformanceError, "unsupported conformance target #{target.class}"
        end
      end

      def initialize(target:, kind:, location:, page: nil, page_index: nil,
                     document_view: nil)
        @target = target
        @kind = kind
        @location = location
        @page = page
        @page_index = page_index
        @document_view = document_view || self
        @features = nil
        @page_views = nil
      end

      def pdf? = kind == :pdf
      def layout? = kind == :layout

      def features
        @document_view.features_for_document
      end

      def features_for_document
        @features ||= FeatureExtractor.new(target, kind: kind).to_h
      end

      def pdf_document
        @document_view.target
      end

      def layout
        @document_view.target
      end

      def pages
        @document_view.document_pages
      end

      def document_pages
        return @document_pages if defined?(@document_pages) && @document_pages

        @document_pages = if pdf?
                            target.pages.to_a
                          else
                            normalize_layout_pages(target)
                          end
      end

      def page_views
        @page_views ||= pages.each_with_index.map do |page, index|
          View.new(target: page, kind: kind,
                   location: Location.page(index + 1),
                   page: page, page_index: index,
                   document_view: @document_view)
        end
      end

      def layout_page_hash
        return @page if @page.is_a?(Hash)

        ((@page || {}).to_h.transform_keys(&:to_s))
      end

      private

      def normalize_layout_pages(hash)
        value = hash['pages'] || hash[:pages] || []
        Array(value)
      end
    end
  end
end
