# frozen_string_literal: true

module Arrolio
  module TocBuilder
    module_function

    def build_flowables(context, layout_spec, rules: {}, exclude_page: nil)
      styles = rules.fetch('styles', {})
      entries = filter_entries(context.heading_entries, rules, exclude_page)
      entries.map do |entry|
        number = entry[:number]
        title = entry[:title].to_s
        label = number ? "#{number} #{title}" : title
        style_id = style_id_for(entry[:level], styles)
        style = layout_spec.resolve_style(style_id)
        Flowables::TocLineFlowable.new(
          label,
          entry[:page_number],
          level: entry[:level] || 1,
          style: style
        )
      end
    end

    # The ToC lists a bounded depth (flavor `toc.max_level`, unbounded
    # when absent) and never lists an entry that lands on the ToC page
    # itself (the Contents title heading).
    def filter_entries(entries, rules, exclude_page)
      max_level = rules['max_level']
      list = max_level ? entries.select { |entry| entry[:level].to_i <= max_level.to_i } : entries
      return list unless exclude_page

      list.reject { |entry| entry[:page_number] == exclude_page }
    end

    def style_id_for(level, styles)
      key = level.to_i >= 2 ? 'sub' : 'entry'
      default_style = key == 'sub' ? 'toc_entry_sub' : 'toc_entry'
      (styles[key] || default_style).to_sym
    end
  end
end
