# frozen_string_literal: true

module Arrolio
  module Renderer
    # Builds the PDF /Outlines tree from FlowContext#heading_entries.
    # Entries nest by heading level (siblings for equal levels, children
    # for deeper levels), exactly like the native engine. Each item's
    # /Dest points at its page, and — when a structure tree is supplied
    # — also carries a structure destination (/SD) targeting the
    # heading's structure element (PDF/UA-2). Called by Renderer::Pdf
    # AFTER all pages have been emitted (so page refs exist).
    class OutlineBuilder
      Node = Struct.new(:title, :page_index, :level, :id, :parent, :children,
                        :prev, :next, keyword_init: true)

      attr_reader :document, :entries, :pages, :structure

      def initialize(document:, entries:, pages:, structure: nil)
        @document = document
        @entries = entries
        @pages = pages
        @structure = structure
      end

      def build
        nodes = build_nodes
        return nil if nodes.empty?

        root = document.add(
          { Type: :Outlines },
          type: Eikogram::Pdf::Model::Cos::Dictionary
        )
        items = nodes.map { |node| add_item(node) }
        nodes.each_with_index do |node, index|
          wire_item(node, items[index], nodes, items, root)
        end
        roots = nodes.each_index.select { |index| nodes[index].parent.nil? }
        root.value[:First] = ref_for(items[roots.first])
        root.value[:Last] = ref_for(items[roots.last])
        root.value[:Count] = nodes.length
        document.catalog.value[:Outlines] = ref_for(root)
        root
      end

      private

      def build_nodes
        nodes = []
        roots = []
        stack = []
        entries.each do |entry|
          page_index = entry_page_index(entry)
          next unless page_index

          level = (entry[:level] || 1).to_i
          stack.pop while stack.any? && nodes[stack.last].level >= level
          nodes << Node.new(
            title: outline_title(entry),
            page_index: page_index,
            level: level,
            id: entry[:id],
            parent: stack.last,
            children: []
          )
          index = nodes.length - 1
          if stack.last
            nodes[stack.last].children << index
          else
            roots << index
          end
          stack.push(index)
        end
        link_siblings(nodes, roots)
        nodes.each { |node| link_siblings(nodes, node.children) }
        nodes
      end

      def link_siblings(nodes, siblings)
        siblings.each_cons(2) do |previous, following|
          nodes[previous].next = following
          nodes[following].prev = previous
        end
      end

      def entry_page_index(entry)
        page_number = entry[:page_number].to_i
        return nil if page_number < 1

        index = page_number - 1
        pages[index] ? index : nil
      end

      def outline_title(entry)
        number = entry[:number].to_s
        title = entry[:title].to_s
        text = number.empty? ? title : "#{number} #{title}"
        text.encode('UTF-8', invalid: :replace, undef: :replace)
      end

      def add_item(node)
        document.add(
          { Type: :Outlines, Title: node.title },
          type: Eikogram::Pdf::Model::Cos::Dictionary
        )
      end

      def wire_item(node, item, nodes, items, root)
        item.value[:Parent] = ref_for(node.parent ? items[node.parent] : root)
        item.value[:Prev] = ref_for(items[node.prev]) if node.prev
        item.value[:Next] = ref_for(items[node.next]) if node.next
        item.value[:Dest] = destination(node)
        return if node.children.empty?

        item.value[:First] = ref_for(items[node.children.first])
        item.value[:Last] = ref_for(items[node.children.last])
        item.value[:Count] = descendant_count(node, nodes)
      end

      def descendant_count(node, nodes)
        node.children.sum { |child| 1 + descendant_count(nodes[child], nodes) }
      end

      def destination(node)
        page_destination = [ref_for(pages[node.page_index]), :XYZ, 0,
                            page_height(node.page_index), nil]
        target = structure_target(node)
        return page_destination unless target

        { D: page_destination, SD: [target, :Fit] }
      end

      def structure_target(node)
        return nil unless structure

        structure.struct_element_ref(node.id) ||
          structure.first_element_ref_for_page(node.page_index + 1) ||
          structure.document_element_ref
      end

      def page_height(page_index)
        page = pages[page_index]
        return 800.0 unless page

        box = page.value[:MediaBox]
        return 800.0 if box.nil?

        values = box.is_a?(Array) ? box : box.to_a
        top = values[3]
        top ? top.to_f : 800.0
      end

      def ref_for(obj)
        Eikogram::Pdf::Model::Reference.new(obj.oid, obj.gen)
      end
    end
  end
end
