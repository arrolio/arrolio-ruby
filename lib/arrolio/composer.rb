# frozen_string_literal: true

require 'pathname'

module Arrolio
  # High-level document composition API (TODO 50):
  #
  #   Arrolio.compose("out.pdf", preset: :technical_report) do |doc|
  #     doc.page_size = :A4
  #     doc.margins = 25
  #     doc.heading "Introduction"
  #     doc.text "Hello, World!"
  #   end
  #
  # Content accumulates as a section tree and is rendered through the
  # normal Content + LayoutSpec + Engine + Renderer pipeline.
  class Composer
    attr_reader :metadata, :sections

    FLOW_RULES = {
      'page_sequences' => [{ 'role' => 'body' }],
      'section' => {},
      'paragraph' => { 'space_after' => 8.0 },
      'figure' => { 'caption_gap' => 6.0, 'space_after' => 12.0 },
      'image' => { 'max_display_width' => 400.0 },
      'table' => {},
      'list' => {
        'geometry' => {
          'marker_indent' => 0.0, 'marker_width' => 18.0,
          'body_indent' => 6.0, 'item_margin' => 4.0,
          'last_item_margin' => 4.0
        }
      }
    }.freeze

    def initialize(target = nil, io: nil, preset: :technical_report,
                   metadata: {}, overrides: {}, **_options)
      if io.nil? && (target.is_a?(IO) || target.is_a?(StringIO))
        @io = target
        @target = nil
      else
        @target = target
        @io = io
      end
      @metadata = metadata.dup
      @layout_hash = Style::Presets.template_hash(preset, overrides: overrides)
      @sections = []
      @stack = []
    end

    def page_size=(value)
      @layout_hash['page_templates'].each_value { |t| t['page_size'] = value }
    end

    def margins=(value)
      @layout_hash['page_templates'].each_value { |t| t['margins'] = value }
    end

    def heading(text, level: 1, number: nil, id: nil)
      node = { title: text.to_s, level: level.to_i, number: number.to_s,
               id: id, children: [] }
      node[:number] = nil if number.nil?
      @stack.pop while @stack.any? && @stack.last[:level] >= node[:level]
      if @stack.empty?
        @sections << node
      else
        @stack.last[:children] << node
      end
      @stack << node
      yield self if block_given?
      @stack.pop if @stack.last.equal?(node)
      self
    end

    def text(str = nil, style_id: :body, id: nil, &block)
      runs = if block
               Content::ParagraphBuilder.new.runs(&block)
             else
               [Content::InlineRun.new(str.to_s, style_id: :inline)]
             end
      current_children << Content::Paragraph.new(runs, style_id: style_id, id: id)
      self
    end

    alias paragraph text

    def list(items = [], kind: :bullet, id: nil, &block)
      collected = collect_list_items(items, &block)
      entries = collected.map do |item|
        content = item.is_a?(String) || item.is_a?(Numeric) ? [item.to_s] : Array(item)
        Content::List::Item.new(
          content.map do |piece|
            Content::Paragraph.new(
              [Content::InlineRun.new(piece.to_s, style_id: :inline)], style_id: :body
            )
          end
        )
      end
      current_children << Content::List.new(entries, kind: kind, id: id)
      self
    end

    def table(header: [], body: [], column_widths: nil, caption: nil, id: nil)
      rows = lambda do |row|
        row.map do |cell|
          cell.is_a?(Content::Table::Cell) ? cell : cell_from(cell)
        end
      end
      cap = if caption
  Content::Paragraph.new(
        [Content::InlineRun.new(caption.to_s, style_id: :inline)], style_id: :body
      )
else
  nil
end
      current_children << Content::Table.new(
        header: header.map(&rows), body: body.map(&rows),
        column_widths: column_widths, caption: cap, id: id
      )
      self
    end

    def image(src, width: nil, height: nil, alt: nil, id: nil)
      current_children << Content::Image.new(
        src, width: width, height: height, alt: alt, id: id
      )
      self
    end

    def page_break
      current_children << Content::PageBreak.new
      self
    end

    def compose(&block)
      block&.call(self)
      render
    end

    def render
      content = Content::Document.new(metadata: metadata, sections: build_sections)
      layout = LayoutSpec::Loader.build_from_hash(@layout_hash)
      builder = GenericFlowBuilder.new(
        layout_spec: layout, rules: FLOW_RULES,
        asset_resolver: AssetResolver.new(base_dirs: [Dir.pwd])
      )
      flowables = builder.build(content)
      pages = Engine::Paged.new(layout_spec: layout, flowables: flowables).layout
      write_pdf(pages, layout)
    end

    private

    def current_children
      @stack.last ? @stack.last[:children] : implicit_section[:children]
    end

    def implicit_section
      unless @sections.last && @sections.last[:implicit]
        @sections << { title: nil, level: 1, number: nil, id: nil,
                       children: [], implicit: true }
      end
      @sections.last
    end

    def collect_list_items(items)
      return items if items.any? || !block_given?

      collector = ListCollector.new
      yield collector
      collector.items
    end

    def cell_from(cell)
      return cell if cell.is_a?(Content::Table::Cell)

      style = :table_cell
      Content::Table::Cell.new(
        [Content::Paragraph.new(
          [Content::InlineRun.new(cell.to_s, style_id: :inline)], style_id: style
        )], style_id: style
      )
    end

    def build_sections
      @sections.map { |node| build_section(node) }
    end

    def build_section(node)
      level = node[:level].to_i
      Content::Section.new(
        title: node[:title], level: level, number: node[:number], id: node[:id],
        style_id: :section_body, title_style_id: :"heading_#{level}",
        children: node[:children].map do |child|
          child.is_a?(Hash) ? build_section(child) : child
        end
      )
    end

    def write_pdf(pages, layout)
      renderer = Renderer::Pdf.new
      if @io.is_a?(IO) || @io.is_a?(StringIO)
        renderer.render(pages, io: @io, metadata: metadata, layout_spec: layout)
        @io
      elsif @target.is_a?(String) || @target.is_a?(Pathname)
        File.open(@target.to_s, 'wb') do |file|
          renderer.render(pages, io: file, metadata: metadata, layout_spec: layout)
        end
        @target.to_s
      else
        io = StringIO.new
        renderer.render(pages, io: io, metadata: metadata, layout_spec: layout)
        io.string
      end
    end

    # Accumulates items for block-form lists: doc.list { |l| l.item "a" }.
    class ListCollector
      attr_reader :items

      def initialize
        @items = []
      end

      def item(content, marker: nil)
        @items << (marker ? [content, marker] : content)
      end
    end
  end
end
