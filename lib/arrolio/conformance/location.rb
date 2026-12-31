# frozen_string_literal: true

module Arrolio
  module Conformance
    Location = Struct.new(:kind, :page_number, :node_id, :path, keyword_init: true) do
      def self.document = new(kind: :document)
      def self.page(number) = new(kind: :page, page_number: number)

      def self.item(kind, page_number: nil, node_id: nil, path: nil)
        new(kind: kind, page_number: page_number, node_id: node_id, path: path)
      end

      def to_s
        parts = [kind]
        parts << "page #{page_number}" if page_number
        parts << "node #{node_id}" if node_id
        parts << path if path
        parts.join(' ')
      end

      def to_h
        { kind: kind, page_number: page_number, node_id: node_id, path: path }.compact
      end
    end
  end
end
