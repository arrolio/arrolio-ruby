# frozen_string_literal: true

module Arrolio
  module Renderer
    # Builds a PDF structure tree (/StructTreeRoot) for PDF/UA
    # compliance. The renderer records one entry per marked-content
    # block as it draws the page; #build then emits:
    #
    #   * a PDF 2.0 standard structure namespace and a /Document root
    #     structure element (ISO 32000-2 s14.8.6),
    #   * one /StructElem per block, parented to the /Document element or
    #     to an open container (Table/TR/L/LI), with /Pg and /K (the MCID,
    #     plus /OBJR kids for annotations enclosed by the block),
    #   * a /ParentTree number tree mapping each page's /StructParents
    #     key to its MCID-indexed element array, and each annotation's
    #     /StructParent key to its enclosing element,
    #   * catalog /StructTreeRoot, /MarkInfo /Marked, /Lang and
    #     /ViewerPreferences /DisplayDocTitle.
    #
    # The structure types follow the PDF 2.0 namespace for PDF/UA-2
    # (Footnote -> FENote, unlevelled H -> H1); legacy types without a
    # PDF 2.0 counterpart stay in the default namespace.
    class StructureTreeBuilder
      # Standard PDF structure types from PDF 1.7 Table 10.20.
      STRUCT_TYPES = {
        document: :Document,
        part: :Part,
        section: :Sect,
        heading: :H,
        heading1: :H1,
        heading2: :H2,
        heading3: :H3,
        heading4: :H4,
        heading5: :H5,
        heading6: :H6,
        paragraph: :P,
        text: :P,
        table: :Table,
        table_row: :TR,
        table_head: :THead,
        table_body: :TBody,
        table_foot: :TFoot,
        table_header: :TH,
        table_data: :TD,
        list: :L,
        list_item: :LI,
        list_label: :Lbl,
        figure: :Figure,
        caption: :Caption,
        footnote: :Footnote,
        formula: :Formula,
        form: :Form,
        form_field: :Form,
        link: :Link,
        span: :Span,
        quote: :BlockQuote,
        code: :Code,
        annotation: :Note
      }.freeze

      # PDF 2.0 standard structure namespace (ISO 32000-2 s14.8.6).
      PDF2_STRUCTURE_NAMESPACE = 'http://iso.org/pdf2/ssn'
      DEFAULT_LANGUAGE = 'en'

      # PDF 1.7 types that map to a different PDF 2.0 standard type.
      PDF2_TYPE_MAP = { Footnote: :FENote, H: :H1 }.freeze

      # Types with no PDF 2.0 standard namespace equivalent: they stay
      # in the default (PDF 1.7) structure namespace.
      LEGACY_TYPES = [:BlockQuote, :Code].freeze

      # Container node in the structure hierarchy (Table/TR/L/LI). It has
      # no marked-content sequence of its own; its /K holds child refs.
      Container = Struct.new(:type, :page_number, :id, :children,
                             keyword_init: true)

      # Internal structure entry record.
      StructEntry = Struct.new(:type, :page_number, :mcid, :text, :alt,
                               :actual_text, :id, :scope, :headers,
                               keyword_init: true)

      attr_reader :document, :entries, :containers

      def initialize(document)
        @document = document
        @entries = []
        @containers = []
        @root_items = []
        @container_stack = []
        @header_links = []
        @next_mcids = Hash.new(0)
        @annotation_links = {}
        @annotation_parents = {}
        @next_parent_key = nil
        @struct_elements = {}
        @struct_elements_by_id = {}
        @page_first_elements = {}
        @namespace_ref = nil
        @document_element = nil
        @parent_tree_ref = nil
        @root = nil
      end

      # Records a structure element for a content block.
      # +type:+ one of STRUCT_TYPES keys.
      # +page_number:+ the page where the content appears.
      # +text:+ optional text content for the block.
      # +alt:+ optional alt text for non-text content.
      # +actual_text:+ optional replacement text for the block.
      # +id:+ optional anchor id (outline structure-destination lookup).
      # +scope:+ optional TH SCOPE (Column/Row/Both).
      # +headers:+ optional array of header cell ids for TD/TH /Headers.
      def record(type:, page_number:, text: nil, alt: nil, actual_text: nil,
                 id: nil, scope: nil, headers: nil)
        page_number = page_number.to_i
        entry = StructEntry.new(
          type: struct_type_for(type),
          page_number: page_number,
          mcid: @next_mcids[page_number],
          text: text,
          alt: alt,
          actual_text: actual_text,
          id: id,
          scope: scope,
          headers: headers
        )
        @entries << entry
        @next_mcids[page_number] += 1
        attach_item(entry)
        entry
      end

      # Records a structure element backed only by an object reference
      # (e.g. a form widget or annotation) with no marked-content MCID.
      def record_object(type:, page_number:, alt: nil, id: nil)
        entry = StructEntry.new(
          type: struct_type_for(type), page_number: page_number.to_i,
          mcid: nil, alt: alt, id: id, scope: nil, headers: nil
        )
        @entries << entry
        attach_item(entry)
        entry
      end

      def attach_item(item)
        if @container_stack.empty?
          @root_items << item
        else
          @container_stack.last.children << item
        end
      end

      # Opens a structural container (Table/TR/L/LI). Children recorded
      # while the container is open become its /K entries.
      def begin_container(type:, page_number: nil, id: nil)
        container = Container.new(
          type: struct_type_for(type), page_number: page_number&.to_i,
          id: id, children: []
        )
        @containers << container
        if @container_stack.empty?
          @root_items << container
        else
          @container_stack.last.children << container
        end
        @container_stack << container
        container
      end

      def end_container
        @container_stack.pop
      end

      def container_depth
        @container_stack.length
      end

      # Builds and attaches the /StructTreeRoot to the document
      # catalog. Returns the root reference (the root dictionary
      # object) or nil if no entries were recorded.
      def build(lang: DEFAULT_LANGUAGE)
        return nil if @entries.empty?
        return @root if @root

        @document.version = '2.0'
        page_objects = @document.pages.to_a
        @namespace_ref = add_namespace
        @document_element = add_document_element
        per_page = populate_elements(page_objects)
        @parent_tree_ref = add_parent_tree(per_page, page_objects)
        @root = add_struct_tree_root(lang)
      end

      def count
        @entries.length
      end

      def empty?
        @entries.empty?
      end

      # Allocates the next /StructParent key for an annotation. Page
      # structure keys occupy 0...(page count); annotation keys follow.
      def next_struct_parent_key
        @next_parent_key ||= @document.pages.count
        key = @next_parent_key
        @next_parent_key += 1
        key
      end

      # Associates an annotation object with the structure element of
      # the marked-content block that encloses it: the element gets an
      # /OBJR kid and the parent tree maps +key+ to the element.
      def attach_annotation(entry, annot_ref:, page_ref:, key:)
        (@annotation_links[entry] ||= []) << { obj: annot_ref, pg: page_ref }
        @annotation_parents[key] = entry
      end

      # Structure element reference for an anchor id, for outline /SD
      # structure destinations.
      def struct_element_ref(id)
        return nil if id.nil? || id.to_s.empty?

        @struct_elements_by_id[id.to_s]
      end

      # First structure element reference on a page (1-based number).
      def first_element_ref_for_page(page_number)
        @page_first_elements[page_number.to_i]
      end

      # The /Document root structure element reference.
      def document_element_ref
        @document_element && ref_for(@document_element)
      end

      # Marked-content tag for an entry: the PDF 2.0 structure type
      # (legacy H and Footnote map to H1 and FENote).
      def marked_content_tag(entry)
        pdf2_type(entry.type)
      end

      private

      def struct_type_for(type)
        STRUCT_TYPES.fetch(type, :P)
      end

      def add_namespace
        namespace = @document.add(
          { Type: :Namespace, NS: PDF2_STRUCTURE_NAMESPACE },
          type: Eikogram::Pdf::Model::Cos::Dictionary
        )
        ref_for(namespace)
      end

      def add_document_element
        @document.add(
          { Type: :StructElem, S: :Document, NS: @namespace_ref, K: [] },
          type: Eikogram::Pdf::Model::Cos::Dictionary
        )
      end

      def populate_elements(page_objects)
        per_page = Hash.new { |hash, key| hash[key] = {} }
        @root_items.each do |item|
          ref = populate_item(item, page_objects, per_page, @document_element)
          @document_element.value[:K] << ref
        end
        resolve_headers
        per_page
      end

      def populate_item(item, page_objects, per_page, parent)
        if item.is_a?(Container)
          populate_container(item, page_objects, per_page, parent)
        else
          populate_entry(item, page_objects, per_page, parent)
        end
      end

      def populate_container(container, page_objects, per_page, parent)
        dict = {
          Type: :StructElem,
          S: pdf2_type(container.type),
          P: ref_for(parent),
          K: []
        }
        dict[:NS] = @namespace_ref if pdf2_namespace?(container.type)
        page = container.page_number && page_objects[container.page_number - 1]
        dict[:Pg] = ref_for(page) if page
        elem = @document.add(dict, type: Eikogram::Pdf::Model::Cos::Dictionary)
        ref = ref_for(elem)
        @struct_elements_by_id[container.id.to_s] = ref if container.id
        container.children.each do |child|
          elem.value[:K] << populate_item(child, page_objects, per_page, elem)
        end
        ref
      end

      def populate_entry(entry, page_objects, per_page, parent)
        page = page_objects[entry.page_number - 1]
        elem = build_struct_elem(entry, page, parent)
        elem_ref = ref_for(elem)
        @struct_elements[entry] = elem_ref
        @struct_elements_by_id[entry.id.to_s] = elem_ref if entry.id
        @page_first_elements[entry.page_number] ||= elem_ref
        unless entry.mcid.nil?
          per_page[entry.page_number - 1][entry.mcid] = elem_ref
        end
        @header_links << [elem, entry.headers] if entry.headers && !entry.headers.empty?
        elem_ref
      end

      def resolve_headers
        @header_links.each do |elem, ids|
          refs = Array(ids).filter_map do |id|
            @struct_elements_by_id[id.to_s]
          end
          elem.value[:Headers] = refs unless refs.empty?
        end
      end

      def build_struct_elem(entry, page, parent)
        dict = {
          Type: :StructElem,
          S: pdf2_type(entry.type),
          P: ref_for(parent),
          K: kids_for(entry)
        }
        dict[:NS] = @namespace_ref if pdf2_namespace?(entry.type)
        dict[:Pg] = ref_for(page) if page
        alt = alt_value(entry)
        dict[:Alt] = alt unless alt.nil?
        unless entry.actual_text.nil? || entry.actual_text.to_s.empty?
          dict[:ActualText] = entry.actual_text.to_s
        end
        dict[:Scope] = entry.scope.to_sym if entry.scope
        @document.add(dict, type: Eikogram::Pdf::Model::Cos::Dictionary)
      end

      def kids_for(entry)
        links = @annotation_links[entry] || []
        kids = entry.mcid.nil? ? [] : [entry.mcid]
        return entry.mcid if links.empty? && entry.mcid

        links.each do |link|
          objr = { Type: :OBJR, Obj: link[:obj] }
          objr[:Pg] = link[:pg] if link[:pg]
          kids << objr
        end
        kids.empty? ? nil : kids
      end

      def alt_value(entry)
        alt = entry.alt.to_s
        return alt unless alt.empty?
        return '' if entry.type == :Figure

        nil
      end

      def pdf2_type(type)
        PDF2_TYPE_MAP.fetch(type, type)
      end

      def pdf2_namespace?(type)
        !LEGACY_TYPES.include?(type)
      end

      def add_parent_tree(per_page, page_objects)
        nums = []
        per_page.keys.sort.each do |page_index|
          next if page_index.negative?

          mcids = per_page[page_index]
          next if mcids.empty?

          nums << page_index
          nums << parent_array(mcids)
          page = page_objects[page_index]
          page.value[:StructParents] = page_index if page
        end
        @annotation_parents.keys.sort.each do |key|
          nums << key
          nums << @struct_elements[@annotation_parents[key]]
        end
        parent_tree = @document.add(
          { Nums: nums },
          type: Eikogram::Pdf::Model::Cos::Dictionary
        )
        ref_for(parent_tree)
      end

      # The parent-tree array for one page, indexed by MCID.
      def parent_array(mcids)
        array = Array.new(mcids.keys.max + 1)
        mcids.each { |mcid, elem_ref| array[mcid] = elem_ref }
        array
      end

      def add_struct_tree_root(lang)
        @document_element.value[:Lang] = lang.to_s unless lang.nil? || lang.to_s.empty?
        root = @document.add(
          {
            Type: :StructTreeRoot,
            K: ref_for(@document_element),
            ParentTree: @parent_tree_ref,
            ParentTreeNextKey: @next_parent_key || @document.pages.count,
            Namespaces: [@namespace_ref]
          },
          type: Eikogram::Pdf::Model::Cos::Dictionary
        )
        attach_catalog(root, lang)
        root
      end

      def attach_catalog(root, lang)
        catalog = @document.catalog
        catalog.value[:StructTreeRoot] = ref_for(root)
        catalog.value[:MarkInfo] = { Marked: true }
        catalog.value[:Lang] = lang.to_s unless lang.nil? || lang.to_s.empty?
        catalog.value[:ViewerPreferences] = { DisplayDocTitle: true }
      end

      def ref_for(obj)
        Eikogram::Pdf::Model::Reference.new(obj.oid, obj.gen)
      end
    end
  end
end
