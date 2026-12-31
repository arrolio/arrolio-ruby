# frozen_string_literal: true

require 'yaml'

module Arrolio
  class ConfigDrivenPipeline
    attr_reader :flavor_dir, :layout_spec, :adapter_rules, :flow_rules, :manifest, :strict

    def self.render(xml, io:, flavor_dir:, input_path: nil,
                    extra_image_dirs: [], logo_path: nil, metadata: {},
                    strict: false, context: nil, conformance: nil,
                    signature: nil, provenance: nil)
      new(
        flavor_dir: flavor_dir,
        input_path: input_path,
        extra_image_dirs: extra_image_dirs,
        logo_path: logo_path,
        strict: strict,
        context: context
      ).render(xml, io: io, metadata: metadata, conformance: conformance,
                    signature: signature, provenance: provenance)
    end

    # Runs the layout pass and returns the typed Paged Stream Model.
    def self.layout_psm(xml, flavor_dir:, input_path: nil,
                        extra_image_dirs: [], metadata: {}, strict: false,
                        context: nil)
      new(
        flavor_dir: flavor_dir,
        input_path: input_path,
        extra_image_dirs: extra_image_dirs,
        strict: strict,
        context: context
      ).layout_psm(xml, metadata: metadata)
    end

    # +context:+ pins an explicit Arrolio::Context; by default the pipeline
    # runs on the current Ractor's Context (Ractor safety: font registries
    # and caches are CONTEXT information, never shared across Ractors).
    def initialize(flavor_dir:, input_path: nil, extra_image_dirs: [],
                   logo_path: nil, strict: false, context: nil)
      @flavor_dir = File.expand_path(flavor_dir)
      @input_path = input_path
      @extra_image_dirs = Array(extra_image_dirs)
      @logo_path = logo_path
      @strict = strict
      @context = context || Context.current
      @manifest = load_manifest
      @layout_spec = load_layout_spec
      @adapter_rules = load_yaml('adapter_rules.yml')
      @flow_rules = load_yaml('flow_rules.yml')
    end

    # Renders +source+ — XML text, or a Content::Document already parsed by
    # #parse (deep-frozen and shareable, so one main-Ractor parse can feed
    # every worker Ractor of an Arrolio::Parallel fan-out).
    def render(source, io:, metadata: {}, conformance: nil, signature: nil,
               provenance: nil)
      pages, engine, document_metadata = layout_pages(source, metadata: metadata)
      provenance_config = Provenance.normalize_config(provenance)
      if provenance_config
        provenance_config = attach_provenance_ingredients(
          provenance_config, source, engine, document_metadata
        )
      end

      Renderer::Pdf.new.render(
        pages,
        io: io,
        logo_path: @logo_path,
        metadata: document_metadata,
        font_paths: resolved_font_paths_for_renderer,
        context: engine.context,
        layout_spec: @layout_spec,
        conformance: conformance,
        form_fields: document_form_fields,
        signature_config: signature_config(signature),
        provenance: provenance_config
      )
    end

    def attach_provenance_ingredients(config, source, engine, metadata)
      content = if source.is_a?(String)
                  Provenance::Hasher.content_digest(source)
                elsif @document_for_render
                  Provenance::Hasher.content_digest(@document_for_render)
                end
      psm = engine.to_psm(document: psm_document_info(metadata))
      ingredients = {
        content: content,
        layout_spec: Provenance::Hasher.layout_spec_digest(@layout_spec),
        psm: Provenance::Hasher.psm_digest(psm)
      }
      config.with(ingredients: config.ingredients.merge(ingredients))
    end

    # Runs the layout pass and returns the typed Paged Stream Model.
    def layout_psm(source, metadata: {})
      _pages, engine, document_metadata = layout_pages(source, metadata: metadata)
      engine.to_psm(document: psm_document_info(document_metadata))
    end

    # XML → Content::Document under this pipeline's adapter rules. The
    # document is shareable: parse once on the main Ractor, then hand it to
    # workers (#render/#layout_psm accept it in place of XML).
    def parse(xml)
      adapter.convert(xml)
    end

    private

    def adapter
      GenericAdapter.new(rules: @adapter_rules, layout_spec: @layout_spec)
    end

    def layout_pages(source, metadata: {})
      document = source.is_a?(Content::Document) ? source : adapter.convert(source)
      @document_for_render = document
      document_metadata = document.metadata.merge(metadata.transform_keys(&:to_sym))
      register_fonts

      resolver = AssetResolver.from_input_path(
        @input_path,
        extra: @extra_image_dirs + [@flavor_dir]
      )
      flowables = GenericFlowBuilder.new(
        layout_spec: @layout_spec,
        rules: @flow_rules,
        asset_resolver: resolver
      ).build(document)
      engine = Engine::Paged.new(layout_spec: @layout_spec, flowables: flowables,
                                 annotations: document.annotations)
      pages = engine.layout
      populate_toc(pages, engine.context)
      [pages, engine, document_metadata]
    end

    def signature_config(signature)
      return nil if signature.nil?
      return signature if signature.is_a?(Renderer::SignatureConfig)
      return Renderer::SignatureConfig.new(**signature.transform_keys(&:to_sym)) if signature.is_a?(Hash)

      raise RenderError, "unsupported signature config #{signature.class}"
    end

    def document_form_fields
      @document_for_render ? @document_for_render.form_fields : []
    end

    def psm_document_info(metadata)
      {
        title: metadata[:title] || metadata['title'] || 'Untitled',
        lang: metadata[:lang] || metadata['lang'] || 'en',
        direction: metadata[:direction] || metadata['direction'] || 'ltr'
      }
    end

    def load_manifest
      Flavor::Manifest.load(@flavor_dir)
    rescue FlavorError => e
      @context.logger.debug "no manifest loaded for #{@flavor_dir}: #{e.message}"
      nil
    end

    def load_yaml(filename)
      path = File.join(@flavor_dir, filename)
      YAML.safe_load_file(path, aliases: true) || {}
    end

    def load_layout_spec
      source = load_yaml('layout_spec.yml')
      source['font_paths'] = resolved_font_paths(source['font_paths'] || {})
      resolve_hyphenation_patterns(source)
      LayoutSpec::Loader.build_from_hash(source)
    end

    # The hyphenation pattern file is flavor data: `hyphenation.patterns`
    # names a file relative to the flavor directory, read here so the
    # LayoutSpec carries the parsed pattern set (no filesystem access at
    # layout time, shareable across Ractors).
    def resolve_hyphenation_patterns(source)
      config = source['hyphenation']
      return unless config.is_a?(Hash) && config['patterns'].is_a?(String)

      path = config['patterns']
      path = File.join(@flavor_dir, path) unless path.start_with?('/')
      config['patterns_text'] = File.read(path) if File.file?(path)
    end

    def resolved_font_paths(paths)
      paths.to_h do |name, path|
        resolved = path.to_s.start_with?('/') ? path : File.join(@flavor_dir, path.to_s)
        [name, resolved]
      end
    end

    def register_fonts
      @context.metrics.register_ttf_all(@layout_spec.font_paths, strict: @strict)
      resolve_fonts_via_fontist
    end

    def resolved_font_paths_for_renderer
      merged = @layout_spec.font_paths.dup
      scanner = ::Arrolio::FontScanner.new
      collect_referenced_font_names.each do |name|
        next if merged.key?(name)

        path = scanner.resolve(name)
        merged[name] = path if path
      end
      merged
    end

    def resolve_fonts_via_fontist
      scanner = ::Arrolio::FontScanner.new
      referenced = collect_referenced_font_names
      referenced.each do |name|
        next if @context.metrics.ttf_paths.key?(name)

        path = scanner.resolve(name)
        @context.metrics.register_ttf(name, path) if path
      end
    end

    def collect_referenced_font_names
      names = []
      @layout_spec.styles.names.each do |style_name|
        style = @layout_spec.resolve_style(style_name)
        names << style.font_name if style.font_name && !style.font_name.empty?
      end
      names.uniq
    end

    def find_font_path(font_name)
      result = Fontist::Font.find(font_name)
      return nil unless result

      font = result.is_a?(Array) ? result.first : result
      path = font.is_a?(String) ? font : font.path
      path && File.exist?(path) ? path : nil
    rescue StandardError
      nil
    end

    def populate_toc(pages, context)
      entries = context&.heading_entries
      return unless entries&.any?

      toc_rules = @flow_rules['toc'] || {}

      toc_page_index = pages.index { |page| page.template_role == :preface }
      return unless toc_page_index

      toc_page = pages[toc_page_index]
      toc_flowables = TocBuilder.build_flowables(context, @layout_spec, rules: toc_rules,
                                                                        exclude_page: toc_page.number)
      return if toc_flowables.empty?

      region = toc_page.regions[:body]
      return unless region

      toc_rules_full = @flow_rules['toc'] || {}
      toc_top_offset = (toc_rules_full['top_offset'] || 40).to_f

      cursor_y = region.y + region.height - toc_top_offset
      new_boxes = []
      toc_flowables.each do |flowable|
        flowable.height(region.width, context)
        boxes, consumed = flowable.emit(region.x, cursor_y, region.width, context)
        new_boxes.concat(boxes)
        cursor_y -= consumed
      end

      updated_region = Output::Region.new(
        name: region.name,
        x: region.x,
        y: region.y,
        width: region.width,
        height: region.height,
        placed_boxes: region.placed_boxes + new_boxes
      )
      updated_page = Output::Page.new(
        number: toc_page.number,
        template_name: toc_page.template_name,
        template_role: toc_page.template_role,
        page_size: toc_page.page_size,
        regions: toc_page.regions.merge(body: updated_region),
        header_text: toc_page.header_text,
        footer_text: toc_page.footer_text,
        header_align: toc_page.header_align,
        footer_align: toc_page.footer_align
      )
      pages[toc_page_index] = updated_page
    end
  end
end
